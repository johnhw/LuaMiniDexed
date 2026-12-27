//
// kernel.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
#include "kernel.h"
#include "arena.h"
#include "bootguard.h"
#include "blackbox.h"
#include "bootmode.h"
#include "bootmark.h"
#include "luaapi.h"
#include "gpio.h"
#include <circle/logger.h>
#include <circle/memory.h>
#include <circle/synchronize.h>
#include <circle/gpiopin.h>
#include <circle/timer.h>
#include <circle/multicore.h>
#include <assert.h>
#include <string.h>
#include <circle/usb/usbhcidevice.h>
#include <circle/usb/usbdevice.h>
#include <circle/usb/usbdevicefactory.h>
#include "usbminidexedmidigadget.h"

LOGMODULE ("kernel");

// (microseconds, as CTimer::GetClockTicks)
static const unsigned LuaFailedMicros = 10000000;	// Lua cannot run: the Pi restarts after it
static const unsigned USBStartMicros = 2000000;		// USB starts after it if Lua asks not sooner
static const unsigned SafeUSBStartMicros = 30000000;	// a safe boot's (level 2), whatever Lua asks
static const unsigned KickMicros = 1000000;		// the hardware watchdog's kicks, at most so often
static const unsigned MinHardwareWatchdogS = 5;		// (USB's start alone holds the main loop up to 2 s)
static const unsigned SlowPassMicros = 50000;		// a pass of the main loop the black box keeps (notes wait for it)
static const unsigned CardWaitMicros = 30000000;	// the boot guard's card writes wait this long at the most for another task's
static const unsigned AudioStallMicros = 3000000;	// no chunk written so long: the audio stopped
static const unsigned AudioArmChunks = 1000;		// (a few seconds of audio first)
static const unsigned RebootLatestMicros = 330000000;	// a reboot asked for, whatever Lua waits for (card.lua's RebootWait)

CKernel *CKernel::s_pThis = 0;

CKernel::CKernel (void)
:	CStdlibAppStdio ("minidexed"),
	m_GPIOManager (&mInterrupt),
 	m_I2CMaster (CMachineInfo::Get ()->GetDevice (DeviceI2CMaster), TRUE),
	m_pSPIMaster (nullptr),
	m_pDexed (0),
	m_pUSB (0),
	m_USBState (USBNotStarted),
	m_nLuaStartTicks (0),
	m_nStableStart (0),
	m_bStable (false),
	m_bSettled (false),
	m_bLuaFailed (false),
	m_pLuaFailed (0),
	m_nLuaFailedTicks (0),
	m_nUSBStart (0),
	m_bAutoReset (false),
	m_nHardwareWatchdogS (0),
	m_nHardwareKickTicks (0),
	m_nAudioChunks (0),
	m_nAudioTicks (0),
	m_bAudioStopped (false),
	m_bRebootAsked (false),
	m_nRebootAskedTicks (0)
{
	s_pThis = this;

}

// nSeconds after the start, what is then written to the card is due: once no other task (FTP) is in a
// transfer with it. A card may pause for over 2 s in a write, and the main loop, and the notes, would wait there
bool CKernel::CardWriteDue (unsigned nSeconds) const
{
	const unsigned nTicks = CTimer::GetClockTicks () - m_nStableStart;
	return    nTicks >= nSeconds * 1000000
	       && (md_card_busy () == 0 || nTicks >= nSeconds * 1000000 + CardWaitMicros);
}

CKernel::~CKernel(void)
{
	s_pThis = 0;
}

