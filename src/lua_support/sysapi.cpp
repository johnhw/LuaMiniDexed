//
// sysapi.cpp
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
// The system's part of the Lua API (see luaapi.h): GPIO, the boot, the log,
// the watchdog, the display and its buses, the board, USB devices.
//
#include "luaapi.h"
#include "net/ftpworker.h"
#include "bootmark.h"
#include "bootguard.h"
#include "bootmode.h"
#include "diskio.h"
#include "ramcard.h"
#include "blackbox.h"
#include "minidexed.h"
#include "userinterface.h"
#include "luaengine.h"
#include "gpio.h"
#include "encoder.h"
#include "serialmididevice.h"
#include "gamepad.h"
#include <circle/bcmpropertytags.h>
#include <circle/bcmrandom.h>
#include <circle/cputhrottle.h>
#include <circle/devicenameservice.h>
#include <circle/koptions.h>
#include <circle/logger.h>
#include <circle/memory.h>
#include <SDCard/emmc.h>
#include <string.h>

// GPIO pins (support/gpio.h)
int md_gpio_read (unsigned nPin)
{
	return CGPIO::Read (nPin);
}

int md_gpio_write (unsigned nPin, int bHigh)
{
	return CGPIO::Write (nPin, !!bHigh) ? 1 : 0;
}

void md_gpio_input (unsigned nPin)
{
	CGPIO::Release (nPin);
}

uint32_t md_gpio_levels (void)
{
	return CGPIO::Levels ();
}

int md_gpio_pull (unsigned nPin, int nPull)
{
	return CGPIO::Pull (nPin, nPull) ? 1 : 0;
}

int md_gpio_try (unsigned nPin, int bHigh, unsigned nMicros, uint32_t *pLevels)
{
	u32 nLevels;			// (uint32_t is another type on a 32-bit Pi)
	if (pLevels == 0 || !CGPIO::Try (nPin, !!bHigh, nMicros, &nLevels))
	{
		return 0;
	}
	*pLevels = nLevels;
	return 1;
}

uint32_t md_gpio_shorted (uint32_t nPins)
{
	return CGPIO::Shorted (nPins);
}

unsigned md_gpio_watch (unsigned nMicros, uint32_t *pChanges)
{
	if (pChanges == 0)
	{
		return 0;
	}
	u32 Changes[CGPIO::MaxPins] = {};
	const unsigned nReads = CGPIO::Watch (nMicros, Changes);
	for (unsigned i = 0; i < CGPIO::MaxPins; i++)
	{
		pChanges[i] += Changes[i];
	}
	return nReads;
}

int md_i2c_probe (unsigned nSDA, unsigned nSCL, unsigned nAddress)
{
	return CGPIO::ProbeI2C (nSDA, nSCL, nAddress);
}

unsigned md_i2c_recover (void)
{
	return CGPIO::RecoverI2C ();
}

void md_act_led (int nLit)
{
	CBoardLED::Take (nLit);
}

void md_act_led_midi (int bOn)
{
	CBoardLED::ShowMIDI (!!bOn);
}

int md_serial_received (uint32_t *pBytes, uint32_t *pErrors)
{
	unsigned nBytes, nErrors;
	if (pBytes == 0 || pErrors == 0 || !CSerialMIDIDevice::GetReceived (&nBytes, &nErrors))
	{
		return 0;
	}
	*pBytes = nBytes;
	*pErrors = nErrors;
	return 1;
}

void md_control_storm (unsigned nEdges, unsigned nMs)
{
	CControlEncoder::SetStorm (nEdges, nMs);
}

