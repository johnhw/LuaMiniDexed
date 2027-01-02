//
// luaengine.h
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
#ifndef _luaengine_h
#define _luaengine_h

#include "bootguard.h"
#include "bootmode.h"

struct lua_State;
struct lua_Debug;
struct TLuaModule;
class CGPIOPin;

// Owns the LuaJIT state that runs MiniDexed's non-audio logic.
// Must only be used from core 0 (Lua states are not thread-safe).
//
// require() finds modules on the SD card first (SD:/lua/name.lua or
// SD:/lua/name/init.lua), then among the modules built into the kernel
// (src/lua/*.lua), so any built-in module can be replaced from the SD card.
// The card has none of them: lua.restore_modules writes them there, to be edited, and
// the release has them in lua-modules/ (lua/embed.py --sd). A
// module on the SD card that does not load (a syntax error) is logged, and
// the built-in one is used. Such a copy says itself, by its last line (CopyMark in luaengine.cpp),
// whether it was edited: if not, the built-in module is used, so a card with
// copies works with a new kernel; edited ones are used, with a warning if they are another build's.
class CLuaEngine
{
public:
	CLuaEngine (void);
	~CLuaEngine (void);

	// Creates the Lua state and opens the standard libraries (including
	// jit, ffi and bit). print() goes to the Circle logger. In safe mode
	// only the built-in modules are found (not those on the SD card), and
	// the global MINIDEXED_SAFE is true (no user scripts or startup.lua).
	bool Initialize (void);

	// Closes the Lua state and makes a new one (then load the settings
	// and Start() again). bSafe: in safe mode.
	bool Restart (bool bSafe);
	bool IsSafe (void) const	{ return m_bSafe; }
	void SetSafe (bool bSafe)	{ m_bSafe = bSafe; }	// (before Initialize: a safe boot)
	// From now on, and in every later state, modules come from the kernel only,
	// not from the SD card (boot.mode without scripts). True if one that is
	// loaded came from the card
	bool BuiltInOnly (void);
	bool ResetButtonDown (void) const	{ return m_nResetHeldMs != 0; }

	// The most memory Lua may use, in MB (0: all but 64 MB of the C heap);
	// past it, Lua gets "not enough memory" instead of C++ running out.
	// One block may be up to 16 MB (a table of 1M values, a 16 MB string).
	static void SetMemoryLimit (unsigned nMB);
	// Lua was refused memory (its limit or the heap's reserve) since it
	// started: the heap's lists keep what it freed, for those sizes only,
	// so a new Lua may find little (CKernel::Reset reboots instead)
	static bool MemoryRanOut (void);
	// Memory was refused, and Lua is as full again: who begins something large frees the garbage first (jobs.lua)
	static bool NeedsCollecting (void);
	// While a job's step runs (jobs.lua: saves) Lua may go 16 MB nearer the heap's end
	static void SetJob (bool bJob);

	// The watchdog: a kernel timer every 10 ms, while Lua runs (main.tick,
	// and with ten times the limits the start and any call from C++
	// outside a tick). After nStopMs the Lua code running is interrupted
	// with an error (only code the interpreter runs: user code is not
	// compiled); after nRebootS the system reboots. 0: never. After a
	// tick, note ons that waited for Lua longer than nLateMs are skipped
	// (they would sound late; 0: never). It also watches the reset button
	// (a GPIO pin to ground, held nResetHoldMs: a safe reset; on to
	// nUnlockHoldMs with the card locked: a reboot that opens it). May be
	// called again with new values (the boot starts it with the defaults,
	// before the settings are read).
	void StartWatchdog (unsigned nLateMs, unsigned nStopMs, unsigned nRebootS,
			    unsigned nResetPin, unsigned nResetHoldMs, unsigned nUnlockHoldMs);
	unsigned GetResetPin (void) const	{ return m_nResetPin; }		// 0: none
	void EnableWatchdog (bool bEnable);	// on: its time starts again
	// For another task: the main loop is inside Lua, so it waits for something, the card most likely
	bool IsInTick (void) const	{ return m_bInTick; }
	bool IsWatchdogEnabled (void) const	{ return m_bWatchdogEnabled; }
	// Its time starts again; the hardware watchdog's too (CBootGuard::Kick), so
	// that long card work that Lua kicks for (with the Lua watchdog off: a
	// test; or a slow step of the boot) does not restart the Pi. A Lua stuck elsewhere still does
	void KickWatchdog (void);
	// A new piece of work in the same pass (the console's next command):
	// the hard stop counts from now, unless this pass is past it already
	void NewPass (void);

	// A full reset (a new Lua state, the default performance), done by the
	// main loop after the tick (TakeResetRequest). If Lua is stuck, the
	// system reboots instead. IRQ safe.
	void RequestReset (bool bSafe);
	enum TResetRequest { ResetNone, ResetNormal, ResetSafe };
	TResetRequest TakeResetRequest (void);

	// A reboot into Mode, that boot only (bootmode.h: Normal is the way out
	// of a locked card): as RequestReset, by the main loop after the tick, or
	// at once if Lua is stuck. IRQ safe. TakeRebootRequest: the main loop asks
	// (Unknown: the settings' mode), and lets a save end first, for so long at the most
	static const unsigned RebootLatestSeconds = 330;
	void RequestReboot (CBootMode::TMode Mode = CBootMode::Unknown);
	bool TakeRebootRequest (void);

	static CLuaEngine *Get (void)	{ return s_pThis; }

	// One watchdog check (from its kernel timer, IRQ context)
	void Watchdog (void);