// The memory in two, once: the heap keeps 256 MB of what is free now for Lua, the network
// and all else, and the rest is for large blocks (CArena::Large: recordings, samples). On
// a Pi with more than 1 GB, those have what is above it, if that is more. The heap gives
// memory from its start upwards, so one block taken from it is all that the split needs.
// nLuaMB: lua.memory_limit; Lua then leaves 64 MB of the heap (CLuaEngine)
void CKernel::SplitMemory (unsigned nLuaMB)
{
	const size_t MB = 1024 * 1024;
	size_t nKeep = 256 * MB;
	if (nLuaMB != 0 && (nLuaMB + 64) * MB > nKeep)
	{
		nKeep = (nLuaMB + 64) * MB;
	}
	CMemorySystem *pMemory = CMemorySystem::Get ();
	const size_t nLow = pMemory->GetHeapFreeSpace (HEAP_LOW);
	const size_t nHigh = pMemory->GetHeapFreeSpace (HEAP_HIGH);
	if (nKeep > nLow / 3 * 2)			// (a Pi with little)
	{
		nKeep = nLow / 3 * 2;
	}
	const bool bHigh = nHigh > nLow - nKeep;
	size_t nLarge = (bHigh ? nHigh - MB : nLow - nKeep) / MB * MB;
	if (nLarge > 4095 * MB)				// (a heap block's size is 32 bits)
	{
		nLarge = 4095 * MB;
	}
	CArena::Large ().Setup (CMemorySystem::HeapAllocate (nLarge, bHigh ? HEAP_HIGH : HEAP_LOW), nLarge);
	LOGNOTE ("%u MB for large blocks (%s 1 GB), %u MB for the rest", (unsigned) (CArena::Large ().GetSize () / MB),
		 bHigh ? "above" : "below", (unsigned) (pMemory->GetHeapFreeSpace (HEAP_LOW) / MB));
}

