//
// kernel.h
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
#ifndef _kernel_h
#define _kernel_h

#include "circle_stdlib_app.h"
#include <circle/cputhrottle.h>
#include <circle/bcmwatchdog.h>
#include <circle/gpiomanager.h>
#include <circle/i2cmaster.h>
#include <circle/spimaster.h>
#include <circle/usb/usbcontroller.h>
#include <circle/sched/scheduler.h>
#include "config.h"
#include "minidexed.h"
#include "luaengine.h"
#include "luaapi.h"

class CKernel : public CStdlibAppStdio
{
public:
	CKernel (void);
	~CKernel (void);

	bool Initialize (void);

	void Run (void);		// (does not return)

private:
	static void PanicHandler (void);
	void StartWatchdog (void);	// the Lua watchdog, with m_Config's values
	void Reset (bool bSafe);	// a full reset (CLuaEngine::RequestReset)
	void LuaFailed (const char *pWhy);	// Lua stays stopped: the Pi restarts soon
	void LuaStopped (void);		// main.tick() failed: an automatic reset
	void KickHardwareWatchdog (void);
	static void KickHardwareWatchdogFromLua (void);	// (at most once a second)
	void CheckAudio (unsigned nNow);
	static boolean USBWanted (u16 usVendor, u16 usProduct);
	static boolean USBOnlyMIDI (const char *pName);

private:
	// do not change this order
	CConfig		m_Config;
	CCPUThrottle	m_CPUThrottle;
	CGPIOManager	m_GPIOManager;
	CI2CMaster	m_I2CMaster;
	CSPIMaster	*m_pSPIMaster;
	CMiniDexed	*m_pDexed;
	CUSBController *m_pUSB;
	enum TUSBState { USBNotStarted, USBStarted, USBFailed };
	TUSBState	m_USBState;		// StartUSB(): after the boot's performance
	unsigned	m_nLuaStartTicks;	// for the latest time to start USB
	bool StartUSB (void);
	bool CardWriteDue (unsigned nSeconds) const;
	CScheduler	m_Scheduler;
	CLuaEngine	m_Lua;

	// Run: when it began, or the last full reset; and whether it has run
	// CBootGuard::StableSeconds since
	unsigned	m_nStableStart;
	bool		m_bStable;
	bool		m_bSettled;		// and SettledSeconds

	bool		m_bLuaFailed;		// LuaFailed(): no more automatic resets
	const char	*m_pLuaFailed;		// why, and
	unsigned	m_nLuaFailedTicks;	// when (us)
	u64		m_nUSBStart;		// clock ticks (us): USBWanted
	bool		m_bAutoReset;		// LuaStopped() reset it, and it has not been stable since

	// The chip's watchdog restarts the Pi when the main loop has not run
	// for lua.watchdog_hardware seconds (a hang outside Lua's watchdog)
	CBcmWatchdog	m_HardwareWatchdog;
	unsigned	m_nHardwareWatchdogS;	// 0: off
	unsigned	m_nHardwareKickTicks;	// the last kick
	unsigned	m_nAudioChunks;		// CheckAudio: the chunks written, at
	unsigned	m_nAudioTicks;		// this time
	bool		m_bAudioStopped;	// none for AudioStallMicros: no more kicks
	bool		m_bRebootAsked;		// CLuaEngine::RequestReboot, at
	unsigned	m_nRebootAskedTicks;	// this time (us)

	// md_loop_stats (luaapi.h): the main loop's times (core 0 only)
	md_loop_info	m_LoopStats;

	static void SplitMemory (unsigned nLuaMB);

	static CKernel *s_pThis;
};

#endif