// Only tags that ask and change nothing (others set clocks, allocate memory
// or run code on the GPU)
// CRITICAL (hardware): a tag of the firmware's that switches something off, or an answer past the buffer; held by: a list of the tags allowed, and the lengths checked
int md_firmware_get (unsigned nTag, uint32_t *pWords, unsigned nRequest, unsigned nWords)
{
	static const u32 Known[] =
	{
		0x00000001,	// the firmware's date
		0x00010002,	// the board's revision (its model and memory)
		0x00030020,	// a block of the display's EDID: block -> block, status, 128 bytes
		0x00030023,	// the same of a display by number: display, block -> and status, 128 bytes
		0x00040013,	// how many displays are plugged in
		0x00040016,	// a display's id by its number (2: HDMI 0, 7: HDMI 1)
	};
	static const unsigned MaxWords = 40;
	bool bKnown = false;
	for (u32 nKnown : Known)
	{
		bKnown = bKnown || nKnown == nTag;
	}
	if (!bKnown || pWords == 0 || nWords == 0 || nWords > MaxWords || nRequest > nWords)
	{
		return 0;
	}

	struct
	{
		TPropertyTag Tag;
		u32 Words[MaxWords];
	}
	PACKED Message;
	memset (&Message, 0, sizeof Message);
	memcpy (Message.Words, pWords, nRequest * sizeof (u32));
	CBcmPropertyTags Tags;
	if (!Tags.GetTag (nTag, &Message, sizeof (TPropertyTag) + nWords * sizeof (u32), nRequest * sizeof (u32)))
	{
		return 0;
	}
	memcpy (pWords, Message.Words, nWords * sizeof (u32));
	return 1;
}

void md_fault_led (void)
{
	CFaultLED::Error ();
}

void md_midi_led (unsigned nPin, unsigned nFlashMs, int bActiveLow)
{
	CMIDILED::Configure (nPin, nFlashMs, !!bActiveLow);
}

unsigned md_boot_level (void)
{
	return CBootGuard::GetLevel ();
}

unsigned md_test_boot_unfinished (void)
{
	return CBootGuard::GetUnfinished ();
}

const char *md_boot_reason (void)
{
	return CBootGuard::GetLastReason ();
}

int md_boot_button (void)
{
	return CBootGuard::ButtonHeld () ? 1 : 0;
}

void md_box_add (const char *pKind, int nA, int nB)
{
	if (pKind != 0) CBlackBox::Add (CBlackBox::GetKind (pKind), nA, nB);
}

const char *md_box_kind (unsigned nKind)
{
	return CBlackBox::GetKindName (nKind);
}

unsigned md_box_events (int bLast, md_box_event *pOut, unsigned nMax)
{
	static CBlackBox::TEvent Events[CBlackBox::Events + CBlackBox::AudioEvents];	// (the main loop's only)
	if (pOut == 0) return 0;
	unsigned nCount = CBlackBox::GetEvents (bLast != 0, Events, sizeof Events / sizeof Events[0]);
	if (nCount > nMax) nCount = nMax;
	for (unsigned i = 0; i < nCount; i++)
	{
		const CBlackBox::TEvent &rFrom = Events[i];
		pOut[i] = { rFrom.nTime, rFrom.nCount, rFrom.nKind, rFrom.a, rFrom.b };
	}
	return nCount;
}

unsigned md_box_log (int bLast, char *pBuffer, unsigned nSize)
{
	return CBlackBox::GetLog (bLast != 0, pBuffer, nSize);
}

const char *md_box_last_end (void)
{
	return CBlackBox::GetEndName (CBlackBox::GetLastEnd ());
}

// The other tasks run for a moment first, so the network sends what is
// queued: the console's last lines over telnet (a reboot does not close the
// connection: they would be lost). The main loop stops meanwhile; the sound
// fades out, as no key up would come.
void md_reboot (void)
{
	if (CLuaAPI::GetSynthesizer () != 0)
	{
		CLuaAPI::GetSynthesizer ()->MuteOutput ();
	}
	if (CRAMCard::GetUnwritten () > 0 && !CBootMode::IsLocked ())
	{
		CLogger::Get ()->Write ("sdram", LogWarning, "%u KB of the card in RAM were not written to it (sync): lost",
					CRAMCard::GetUnwritten ());
	}
	CBootGuard::Reboot ();		// (on purpose: not a boot that failed)
}

unsigned md_boot_mode (void)
{
	return CBootMode::Get ();
}

int md_reboot_as (unsigned nMode, unsigned nMinutes)
{
	if (nMode >= CBootMode::Unknown || nMinutes > CBootMode::MostMinutes)
	{
		return 0;
	}
	CBootMode::Request ((CBootMode::TMode) nMode, nMinutes);
	md_reboot ();
	return 1;
}

int md_card_locked (void)
{
	return CBootMode::IsLocked () ? 1 : 0;
}

unsigned md_card_writes (void)
{
	return CEMMCDevice::GetWrites ();
}

int md_card_busy (void)
{
	return DiskCardBusy () || CFTPWorker::IsWithCard () ? 1 : 0;
}