bool CKernel::Initialize (void)
{
	CBoardLED::Booting ();
	BootMark ("kernel");
	if (!CStdlibAppStdio::Initialize ())
	{
		return FALSE;
	}

	// The boot-loop guard: this boot counted; after boots that did not
	// finish, a safe one (Lua's built-in modules only; config.lua and
	// Run take the level's other measures)
	// (QEMU: only with "bootguard=1" on the command line, as
	// tests/run-bootguard.sh gives it: every other test run ends with a
	// quit or a kill, which would count)
#ifdef LEAVE_QEMU_ON_HALT
	bool bLevels = mOptions.GetAppOptionDecimal ("bootguard", 0) == 1;
#else
	bool bLevels = mOptions.GetAppOptionDecimal ("bootguard", 1) != 0;
#endif
	if (CBootGuard::Begin (bLevels) != 0)
	{
		m_Lua.SetSafe (true);
	}

	mLogger.RegisterPanicHandler (PanicHandler);

#ifdef MINIDEXED_NOLOG
	md_log_level_set (0);		// nothing is logged (src/Makefile, NOLOG)
#endif

	// "trace=MASK" on the kernel command line traces from the start (the
	// bits of TTraceCategory, e.g. 64 for the network bring-up)
	unsigned nTraceMask = mOptions.GetAppOptionDecimal ("trace", 0);
	if (nTraceMask != 0 && nTraceMask != (unsigned) -1)
	{
		md_trace_set_mask (nTraceMask);
	}

	BootMark ("stdio");	// and the console (circle_stdlib_app.h)
	// Until Run: Lua's kicks (each card access, each step) feed the boot's
	// watchdog too (CBootGuard), as far as Lua's hard stop allows: a slow
	// step (a big card) is no hang
	CLuaEngine::SetHardwareKick (CBootGuard::Kick, CBootGuard::WatchdogSeconds);
	if (!m_Lua.Initialize ())
	{
		return FALSE;
	}
	CLuaAPI::SetEngine (&m_Lua);
	CLuaAPI::SetConsole (mpSerial);		// 0 unless logging to ttyS1
	StartWatchdog ();	// with the defaults: config.load runs Lua from the card

	memset (&m_LoopStats, 0, sizeof m_LoopStats);
	CLuaAPI::SetLoopStats (&m_LoopStats);

	if (!m_GPIOManager.Initialize ())
	{
		return FALSE;
	}

	if (!m_I2CMaster.Initialize ())
	{
		return FALSE;
	}

	BootMark ("lua state");
	m_Config.Load (&m_Lua);
	StartWatchdog ();	// with the settings

	// The card open to write, unless boot.mode or a request says not
	// (nothing has written to it before this)
	CBootMode::Settle ((CBootMode::TMode) m_Config.GetBootModeId (), m_Config.GetResetButtonPin (),
			   m_Config.GetBootSDRAM ());

	// What the mode is without that is C++'s (lua/bootmodes.lua)
	CMIDIDevice::SetSysEx (m_Config.GetBootSysEx ());
	if (!m_Config.GetBootConsole ())
	{
		CLuaAPI::SetConsole (0);	// (the log still goes out there)
	}
	if (!m_Config.GetBootScripts () && m_Lua.BuiltInOnly ())
	{
		LOGNOTE ("The Lua modules on the card are not used (boot.mode)");
		m_Config.LoadBuiltIn (&m_Lua);
	}
	BootMark ("settings");

	// The HDMI console (notes/hdmi.md): only if screen.enabled, so that a
	// screen switched off costs nothing (no framebuffer, no frames)
	if (m_Config.GetScreenEnabled ())
	{
		if (mScreen.Start ())		// (its rate from Lua: md_screen_rate)
		{
			CLuaAPI::SetScreenConsole (&mScreen);
		}
		else
		{
			LOGNOTE ("No HDMI screen (no framebuffer)");
		}
	}
	else
	{
		mScreen.Stop ();
	}
	// The splash (screen.splash): drawn by Lua, faded in here, before the
	// sound starts (screen.boot_splash; nothing if not set)
	if (mScreen.IsRunning ())
	{
		m_Lua.RunString ("require('screen').boot_splash()", "=splash");
		mScreen.SetBooting (false);	// (no fade after: it holds up the main loop)
	}
	BootMark ("hdmi");
	
	unsigned nSPIMaster = m_Config.GetSPIBus();
	unsigned long nSPIClock = 1000 * m_Config.GetSPIClockKHz();
#if RASPPI<4
	// By default older RPI versions use SPI 0.
	// It is possible to build circle to support SPI 1 for
	// devices that use the 40-pin header, but that isn't
	// enabled at present...
	if (nSPIMaster == 0)
#else
	// RPI 4+ has several possible SPI Bus Configurations.
	// As mentioned above, SPI 1 is not built by default.
	// See circle/include/circle/spimaster.h
	if (nSPIMaster == 0 || nSPIMaster == 3 || nSPIMaster == 4 || nSPIMaster == 5 || nSPIMaster == 6)
#endif
	{
		m_pSPIMaster = new CSPIMaster (nSPIClock, m_Config.GetSPICPOL (), m_Config.GetSPICPHA (),
					       nSPIMaster);
		if (!m_pSPIMaster->Initialize())
		{
			delete (m_pSPIMaster);
			m_pSPIMaster = nullptr;
		}
	}

	// usb.gadget: gadget (device) mode, unless usb.gadget_pin is set and
	// high (pulled up: pulled down or grounded is gadget mode)
	bool bUSBGadgetMode = false;
	unsigned nUSBGadgetPin = m_Config.GetUSBGadgetPin ();
	if (m_Config.GetUSBGadget ())
	{
		bUSBGadgetMode = nUSBGadgetPin == 0 || nUSBGadgetPin >= GPIO_PINS	// (Circle asserts)
			      || CGPIOPin (nUSBGadgetPin, GPIOModeInputPullUp).Read () == 0;
	}
#if RASPPI==5
	if (bUSBGadgetMode)
	{
		LOGNOTE ("USB gadget mode is not supported on a Pi 5 yet: host mode");
		bUSBGadgetMode = false;
	}
#endif
	if (nUSBGadgetPin != 0 && m_Config.GetUSBGadget ())
	{
		LOGNOTE ("USB %s mode (usb.gadget_pin %u)", bUSBGadgetMode ? "gadget" : "host", nUSBGadgetPin);
	}
	else
	{
		LOGNOTE ("USB %s mode", bUSBGadgetMode ? "gadget" : "host");
	}

#if RASPPI!=5
	if (bUSBGadgetMode)
	{
		// Run the USB stack in USB Gadget (device) mode
		m_pUSB = new CUSBMiniDexedMIDIGadget (&mInterrupt, &m_Config);
	}
	else
#endif
	{
		// Run the USB stack in USB Host (default) mode
		m_pUSB = new CUSBHCIDevice (&mInterrupt, &mTimer, TRUE);
	}

	// USB is started from the main loop (StartUSB), once the boot's
	// performance plays: its second or so does not hold up the first notes
	
	m_pDexed = new CMiniDexed (&m_Config, &mInterrupt, &m_GPIOManager, &m_I2CMaster, m_pSPIMaster);
	assert (m_pDexed);

	BootMark ("synth new");
	if (!m_pDexed->Initialize ())
	{
		return FALSE;
	}

	CLuaAPI::SetSynthesizer (m_pDexed);
	CFaultLED::Configure (m_Config.GetFaultLEDPin (), m_Config.GetFaultLEDHold (),
			      m_Config.GetFaultLEDActiveLow (), m_Config.GetFaultLEDBoard ());
	SplitMemory (m_Config.GetLuaMemoryLimit ());
	CLuaEngine::SetMemoryLimit (m_Config.GetLuaMemoryLimit ());
	BootMark ("synth");
	m_nLuaStartTicks = CTimer::GetClockTicks ();
	if (!m_Lua.Start ())
	{
		Reset (true);
	}

	return TRUE;
}