	// Runs a chunk of Lua source; errors are logged with a traceback
	bool RunString (const char *pSource, const char *pChunkName = "=string");

	// Calls require(pModule)[pFunction] with the nArgs values on top of
	// the stack. On success leaves nResults results on the stack; on
	// failure logs the error with a traceback and pops the arguments.
	// Both are watched (StartWatchdog) when called outside a tick.
	bool CallFunction (const char *pModule, const char *pFunction,
			   int nArgs, int nResults);

	// Calls main.start() (lua/main.lua) once the system is up, and keeps
	// main.tick for Tick()
	bool Start (void);

	// Calls main.tick() from the main loop
	void Tick (void);

	// main.tick() failed: Lua has stopped (the kernel resets it)
	bool HasStopped (void) const	{ return m_bTickFailed; }

	lua_State *GetState (void)	{ return m_pState; }
	static const char *ErrorText (lua_State *L, int nIndex);	// for a log: never 0

private:
	bool CollectAll (void);
	bool Call (int nArgs, int nResults = 0);	// pcall with traceback, logs errors

	static int SDSearcher (lua_State *L);
	static int CardModule (lua_State *L);
	static int EmbeddedSearcher (lua_State *L);
	static bool LoadBytecode (lua_State *L, const TLuaModule *pModule);
	static void IndexCard (void);
	static bool OnCard (lua_State *L, const char *pName);

	static int Print (lua_State *L);
	static int Panic (lua_State *L);

	bool CallUnwatched (const char *pModule, const char *pFunction,
			    int nArgs, int nResults);
	// Pushes MODULE.FUNCTION; false (logged, nothing pushed) if there is none
	bool PushFunction (const char *pModule, const char *pFunction);

	static void StopHook (lua_State *L, lua_Debug *pDebug);
	void BeginWatch (unsigned nScale);	// the limits times nScale
	void EndWatch (void);

private:
	lua_State *m_pState;
	int m_nTickRef;			// registry reference to main.tick, or LUA_NOREF
	// debug.traceback as Lua started, Call's message handler: a script may
	// set the global debug to anything (a "debug = true" flag), and
	// indexing that in Call, outside any pcall, was an unprotected error:
	// a panic, which halts the Pi (at every boot, from a script on the card)
	int m_nTracebackRef;
	bool m_bTickFailed;
	bool m_bSafe;
	bool m_bBuiltIn;		// BuiltInOnly
	static bool s_bCardUsed;	// a module of the card's was run

	// the watchdog (see StartWatchdog)
	bool m_bWatchdogStarted;
	volatile bool m_bWatchdogEnabled;	// SHARED: core 0 sets it, the watchdog's interrupt reads; guard: atomic
	unsigned m_nLateUs, m_nStopUs, m_nRebootUs, m_nResetHoldMs, m_nUnlockHoldMs;
	CGPIOPin *m_pResetPin;
	unsigned m_nResetPin;
	unsigned m_nResetHeldMs;		// (NotSeenUp: down since the start)
	static const unsigned NotSeenUp = 0x80000000;

	// SHARED: the main loop as a pass begins and goes on, the watchdog's interrupt reads; guard: atomic
	volatile bool m_bInTick;
	volatile unsigned m_nTickStart;		// clock ticks (us), from the last kick
	volatile unsigned m_nTickBegin;		// the tick's start (the log, the hard stop)

	bool PastHardStop (unsigned nNow) const;
	static bool Stopped (lua_State *L);
	// SHARED: LuaJIT's hook, from here and from the watchdog's interrupt; guard: irq off
	static void SetHookSafely (lua_State *L, bool bStop);

	int StopCount (unsigned nNow) const;
	// A limit (us) as the clock, of 32 bits, can count it at this scale
	// (lua.watchdog_reboot of 3600 s at the boot's 10 never came: E12)
	bool IsStuck (void) const;
	unsigned Limit (unsigned nUs) const
	{
		const unsigned nMost = 4000000000u / m_nWatchScale;
		return nUs < nMost ? nUs : nMost;
	}
	// lua.watchdog_stop, or the start's (ten times it: BeginWatch): never under
	// ten times a second, whatever the setting (a start cut short is no Lua),
	// nor (0 neither) so long that the hardware watchdog comes first: a script
	// that loops as it loads is to be stopped, with a word, not restart the Pi
	unsigned StopUs (void) const
	{
		if (m_nWatchScale == 1)
		{
			return m_nStopUs;
		}
		const unsigned nMost = CBootGuard::GetWatchdog () * 1000000 / 3 * 2 / m_nWatchScale;
		const unsigned nUs = m_nStopUs != 0 && m_nStopUs < 1000000 ? 1000000 : m_nStopUs;
		return nMost != 0 && (nUs == 0 || nUs > nMost) ? nMost : nUs;
	}
	static void StopFromC (lua_State *L);
	// SHARED: the main loop, and the watchdog's interrupt that says it is late; guard: atomic
	volatile unsigned m_nStopStart;		// the same, or the last stop: the stop limit counts from it
	volatile bool m_bLate;			// this tick ran past m_nLateUs
	volatile unsigned m_nStops;		// interruptions during this tick
	unsigned m_nStoppedTicks;		// ticks in a row the watchdog stopped
	unsigned m_nHungryTicks = 0;	// ... that ran out of memory
	int m_nCollectRef;		// collectgarbage, to call when there is no memory

	// SHARED: an interrupt asks (the button, SysEx), the main loop takes it; guard: atomic
	volatile TResetRequest m_ResetRequest;
	volatile bool m_bRebootRequest;
	volatile unsigned m_nWatchScale;

	static CLuaEngine *s_pThis;
};

#endif