int md_sdram_state (void)			{ return CRAMCard::GetState (); }
const char *md_sdram_begin (void)		{ return CRAMCard::Begin (); }
int md_sdram_hold (const char *pPath)		{ return CRAMCard::Hold (pPath); }
int md_sdram_step (unsigned nSectors)		{ return CRAMCard::HoldStep (nSectors); }
const char *md_sdram_let_go (void)		{ return CRAMCard::LetGo (); }
void md_sdram_give_up (void)			{ CRAMCard::GiveUp (); }
int md_sdram_holds (const char *pPath)		{ return CRAMCard::Holds (pPath) ? 1 : 0; }

unsigned md_sdram_kb (unsigned nWhat)
{
	return   nWhat == 0 ? CRAMCard::GetHeld ()
	       : CRAMCard::GetState () == CRAMCard::Off ? 0
	       : nWhat == 1 ? CRAMCard::GetRoom () : CRAMCard::GetUnwritten ();
}

// (the watchdogs are told that it goes on: many files may take longer than Lua ever may)
const char *md_sdram_sync (void)		{ return CRAMCard::Sync (md_watchdog_pass); }

// (tools/deploy.py's "try": a kernel that hangs is reset by the watchdog
// into the old one. In this boot's mode: one tried from a boot that was
// asked to be normal can then be written to the card)
int md_tryboot (void)
{
	static const u32 PropTagSetRebootFlags = 0x00038064;	// (Linux's RPI_FIRMWARE_SET_REBOOT_FLAGS)
	CBcmPropertyTags Tags;
	TPropertyTagSimple Flags;
	Flags.nValue = 1;					// tryboot
	if (!Tags.GetTag (PropTagSetRebootFlags, &Flags, sizeof Flags, 4))
	{
		return 0;
	}
	CBootMode::Request (CBootMode::Get ());
	md_reboot ();
	return 1;
}

// The logger's device at log level 0: writes nothing. (Circle's
// CNullDevice registers itself by name, which a static object cannot.)
class CLogSink : public CDevice
{
public:
	int Write (const void *pBuffer, size_t nCount) { return (int) nCount; }
};

// The log level (md_log_level_set); at 0 the logger writes to s_LogSink and
// s_pLogTarget keeps its device. A NOLOG build (src/Makefile) is at level 0
// from the start (CKernel::Initialize) and stays there.
#ifndef MINIDEXED_NOLOG
static int s_nLogLevel = LogDebug;
#else
static int s_nLogLevel = 0;
#endif
static CLogSink s_LogSink;
static CDevice *s_pLogTarget = 0;

void md_log (unsigned nSeverity, const char *pText)
{
#ifdef MINIDEXED_NOLOG
	return;
#endif
	if (nSeverity == 0 || (int) nSeverity > s_nLogLevel || pText == 0)
	{
		return;
	}

	// A long line is cut: the log ring (16 KB) would take it all, and the
	// serial console drops what is over its 2 KB buffer (the end of line)
	static const size_t MaxLine = 1024;
	size_t nLength = strlen (pText);
	if (nLength > MaxLine)
	{
		static char Line[MaxLine + 1];		// (core 0 only)
		memcpy (Line, pText, MaxLine);
		Line[MaxLine] = '\0';
		CLogger::Get ()->Write ("lua", (TLogSeverity) nSeverity, "%s ... (%u bytes)",
					Line, (unsigned) nLength);

		return;
	}

	CLogger::Get ()->Write ("lua", (TLogSeverity) nSeverity, "%s", pText);
}

unsigned md_log_level_get (void)
{
	return s_nLogLevel;
}

void md_log_level_set (unsigned nLevel)
{
	if (nLevel > LogDebug)
	{
		nLevel = LogDebug;
	}
#ifdef MINIDEXED_NOLOG
	nLevel = 0;
#endif

	CLogger *pLogger = CLogger::Get ();
	if (nLevel == 0 && s_pLogTarget == 0)
	{
		s_pLogTarget = pLogger->GetTarget ();
		pLogger->SetNewTarget (&s_LogSink);
	}
	else if (nLevel > 0 && s_pLogTarget != 0)
	{
		pLogger->SetNewTarget (s_pLogTarget);
		s_pLogTarget = 0;
	}
	s_nLogLevel = nLevel;
}