// The Lua watchdog with m_Config's values (its defaults until it is loaded)
void CKernel::StartWatchdog (void)
{
	m_Lua.StartWatchdog (m_Config.GetLuaLateNote (), m_Config.GetLuaWatchdogStop (),
			     m_Config.GetLuaWatchdogReboot (),
			     m_Config.GetBootControls () ? m_Config.GetResetButtonPin () : 0,
			     m_Config.GetResetButtonHold (), m_Config.GetResetButtonUnlockHold ());
}

// A full reset: a new Lua state, which boots as at power on (the default
// performance). In safe mode, only the built-in Lua modules: no scripts,
// startup.lua or modules from the SD card (minidexed.lua is read: it holds
// the settings). The hardware settings stay as read at boot.
void CKernel::Reset (bool bSafe)
{
	LOGNOTE ("Full reset%s", bSafe ? " in safe mode" : "");
	CBlackBox::Add (CBlackBox::KindReset, bSafe);
	KickHardwareWatchdog ();	// the Lua start may take the boot's 10 s

#ifndef LEAVE_QEMU_ON_HALT
	// Only a restart gives the heap back (CLuaEngine::MemoryRanOut)
	if (CLuaEngine::MemoryRanOut ())
	{
		LOGWARN ("Lua ran out of memory: the Pi restarts instead");
		m_pDexed->GetEngine ()->Silence ();
		// (counted as a boot that failed: out of memory at every start
		// is a boot loop the boot-loop guard must see)
		CBootGuard::Reboot ("Lua ran out of memory");
	}
#endif

	CLuaAPI::ClearQueue ();
	CLuaAPI::CallHook ("console", "before_reset");	// also if the tick failed
	m_pDexed->GetEngine ()->Silence ();	// (before anything that may wait)
	CLuaAPI::CloseUDPSockets ();		// (OSC's, scripts': the new state opens its own)
	mScreen.Reset ();			// the old state's panes and colours go

	// (a Reload that fails is not fatal: main.start loads the settings
	// again, and fails itself if they cannot be)
	bool bOK = m_Lua.Restart (bSafe);
	if (bOK)
	{
		m_Config.Reload (&m_Lua);
		bOK = m_Lua.Start ();
	}
	if (!bOK)
	{
		if (!bSafe)
		{
			Reset (true);
		}
		else
		{
			LuaFailed ("Lua did not start, even in safe mode");
		}

		return;
	}

	m_bLuaFailed = false;
	// (the new state's settings may be others: they too are kept as the
	// last good ones only once they have run a while)
	m_bStable = false;
	m_nStableStart = CTimer::GetClockTicks ();
	CFaultLED::SetState (bSafe ? CFaultLED::StateSafe : CFaultLED::StateNormal);
	LOGNOTE ("Full reset done");
}

// Nothing plays MIDI now (only the panics and the reset SysEx are taken,
// in C++). The Pi restarts LuaFailedMicros later (Run), a boot that failed,
// so that a cause that stays makes safe boots; the reset button or SysEx
// tries again before that
void CKernel::LuaFailed (const char *pWhy)
{
	LOGERR ("%s: MIDI is not played. The Pi restarts in %u s (the reset button or SysEx tries again)",
		pWhy, LuaFailedMicros / 1000000);
	m_pDexed->GetEngine ()->Silence ();	// (no note off comes any more)
	m_bLuaFailed = true;
	m_pLuaFailed = pWhy;
	m_nLuaFailedTicks = CTimer::GetClockTicks ();
	CFaultLED::SetState (CFaultLED::StateFailed);
}

// A full reset; in safe mode if Lua has not run CBootGuard::StableSeconds
// (60 s) since the last one. If it stops as soon in that, the Pi restarts
// (LuaFailed). (Not within 10 s, as it was: Lua may take 30 s to stop, and
// the resets then went on for ever.)
void CKernel::LuaStopped (void)
{
	bool bRecent = m_bAutoReset;
	m_bAutoReset = true;

	if (bRecent && m_Lua.IsSafe ())
	{
		LuaFailed ("Lua stopped again within 60 s, in safe mode");

		return;
	}

	LOGWARN ("Lua stopped: an automatic reset%s", bRecent ? " in safe mode" : "");
	Reset (bRecent);
}