// The telnet console's tee (net/telnet.cpp): in front of the logger's
// device, or of the one kept while the log is off
CDevice *LogInsertDevice (CDevice *pDevice)
{
	CDevice *pInner;
	if (s_pLogTarget != 0)
	{
		pInner = s_pLogTarget;
		s_pLogTarget = pDevice;
	}
	else
	{
		CLogger *pLogger = CLogger::Get ();
		pInner = pLogger->GetTarget ();
		pLogger->SetNewTarget (pDevice);
	}
	return pInner;
}

int md_lua_needs_collecting (void)
{
	return CLuaEngine::NeedsCollecting ();
}

void md_lua_job (int bJob)
{
	CLuaEngine::SetJob (bJob != 0);
}

unsigned md_heap_free (void)
{
	// (what Lua and C++ allocate from; above 1 GB only a recording goes)
	return (unsigned) (CMemorySystem::Get ()->GetHeapFreeSpace (HEAP_LOW) / 1024);
}

unsigned md_log_read (char *pBuffer, unsigned nMax)
{
	if (pBuffer == 0)
	{
		return 0;
	}

	int nRead = CLogger::Get ()->Read (pBuffer, nMax, FALSE);

	return nRead > 0 ? (unsigned) nRead : 0;
}

void md_system_reset (int bSafe)
{
	CLuaEngine::Get ()->RequestReset (!!bSafe);
}

int md_watchdog_enable (int bEnable)
{
	bool bWas = CLuaEngine::Get ()->IsWatchdogEnabled ();
	CLuaEngine::Get ()->EnableWatchdog (!!bEnable);

	return bWas ? 1 : 0;
}

void md_watchdog_kick (void)
{
	CLuaEngine::Get ()->KickWatchdog ();
}

void md_watchdog_pass (void)
{
	CLuaEngine::Get ()->NewPass ();
}

static CUserInterface *s_pUI = 0;

void CLuaAPI::SetUserInterface (CUserInterface *pUI)
{
	s_pUI = pUI;
}

int md_display_open (const md_display_spec *pSpec)
{
	return s_pUI != 0 ? s_pUI->OpenDisplay (pSpec) : -1;
}

void md_lcd_write (const char *pData, size_t nLength)
{
	if (s_pUI != 0 && pData != 0)
	{
		s_pUI->LCDWrite (pData, nLength);
	}
}

// I2C and SPI (luaapi.h). An I2C transfer gives up after a time limit
// (src/patches/circle-i2c-timeout.diff): a device can stretch the clock, or
// hold it low for ever. SPI's clock is the Pi's own, so a transfer always
// ends, but QEMU does not emulate the SPI controller (Circle would wait for
// ever): there is no SPI bus there. (Nor an I2C controller: there every
// transfer times out, as on a stuck bus.)
static const int NoBus = -7;

static CI2CMaster *I2CBus (void)	{ return s_pUI != 0 ? s_pUI->GetI2CMaster () : 0; }
#ifdef LEAVE_QEMU_ON_HALT
static CSPIMaster *SPIBus (void)	{ return 0; }
#else
static CSPIMaster *SPIBus (void)	{ return s_pUI != 0 ? s_pUI->GetSPIMaster () : 0; }
#endif

// (a longer one is a mistake, and the main loop waits: 23 us a byte at 400 kHz)
static const unsigned I2CMaxCount = 4096;

int md_i2c_write (unsigned nAddress, const uint8_t *pData, unsigned nCount)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (nAddress > 0x7F || pData == 0 || nCount == 0 || nCount > I2CMaxCount) return -I2C_MASTER_INALID_PARM;
	return pI2C->Write ((u8) nAddress, pData, nCount);
}

int md_i2c_read (unsigned nAddress, uint8_t *pData, unsigned nCount)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (nAddress > 0x7F || pData == 0 || nCount == 0 || nCount > I2CMaxCount) return -I2C_MASTER_INALID_PARM;
	return pI2C->Read ((u8) nAddress, pData, nCount);
}

int md_i2c_write_read (unsigned nAddress, const uint8_t *pWrite, unsigned nWrite,
		       uint8_t *pRead, unsigned nRead)
{
	CI2CMaster *pI2C = I2CBus ();
	if (pI2C == 0) return NoBus;
	if (   nAddress > 0x7F || pWrite == 0 || nWrite == 0 || pRead == 0 || nRead == 0
	    || nWrite > I2CMaxCount || nRead > I2CMaxCount)
	{
		return -I2C_MASTER_INALID_PARM;
	}
#if RASPPI >= 5
	// The Pi 5's I2C (RP1) has no repeated start: a write, a stop, then a read
	int nResult = pI2C->Write ((u8) nAddress, pWrite, nWrite);
	if (nResult < 0) return nResult;
	if ((unsigned) nResult != nWrite) return -I2C_MASTER_DATA_LEFT;
	return pI2C->Read ((u8) nAddress, pRead, nRead);
#else
	return pI2C->WriteReadRepeatedStart ((u8) nAddress, (void *) pWrite, nWrite, pRead, nRead);
#endif
}

// Circle's SPI master asserts (stops the system) on a clock outside 4 kHz
// to 125 MHz or over 65535 bytes; and a transfer waits in the main loop,
// so one of over a second (65535 bytes at 4 kHz take 131 s) is refused too
static const unsigned SPIMinClock = 4000, SPIMaxClock = 125000000;
static const unsigned SPIMaxCount = 0xFFFF, SPIMaxUs = 1000000;

int md_spi_transfer (unsigned nChipSelect, unsigned nClockHz, unsigned nMode,
		     const uint8_t *pWrite, uint8_t *pRead, unsigned nCount)
{
	if (   nChipSelect > 2 || nMode > 3 || nClockHz < SPIMinClock || nClockHz > SPIMaxClock
	    || pWrite == 0 || pRead == 0 || nCount == 0 || nCount > SPIMaxCount
	    || (u64) nCount * 8 * 1000000 / nClockHz > SPIMaxUs)
	{
		return -1;
	}
	CSPIMaster *pSPI = SPIBus ();
	if (pSPI == 0) return NoBus;
	pSPI->SetClock (nClockHz);		// (the ST7789 driver sets its own before each write)
	pSPI->SetMode (nMode >> 1, nMode & 1);
	return pSPI->WriteRead (nChipSelect == 2 ? pSPI->ChipSelectNone : nChipSelect, pWrite, pRead, nCount);
}

unsigned md_lcd_writes (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDWrites () : 0;
}

unsigned md_lcd_queued (void)
{
	return s_pUI != 0 ? s_pUI->GetLCDQueued () : 0;
}

int md_lcd_failed (void)
{
	return s_pUI != 0 && s_pUI->HasLCDFailed () ? 1 : 0;
}

// The most: where Circle slows the clock, socmaxtemp (cmdline.txt), unless
// the firmware's own limit is lower
unsigned md_cpu_temperature (int bMax)
{
	CCPUThrottle *pThrottle = CCPUThrottle::Get ();
	if (pThrottle == 0)
	{
		return 0;
	}
	if (!bMax)
	{
		return pThrottle->GetTemperature ();
	}

	unsigned nMax = pThrottle->GetMaxTemperature ();
	CKernelOptions *pOptions = CKernelOptions::Get ();
	if (pOptions != 0 && pOptions->GetSoCMaxTemp () < nMax)
	{
		nMax = pOptions->GetSoCMaxTemp ();
	}

	return nMax;
}

// As measured: the rate asked for (CCPUThrottle::GetClockRate) may not be
// the one it runs at
unsigned md_cpu_clock (int bMax)
{
	if (bMax)
	{
		CCPUThrottle *pThrottle = CCPUThrottle::Get ();
		return pThrottle != 0 && pThrottle->IsDynamic ()
		       ? pThrottle->GetMaxClockRate () / 1000000 : 0;
	}

	CBcmPropertyTags Tags;
	TPropertyTagClockRate TagClockRate;
	TagClockRate.nClockId = CLOCK_ID_ARM;
	if (!Tags.GetTag (PROPTAG_GET_CLOCK_RATE_MEASURED, &TagClockRate, sizeof TagClockRate, 4))
	{
		return 0;
	}

	return TagClockRate.nRate / 1000000;
}

int md_power_low (void)
{
	CBcmPropertyTags Tags;
	TPropertyTagSimple Throttled;
	Throttled.nValue = 0;		// (the bits seen before are not cleared)
	if (!Tags.GetTag (PROPTAG_GET_THROTTLED, &Throttled, sizeof Throttled, 4))
	{
		return 0;
	}

	return Throttled.nValue & SystemStateUnderVoltageOccurred ? 1 : 0;
}