// Restarts the hardware watchdog's time (at most once a second: the loop
// runs far more often). Not once the audio has stopped (CheckAudio): the
// Pi restarts, as for a hang.
void CKernel::KickHardwareWatchdog (void)
{
	if (m_nHardwareWatchdogS != 0 && !m_bAudioStopped)
	{
		m_HardwareWatchdog.Start (m_nHardwareWatchdogS);
		CBootGuard::Alive (m_nHardwareWatchdogS);
		m_nHardwareKickTicks = CTimer::GetClockTicks ();
	}
}

// Lua kicked its own watchdog (CLuaEngine::SetHardwareKick)
void CKernel::KickHardwareWatchdogFromLua (void)
{
	if (   s_pThis != 0
	    && CTimer::GetClockTicks () - s_pThis->m_nHardwareKickTicks >= KickMicros)
	{
		s_pThis->KickHardwareWatchdog ();
	}
}

void CKernel::Run (void)
{
	assert (m_pDexed);

	// From here: the boot (and its Lua start, up to 10 s) is done
	m_nHardwareWatchdogS = m_Config.GetLuaWatchdogHardware ();
#ifdef LEAVE_QEMU_ON_HALT
	m_nHardwareWatchdogS = 0;	// QEMU would restart at once
#endif
	if (m_nHardwareWatchdogS != 0 && m_nHardwareWatchdogS < MinHardwareWatchdogS)
	{
		m_nHardwareWatchdogS = MinHardwareWatchdogS;
	}
	if (m_nHardwareWatchdogS > CBcmWatchdog::MaxTimeoutSeconds)
	{
		m_nHardwareWatchdogS = CBcmWatchdog::MaxTimeoutSeconds;
	}
	CBootGuard::Handover (m_nHardwareWatchdogS == 0);	// (the boot's, from main())
	if (m_nHardwareWatchdogS != 0)
	{
		LOGNOTE ("Hardware watchdog: the Pi restarts if the main loop stops for %u s",
			 m_nHardwareWatchdogS);
		KickHardwareWatchdog ();
	}
	CLuaEngine::SetHardwareKick (KickHardwareWatchdogFromLua, m_nHardwareWatchdogS);

	// A safe boot's USB: level 2 starts it late, level 3 not at all
	unsigned nLevel = CBootGuard::GetLevel ();
	unsigned nUSBStartMicros = nLevel >= 2 ? SafeUSBStartMicros : USBStartMicros;
	if (nLevel >= 3)
	{
		LOGWARN ("Safe boot: USB is not started");
		m_USBState = USBFailed;
		CLuaAPI::SetUSBStarted (false);
	}

	// (a boot asked for with minutes: it ends after them, whatever goes on but a save)
	const u64 nTrialTicks = (u64) CBootMode::GetMinutes () * 60 * CLOCKHZ;
	const u64 nRunStart = CTimer::GetClockTicks64 ();
	bool bTrial = nTrialTicks != 0;

	m_nStableStart = CTimer::GetClockTicks ();
	unsigned nPassStart = m_nStableStart;
	unsigned nLuaTime = 0;			// Lua's part of the last pass
	while (true)
	{
		unsigned nNow = CTimer::GetClockTicks ();
		unsigned nPass = nNow - nPassStart;
		nPassStart = nNow;
		m_LoopStats.passes++;
		if (nPass > m_LoopStats.pass_worst) m_LoopStats.pass_worst = nPass;
		if (nPass >= SlowPassMicros)
		{
			CBlackBox::Add (CBlackBox::KindSlowPass, (s32) nPass, (s32) nLuaTime);
		}

		CheckAudio (nNow);
		if (   m_nHardwareWatchdogS != 0
		    && CTimer::GetClockTicks () - m_nHardwareKickTicks >= KickMicros)
		{
			KickHardwareWatchdog ();
		}

		boolean bUpdated = FALSE;
		if (m_USBState == USBStarted)
		{
			bUpdated = m_pUSB->UpdatePlugAndPlay ();
		}
		else if (   m_USBState == USBNotStarted
			 && (   (CLuaAPI::USBRequested () && nLevel < 2)
			     || CTimer::GetClockTicks () - m_nLuaStartTicks >= nUSBStartMicros))
		{
			bUpdated = StartUSB ();
		}
		if (m_USBState != USBNotStarted && CBoardLED::IsBooting ())
		{
			CBoardLED::Booted ();
		}

		unsigned nStart = CTimer::GetClockTicks ();
		m_pDexed->Process(bUpdated);
		m_pDexed->RecordSlice ();		// (a save: up to RecordSliceMicros)
		unsigned nTime = CTimer::GetClockTicks () - nStart;
		if (nTime > m_LoopStats.synth_worst) m_LoopStats.synth_worst = nTime;
		CMIDILED::Update ();
		CFaultLED::Update ();

		nStart = CTimer::GetClockTicks ();
		m_Lua.Tick ();
		nTime = CTimer::GetClockTicks () - nStart;
		if (nTime > m_LoopStats.lua_worst) m_LoopStats.lua_worst = nTime;
		nLuaTime = nTime;
		if (m_Lua.HasStopped () && !m_bLuaFailed)
		{
			CFaultLED::SetState (CFaultLED::StateFailed);	// until the reset
			LuaStopped ();
		}

		if (bTrial && CTimer::GetClockTicks64 () - nRunStart >= nTrialTicks)
		{
			bTrial = false;
			LOGNOTE ("boot.mode %s was asked for %u min: a reboot",
				 CBootMode::GetName (CBootMode::Get ()), CBootMode::GetMinutes ());
			m_Lua.RequestReboot ();
		}

		CLuaEngine::TResetRequest Request = m_Lua.TakeResetRequest ();
		if (Request != CLuaEngine::ResetNone)
		{
			Reset (Request == CLuaEngine::ResetSafe);
		}
		if (m_Lua.TakeRebootRequest ())
		{
			// (CLuaEngine::RequestReboot: the mode is set.) card.lua lets a save
			// end first, unless it is asked again; it does not hold it up for ever
			if (!m_bRebootAsked)
			{
				m_bRebootAsked = true;
				m_nRebootAskedTicks = CTimer::GetClockTicks ();
			}
			if (m_bLuaFailed || !CLuaAPI::CallHook ("card", "reboot_asked"))
			{
				md_reboot ();
			}
		}
		if (   m_bRebootAsked
		    && CTimer::GetClockTicks () - m_nRebootAskedTicks >= RebootLatestMicros)
		{
			md_reboot ();
		}

		if (   m_bLuaFailed
		    && CTimer::GetClockTicks () - m_nLuaFailedTicks >= LuaFailedMicros)
		{
			CBootGuard::Reboot (m_pLuaFailed);
		}

		mScreen.Update ();		// (its own times: md_screen_stats)

		// Running CBootGuard::StableSeconds: this boot worked (the count of
		// failed ones cleared; Lua keeps the settings as the last good ones)
		// (nNow is from before a reset in this pass: not used here)
		if (   !m_bStable && !m_bLuaFailed
		    && CardWriteDue (CBootGuard::StableSeconds))
		{
			m_bStable = true;
			m_bAutoReset = false;
			// (the pin is looked at at the next power-on. Low now, it may be
			// so for good, its wire shorted or the pin another's: every
			// boot would be a safe one)
			// (not looked at in this mode: as the boot found it)
			unsigned nPin = m_Config.GetBootControls () ? m_Config.GetResetButtonPin ()
								    : CBootGuard::GetResetPin ();
			if (m_Lua.ResetButtonDown ())
			{
				LOGWARN ("The reset button (GPIO %u) is down: "
					 "the next power-on does not look at it", nPin);
				nPin = 0;
			}
			if (CBootGuard::Stable (nPin))
			{
				CLuaAPI::CallHook ("main", "stable");
			}
		}
		if (   m_bStable && !m_bSettled && !m_bLuaFailed
		    && CardWriteDue (CBootGuard::SettledSeconds))
		{
			m_bSettled = true;
			CBootGuard::Settled ();
			if (!m_bAudioStopped)
			{
				CLuaAPI::CallHook ("main", "settled_down");
			}
		}

		m_CPUThrottle.Update ();
	}
}