int md_session_id (char *pBuffer, unsigned nSize)
{
	static u32 Session[2];
	static bool bDrawn = false;
	if (!bDrawn)
	{
		CBcmRandomNumberGenerator Random;
		Session[0] = Random.GetNumber ();
		Session[1] = Random.GetNumber ();
		bDrawn = true;
	}
	if (pBuffer == 0 || nSize < 17)
	{
		return 0;
	}
	snprintf (pBuffer, nSize, "%08x%08x", (unsigned) Session[1], (unsigned) Session[0]);

	return 16;
}

// (read once: the firmware's answer does not change)
int md_board_serial (char *pBuffer, unsigned nSize)
{
	static u32 Serial[2];
	static int nKnown = -1;
	if (nKnown < 0)
	{
		CBcmPropertyTags Tags;
		TPropertyTagSerial TagSerial;
		nKnown = Tags.GetTag (PROPTAG_GET_BOARD_SERIAL, &TagSerial, sizeof TagSerial)
			 && (TagSerial.Serial[0] | TagSerial.Serial[1]) != 0;
		if (nKnown)
		{
			Serial[0] = TagSerial.Serial[0];	// (the low word)
			Serial[1] = TagSerial.Serial[1];
		}
	}
	if (!nKnown || pBuffer == 0 || nSize < 17)
	{
		return 0;
	}
	snprintf (pBuffer, nSize, "%08x%08x", (unsigned) Serial[1], (unsigned) Serial[0]);
	return 16;
}

void md_lcd_chunk_set (unsigned nBytes)
{
	if (s_pUI != 0) s_pUI->SetLCDChunk (nBytes);
}

unsigned md_lcd_chunk_get (void)
{
	return s_pUI != 0 ? s_pUI->SetLCDChunk (0) : 0;		// (0: only reads it)
}

void md_boot_mark (const char *pName)
{
	if (pName != 0) BootMark (pName);	// it copies the name
}

unsigned md_boot_marks (char *pBuffer, unsigned nSize)
{
	return pBuffer != 0 && nSize > 0 ? BootMarksText (pBuffer, nSize) : 0;
}

// SHARED: Lua asks, the kernel's loop starts it and says so; guard: one context: the main loop
static volatile bool s_bUSBRequested = false;
static volatile int s_nUSBStarted = 0;

void md_usb_start (void)		{ s_bUSBRequested = true; }
int md_usb_started (void)		{ return s_nUSBStarted; }

int md_device_present (const char *pName)
{
	// (a character device, or a block device: a USB drive, umsd1)
	return    pName != 0
	       && (   CDeviceNameService::Get ()->GetDevice (pName, FALSE) != 0
		   || CDeviceNameService::Get ()->GetDevice (pName, TRUE) != 0) ? 1 : 0;
}

int md_pad_read (unsigned nPad, md_pad_state *pState)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->Read (pState) ? 1 : 0;
}

int md_pad_rumble (unsigned nPad, unsigned nMode)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->SetRumble (nMode) ? 1 : 0;
}

int md_pad_led (unsigned nPad, unsigned nMode)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	return pPad != 0 && pPad->SetLED (nMode) ? 1 : 0;
}

void md_test_pad_push (unsigned nPad, const md_pad_state *pState)
{
	CGamePad *pPad = CGamePad::Get (nPad);
	if (pPad != 0) pPad->Inject (pState);
}
bool CLuaAPI::USBRequested (void)	{ return s_bUSBRequested; }
void CLuaAPI::SetUSBStarted (bool bStarted)	{ s_nUSBStarted = bStarted ? 1 : -1; }

// The main loop's times (the kernel's)

static md_loop_info *s_pLoopStats = 0;

void CLuaAPI::SetLoopStats (md_loop_info *pStats)		{ s_pLoopStats = pStats; }

unsigned md_loop_pass (void)
{
	return s_pLoopStats != 0 ? s_pLoopStats->passes : 0;
}

void md_loop_stats (md_loop_info *pStats, int bReset)
{
	if (pStats != 0)
	{
		memset (pStats, 0, sizeof *pStats);
		if (s_pLoopStats != 0) *pStats = *s_pLoopStats;
	}
	if (bReset && s_pLoopStats != 0)
	{
		memset (s_pLoopStats, 0, sizeof *s_pLoopStats);
	}
}