// The audio's heartbeat: once the first chunk is written, a chunk at least
// every AudioStallMicros (multi-core: the audio core's loop; a single core
// writes them from this loop, which the hardware watchdog watches anyway).
// A stall (a TG core or the sound device stuck) stops the hardware
// watchdog's kicks: the Pi restarts, saying why at the next boot.
void CKernel::CheckAudio (unsigned nNow)
{
#ifdef ARM_ALLOW_MULTI_CORE
	// (armed once the audio has run a while: a device that never ran
	// is not cured by a restart, and would restart at every boot)
	unsigned nChunks = m_pDexed->GetChunksDone ();
	if (nChunks != m_nAudioChunks || nChunks < AudioArmChunks)
	{
		m_nAudioChunks = nChunks;
		m_nAudioTicks = nNow;
		return;
	}
	if (!m_bAudioStopped && nNow - m_nAudioTicks >= AudioStallMicros)
	{
		m_bAudioStopped = true;
		CBlackBox::Add (CBlackBox::KindAudioStopped);
		LOGERR ("The audio stopped (no chunk for %u s)%s", AudioStallMicros / 1000000,
			m_nHardwareWatchdogS != 0 ? ": restarting" : "");
		if (m_nHardwareWatchdogS != 0)
		{
			CBootGuard::Note ("the audio stopped: restarted by the watchdog");
		}
	}
#endif
}

// Lua asked for it (md_usb_start), or 2 s have gone since Lua started
bool CKernel::StartUSB (void)
{
	mScreen.Flush ();		// (the USB's start holds the main loop up to 2 s)
	if (!m_Config.GetBootUSBOther ())
	{
		CUSBDeviceFactory::SetWanted (USBOnlyMIDI);
	}
	if (!m_Config.GetBootUSBNew ())
	{
		m_nUSBStart = CTimer::GetClockTicks64 ();
		CUSBDevice::SetWanted (USBWanted);
	}
	if (!m_pUSB->Initialize ())
	{
		LOGERR ("USB did not start: no USB MIDI, keyboard or (Pi 3) Ethernet");
		m_USBState = USBFailed;
		CLuaAPI::SetUSBStarted (false);
		return false;
	}
	m_USBState = USBStarted;
	BootMark ("usb");
	CLuaAPI::SetUSBStarted (true);
	return m_pUSB->UpdatePlugAndPlay ();
}

// boot.mode without usb_other: of all that a USB device offers, no driver but a hub's or
// MIDI's is made (the factory's names for them, usbdevicefactory.cpp)
boolean CKernel::USBOnlyMIDI (const char *pName)
{
	static const char *const Names[] = { "int9-0-0", "int9-0-2", "int1-3-0", "ven582-12a", "ven582-28c" };
	for (const char *p : Names)
	{
		if (strcmp (p, pName) == 0)
		{
			return TRUE;
		}
	}
	return FALSE;
}

// boot.mode without usb_new: a USB device (or a hub) that comes in the first
// boot.usb_settle seconds is known from then on, and may be taken out and
// come back (a cable knocked loose). One of another make or model is ignored:
// what it says of itself is not even read (circle-usb-wanted.diff)
boolean CKernel::USBWanted (u16 usVendor, u16 usProduct)
{
	static const unsigned MaxKnown = 64;
	static u32 s_Known[MaxKnown];
	static unsigned s_nKnown = 0;

	const u32 nDevice = (u32) usVendor << 16 | usProduct;
	for (unsigned i = 0; i < s_nKnown; i++)
	{
		if (s_Known[i] == nDevice)
		{
			return TRUE;
		}
	}
	const u64 nSettle = (u64) s_pThis->m_Config.GetBootUSBSettle () * 1000000;
	if (CTimer::GetClockTicks64 () - s_pThis->m_nUSBStart >= nSettle)
	{
		LOGWARN ("USB: %04x:%04x is new since the boot: ignored (boot.mode %s)",
			 (unsigned) usVendor, (unsigned) usProduct, CBootMode::GetName (CBootMode::Get ()));
		return FALSE;
	}
	if (s_nKnown < MaxKnown)
	{
		s_Known[s_nKnown++] = nDevice;
	}
	return TRUE;
}

void CKernel::PanicHandler (void)
{
	EnableIRQs ();

#ifdef ARM_ALLOW_MULTI_CORE
	// On a TG core: core 0 is halted first, so that it does not draw (or
	// lay out the panes) while the panic screen is drawn (SC5). Of the spin
	// locks it may then hold the curves' for good (the others are taken with
	// IRQs off): only the audio waits for that one, which is over.
	if (CMultiCoreSupport::ThisCore () != 0)
	{
		CMultiCoreSupport::SendIPI (0, IPI_HALT_CORE);
		CTimer::SimpleusDelay (5000);
	}
#endif

	s_pThis->mScreen.Panic ();		// (nothing if it does not run)
}
