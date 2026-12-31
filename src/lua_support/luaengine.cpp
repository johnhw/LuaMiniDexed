//
// luaengine.cpp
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
#include "luaengine.h"
#include "execmem.h"
#include "luaapi.h"
#include "bootguard.h"
#include "inflate.h"
#include "sha1.h"
#include <circle/logger.h>
#include <circle/timer.h>
#include <circle/synchronize.h>
#include <circle/gpiopin.h>
#include <circle/startup.h>
#include <circle/memory.h>
#include <circle/memorymap.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <luajit.h>
#include <fatfs/ff.h>
}

LOGMODULE ("lua");

// Lua modules built into the kernel (luamodules.S, generated from lua/*.lua
// by lua/embed.py): raw deflate data, with the size and FNV-1a hash of the
// source
struct TLuaModule
{
	const char *pName;
	const char *pStart;		// the source, deflated
	const char *pEnd;
	uintptr_t nSize;
	uintptr_t nHash;
	const char *pBytecode;		// its bytecode, deflated (0: none)
	const char *pBytecodeEnd;
	uintptr_t nBytecodeSize;
	uintptr_t nBytecodeHash;
};

extern "C" const TLuaModule LuaEmbeddedModules[];
extern "C" const char LuaEmbeddedBuild[];	// their build stamp (embed.py)

// Where require() looks for modules on the SD card
static const char LuaPath[] = "SD:/lua/?.lua;SD:/lua/?/init.lua";
static const char LuaDir[] = "SD:/lua/";

// A copy of a built-in module (lua.restore_modules, embed.py --sd) says that it is one by its last
// line, with the hash (TLuaModule::nHash) of the text before it. Unedited, it is not used:
// the built-in module is, so that a kernel update never runs the code of the build it came from
static const char CopyMark[] = "--@ as built: ";	// and 8 hex digits
static const size_t CopyMarkSize = sizeof CopyMark - 1 + 8 + 1;		// (with its line's end)

// The .lua files in SD:/lua/ and its folders when Lua started (IndexCard):
// a module that is not among them is not looked for on the card, which
// saves two failed opens (about 3.5 ms on a Pi 4) for each built-in module.
// Paths are lower case (FAT ignores case), relative ("foo/bar.lua"). A card
// with more files, or package.path changed, is searched as before.
static const unsigned MaxCardModules = 256;
static char s_CardModules[MaxCardModules][48];
static unsigned s_nCardModules = 0;
static bool s_bCardIndexed = false;

// Executable memory for JIT machine code and FFI callbacks
static const size_t ExecMemPoolSize = 2 * 1024 * 1024;
static const size_t ExecMemCallbackReserve = 64 * 1024;	// not used for JIT code

CLuaEngine *CLuaEngine::s_pThis = 0;

// Lua's memory is limited, so that a script that takes all it can gets
// "not enough memory" (and Lua is reset), rather than C++ running out
// (which stops the kernel). LuaJIT allocates through s_pBaseAlloc (the C
// heap); LimitedAlloc counts the bytes, as the heap's block sizes round
// them up, and refuses to grow past the limit. A block bigger than the
// heap's largest size is refused too: freed, it would be lost for good
// (Circle's heap; tools/circle-build.sh sets the sizes).
static const size_t MemoryReserve = 64 * 1024 * 1024;	// the heap kept for C++
static const size_t MinMemoryLimit = 32 * 1024 * 1024;
static const size_t s_BlockSizes[] = { HEAP_BLOCK_BUCKET_SIZES };
static const unsigned NumBlockSizes = sizeof s_BlockSizes / sizeof s_BlockSizes[0];
static lua_Alloc s_pBaseAlloc = 0;
static long long s_nLuaBytes = 0;	// (the new state's first blocks, not counted
					//  in sizes, can take it a little below 0)
static size_t s_nMemoryLimit = 0;
static unsigned s_nRefused = 0;	// refused at the limit or the reserve
static long long s_nCeiling = 0;	// what Lua had when it was refused a block, with that: the limit, or less when
					//  the heap had no more. Near it the garbage is freed
static unsigned s_nCollectedAt = 0;	// CollectAll's last end, in us
static unsigned s_nCollectWait = 0;	// and how long till the next, near the limit

// The heap's block size for nSize, or 0 if it is too big
static size_t BlockSize (size_t nSize)
{
	if (nSize == 0)
	{
		return 0;
	}
	for (unsigned i = 0; i < NumBlockSizes; i++)
	{
		if (nSize <= s_BlockSizes[i])
		{
			return s_BlockSizes[i];
		}
	}

	return 0;
}

static size_t HeapFree (void)
{
	// (LuaJIT's blocks and C++'s new come from below 1 GB, whatever the Pi
	// has above it: HEAP_DEFAULT_MALLOC, HEAP_DEFAULT_NEW)
	return CMemorySystem::Get ()->GetHeapFreeSpace (HEAP_LOW);
}

static void Refused (long long nMore)
{
	s_nRefused++;
	if (s_nLuaBytes + nMore < s_nCeiling) s_nCeiling = s_nLuaBytes + nMore;
}

static void *LimitedAlloc (void *pParam, void *pBlock, size_t nOldSize, size_t nNewSize)
{
	size_t nOld = pBlock != 0 ? BlockSize (nOldSize) : 0;
	size_t nNew = BlockSize (nNewSize);

	// Shrinking to a smaller bucket: the heap's realloc keeps the old
	// block, so the bytes counted would be too few (a table rehashed
	// small, at each GC, held its old size uncounted: the limit could be
	// passed many times over). A block of the new size and a copy; if
	// there is none, the old block kept (and counted as the heap does)
	if (pBlock != 0 && nNewSize != 0 && nNewSize < nOldSize && nNew != 0 && nNew < nOld)
	{
		void *pResult = (*s_pBaseAlloc) (pParam, 0, 0, nNewSize);
		if (pResult != 0)
		{
			memcpy (pResult, pBlock, nNewSize);
			(*s_pBaseAlloc) (pParam, pBlock, nOldSize, 0);
			s_nLuaBytes += (long long) nNew - (long long) nOld;

			return pResult;
		}
	}

	if (nNewSize == 0 || (pBlock != 0 && (nNewSize <= nOldSize || nNew == nOld)))
	{
		// freeing, shrinking or growing within the block: as the heap does it
		void *pResult = (*s_pBaseAlloc) (pParam, pBlock, nOldSize, nNewSize);
		if (pResult != 0 || nNewSize == 0)
		{
			s_nLuaBytes += (long long) nNew - (long long) nOld;
		}

		return pResult;
	}

	if (nNew == 0)
	{
		return 0;	// LuaJIT: "not enough memory" (too big a block)
	}
	if (s_nLuaBytes + (long long) nNew - (long long) nOld > (long long) s_nMemoryLimit)
	{
		Refused ((long long) nNew - (long long) nOld);
		return 0;
	}

	// The limit counts Lua's blocks; the heap is checked too. A block the
	// heap frees waits in a list for its own size only (string building
	// leaves bigger and bigger ones), so a Lua within its limit could still
	// leave C++ nothing (found on the Pi: 852 MB of Lua, 2.6 MB of heap
	// left, the kernel stopped). A new block that took the heap's untouched
	// space below the reserve is given back; one from the lists is not
	// (a Lua just reset reuses the old one's). Growing is a new block and a
	// copy, so the old one is still there if the new is refused.
	size_t nFreeBefore = HeapFree ();
	void *pResult = (*s_pBaseAlloc) (pParam, 0, 0, nNewSize);
	if (pResult == 0)
	{
		Refused ((long long) nNew - (long long) nOld);
		return 0;
	}
	size_t nFree = HeapFree ();
	if (nFree < nFreeBefore && nFree < MemoryReserve / 2)
	{
		(*s_pBaseAlloc) (pParam, pResult, nNewSize, 0);
		Refused ((long long) nNew - (long long) nOld);

		return 0;
	}
	if (pBlock != 0)
	{
		memcpy (pResult, pBlock, nOldSize);
		(*s_pBaseAlloc) (pParam, pBlock, nOldSize, 0);
	}
	s_nLuaBytes += (long long) nNew - (long long) nOld;

	return pResult;
}

static bool NearCeiling (void)
{
	return s_nLuaBytes > s_nCeiling / 4 * 3;
}

bool CLuaEngine::NeedsCollecting (void)
{
	return s_nRefused != 0 && NearCeiling ();
}

bool CLuaEngine::MemoryRanOut (void)
{
	return s_nRefused != 0;
}

void CLuaEngine::SetMemoryLimit (unsigned nMB)
{
	if (nMB != 0)
	{
		// (less would not even start Lua: out of memory at every boot)
		s_nMemoryLimit = (size_t) nMB * 1024 * 1024;
		if (s_nMemoryLimit < MinMemoryLimit)
		{
			LOGWARN ("lua.memory_limit: %u MB is too little: %u MB", nMB,
				 (unsigned) (MinMemoryLimit / (1024 * 1024)));
			s_nMemoryLimit = MinMemoryLimit;
		}
	}
	else
	{
		// all but the reserve of the heap free now, Lua's own included
		size_t nFree = HeapFree ()
			       + (s_nLuaBytes > 0 ? (size_t) s_nLuaBytes : 0);
		s_nMemoryLimit = nFree > MemoryReserve + MinMemoryLimit ? nFree - MemoryReserve
									: MinMemoryLimit;
	}

	s_nCeiling = s_nMemoryLimit;
	LOGNOTE ("Lua may use %u MB", (unsigned) (s_nMemoryLimit / (1024 * 1024)));
}

// Everything Lua can do without is freed, which it does not try by itself when a
// block is refused. True if that made room: a quarter of the limit
bool CLuaEngine::CollectAll (void)
{
	if (m_nCollectRef == LUA_NOREF) return false;
	const unsigned nStart = CTimer::GetClockTicks ();
	lua_rawgeti (m_pState, LUA_REGISTRYINDEX, m_nCollectRef);
	if (lua_pcall (m_pState, 0, 0, 0) != 0)		// (no Call: its message takes memory)
	{
		lua_pop (m_pState, 1);
		return false;
	}
	// (20 times as long as it took: a script may keep that much for good)
	s_nCollectedAt = CTimer::GetClockTicks ();
	s_nCollectWait = (s_nCollectedAt - nStart) * 20;
	if (s_nCollectWait < 200000) s_nCollectWait = 200000;
	return s_nLuaBytes < (long long) s_nMemoryLimit / 4 * 3;
}

// The collector's pause: Lua's memory after a cycle, in percent of what the
// last one left, at which the next begins
static const int StartPause = 1000;
static const int RunPause = 200;		// (LuaJIT's own)

static const unsigned WatchdogPeriodMs = 10;
static const unsigned MinStopMs = 100;		// lua.watchdog_stop: less stopped what is only slow
// A tick (a pass of the main loop's Lua, or the start's steps) is stopped
// after this long whatever kicked the watchdog meanwhile (md_watchdog_kick:
// each card access, each console command): Lua that loops over them would
// never be stopped, and would keep the hardware watchdog fed too. The
// start's ticks (scale 10) get three times as long.
static const unsigned HardStopUs = 10000000;

CLuaEngine::CLuaEngine (void)
:	m_pState (0),
	m_nTickRef (LUA_NOREF),
	m_nTracebackRef (LUA_NOREF),
	m_bTickFailed (false),
	m_bSafe (false),
	m_bBuiltIn (false),
	m_bWatchdogStarted (false),
	m_bWatchdogEnabled (true),
	m_nLateUs (0), m_nStopUs (0), m_nRebootUs (0), m_nResetHoldMs (0), m_nUnlockHoldMs (0),
	m_pResetPin (0),
	m_nResetPin (0),
	m_nResetHeldMs (0),
	m_bInTick (false),
	m_nTickStart (0),
	m_nTickBegin (0),
	m_nStopStart (0),
	m_bLate (false),
	m_nStops (0),
	m_nStoppedTicks (0),
	m_nCollectRef (LUA_NOREF),
	m_ResetRequest (ResetNone),
	m_bRebootRequest (false),
	m_nWatchScale (1)
{
	s_pThis = this;
}

CLuaEngine::~CLuaEngine (void)
{
	if (m_pState != 0)
	{
		lua_close (m_pState);
		m_pState = 0;
	}
}

// LuaJIT's C-stack floor (luajit-baremetal.diff): a call from C into Lua
// below it is a "stack overflow" error, not an overflow of core 0's stack
// (Lua runs on it: MEM_KERNEL_END up to MEM_KERNEL_STACK) into the memory
// below, which nothing guards. CStackReserve is left for the error's
// unwinding and the C a last call runs.
extern "C" uintptr_t lj_cstack_floor;
// LuaJIT's stop for its pattern matcher (luajit-baremetal.diff): set with
// the stop hook, as a match runs in C where the hook does not
// SHARED: the watchdog's interrupt sets it, LuaJIT's matcher and the main loop clear it; guard: atomic
extern "C" volatile int lj_stop_c;
extern "C" void (*lj_stop_c_fn) (lua_State *L);
static const uintptr_t CStackReserve = 32 * 1024;

bool CLuaEngine::Initialize (void)
{
	assert (m_pState == 0);
#ifndef HOST_KERNEL	// (the host kernel's stack is elsewhere: host.cpp sets the floor, once)
	lj_cstack_floor = MEM_KERNEL_END + CStackReserve;
#endif
	lj_stop_c_fn = StopFromC;

	m_pState = luaL_newstate ();
	if (m_pState == 0)
	{
		LOGERR ("Cannot create Lua state");

		return false;
	}

	// The bytes the new state has (the last state's are gone), then each
	// allocation counted
	void *pParam;
	s_pBaseAlloc = lua_getallocf (m_pState, &pParam);
	s_nLuaBytes = (long long) lua_gc (m_pState, LUA_GCCOUNT, 0) * 1024
		      + lua_gc (m_pState, LUA_GCCOUNTB, 0);
	if (s_nMemoryLimit == 0)
	{
		SetMemoryLimit (0);
	}
	lua_setallocf (m_pState, LimitedAlloc, pParam);
	s_nRefused = 0;
	s_nCollectWait = 0;

	lua_atpanic (m_pState, Panic);

	// The start's garbage is mostly left to lie (Start has the collector as
	// it should be after it): each cycle would mark the modules again
	lua_gc (m_pState, LUA_GCSETPAUSE, StartPause);

	luaL_openlibs (m_pState);
	lua_getglobal (m_pState, "collectgarbage");
	m_nCollectRef = luaL_ref (m_pState, LUA_REGISTRYINDEX);

	lua_getglobal (m_pState, "debug");
	lua_getfield (m_pState, -1, "traceback");
	m_nTracebackRef = luaL_ref (m_pState, LUA_REGISTRYINDEX);
	lua_pop (m_pState, 1);

	lua_pushcfunction (m_pState, Print);
	lua_setglobal (m_pState, "print");

	if (m_bSafe)
	{
		lua_pushboolean (m_pState, 1);
		lua_setglobal (m_pState, "MINIDEXED_SAFE");
	}

	// Which Lua state of this boot this is: 1 the first (lua/console.lua
	// runs SD:/test/boot.cmd in that one only)
	static unsigned s_nStarts = 0;
	lua_pushinteger (m_pState, ++s_nStarts);
	lua_setglobal (m_pState, "MINIDEXED_START");

	// The C functions Lua calls through the FFI (lua/native.lua)
	CLuaAPI::Register (m_pState);

	// Module search: SD card first (instead of Lua's own file searcher),
	// then the built-in modules
	lua_getglobal (m_pState, "package");
	lua_pushstring (m_pState, m_bSafe || m_bBuiltIn ? "" : LuaPath);
	lua_setfield (m_pState, -2, "path");
	lua_pushstring (m_pState, "");
	lua_setfield (m_pState, -2, "cpath");
	lua_getfield (m_pState, -1, "loaders");
	lua_pushcfunction (m_pState, SDSearcher);
	lua_rawseti (m_pState, -2, 2);
	lua_pushcfunction (m_pState, EmbeddedSearcher);
	lua_rawseti (m_pState, -2, (int) lua_objlen (m_pState, -2) + 1);
	lua_pop (m_pState, 2);

	if (!m_bSafe && !m_bBuiltIn)
	{
		CheckBuild ();
		IndexCard ();
	}

	// The JIT compiler needs executable memory for its machine code
	if (   CExecutableMemory::IsAvailable ()
	    || CExecutableMemory::Initialize (ExecMemPoolSize))
	{
		char Buffer[80];
		snprintf (Buffer, sizeof Buffer,
			  "if jit.opt then jit.opt.start('maxmcode=%u') end",
			  (unsigned) ((CExecutableMemory::GetPoolSize () - ExecMemCallbackReserve) / 1024));
		RunString (Buffer, "=init");
	}
	else
	{
		luaJIT_setmode (m_pState, 0, LUAJIT_MODE_ENGINE | LUAJIT_MODE_OFF);
	}

	lua_getglobal (m_pState, "jit");
	lua_getfield (m_pState, -1, "status");
	lua_call (m_pState, 0, 1);
	LOGNOTE ("%s initialized, JIT compiler %s", LUAJIT_VERSION,
		 lua_toboolean (m_pState, -1) ? "on" : "off");
	lua_pop (m_pState, 2);

	return true;
}

bool CLuaEngine::s_bCardUsed = false;

bool CLuaEngine::BuiltInOnly (void)
{
	assert (m_pState != 0);
	m_bBuiltIn = true;
	lua_getglobal (m_pState, "package");
	lua_pushstring (m_pState, "");
	lua_setfield (m_pState, -2, "path");
	lua_pop (m_pState, 1);
	return s_bCardUsed;
}

bool CLuaEngine::RunString (const char *pSource, const char *pChunkName)
{
	assert (m_pState != 0);
	assert (pSource != 0);

	if (luaL_loadbuffer (m_pState, pSource, strlen (pSource), pChunkName) != 0)
	{
		LOGERR ("%s", lua_tostring (m_pState, -1));
		lua_pop (m_pState, 1);

		return false;
	}

	bool bWatch = !m_bInTick;
	if (bWatch)
	{
		BeginWatch (10);
	}
	bool bOK = Call (0);
	if (bWatch)
	{
		EndWatch ();
	}

	return bOK;
}

// Outside a tick or the start (the boot's config.load and splash, a
// reset's hooks) the call is watched itself, with the start's limits: a
// module on the card that loops is stopped there too
bool CLuaEngine::CallFunction (const char *pModule, const char *pFunction,
			       int nArgs, int nResults)
{
	bool bWatch = !m_bInTick;
	if (bWatch)
	{
		BeginWatch (10);
	}
	bool bOK = CallUnwatched (pModule, pFunction, nArgs, nResults);
	if (bWatch)
	{
		EndWatch ();
	}

	return bOK;
}

bool CLuaEngine::CallUnwatched (const char *pModule, const char *pFunction,
				int nArgs, int nResults)
{
	assert (m_pState != 0);
	int nBase = lua_gettop (m_pState) - nArgs;
	assert (nBase >= 0);
	if (!PushFunction (pModule, pFunction))
	{
		lua_settop (m_pState, nBase);

		return false;
	}
	lua_insert (m_pState, nBase+1);		// function below the arguments

	return Call (nArgs, nResults);
}

bool CLuaEngine::PushFunction (const char *pModule, const char *pFunction)
{
	lua_State *L = m_pState;

	// require (pModule)
	lua_getglobal (L, "require");
	lua_pushstring (L, pModule);
	if (!Call (1, 1))
	{
		return false;
	}

	// (a module that returns no table, such as an SD copy that returns
	// nothing, must not be indexed here: the error would be unprotected)
	if (lua_istable (L, -1))
	{
		lua_getfield (L, -1, pFunction);
	}
	else
	{
		lua_pushnil (L);
	}
	lua_remove (L, -2);
	if (!lua_isfunction (L, -1))
	{
		LOGERR ("%s.%s is not a function", pModule, pFunction);
		lua_pop (L, 1);

		return false;
	}

	return true;
}

bool CLuaEngine::Start (void)
{
	assert (m_pState != 0);

	// The boot is watched too, with ten times the limits: it reads the SD
	// card, which may be slow
	BeginWatch (10);
	bool bStarted = CallFunction ("main", "start", 0, 0);
	EndWatch ();
	lua_gc (m_pState, LUA_GCSETPAUSE, RunPause);
	lua_gc (m_pState, LUA_GCRESTART, -1);
	if (!bStarted || !PushFunction ("main", "tick"))
	{
		return false;
	}

	m_nTickRef = luaL_ref (m_pState, LUA_REGISTRYINDEX);

	return true;
}

void CLuaEngine::Tick (void)
{
	md_trace_flush ();

	if (m_nTickRef == LUA_NOREF || m_bTickFailed)
	{
		return;
	}

	lua_rawgeti (m_pState, LUA_REGISTRYINDEX, m_nTickRef);

	const unsigned nRefused = s_nRefused;
	BeginWatch (1);
	bool bOK = Call (0);
	EndWatch ();

	// Refused memory in this pass (a script that took all it could): what is
	// garbage by now is freed, and if that makes room it goes on, as after a
	// stop. Three passes in a row that end so: Lua needs more than there is.
	// Near the limit it is freed too, now and then, before anything is
	// refused (the collector's own cycle would begin past it). Near what it
	// had when the heap refused it, also: what a script left would keep the
	// heap full, and a save would be refused next
	const bool bHungry = s_nRefused != nRefused;
	const bool bNear =    NearCeiling ()
			   && CTimer::GetClockTicks () - s_nCollectedAt > s_nCollectWait;
	if ((bHungry || bNear) && CollectAll () && !bOK && ++m_nHungryTicks < 3)
	{
		LOGWARN ("main.tick() ran out of memory; it goes on");
		BeginWatch (1);
		CallFunction ("main", "interrupted", 0, 0);
		EndWatch ();

		return;
	}

	if (!bOK)
	{
		// Stopped by the watchdog where nothing caught the error (the stop
		// can land anywhere, the main loop's own code too, once a long C
		// call returns): not a broken tick(), which goes on next time.
		// Three such ticks in a row: Lua is stuck.
		if (m_nStops > 0 && ++m_nStoppedTicks < 3)
		{
			LOGWARN ("main.tick() was stopped by the watchdog; it goes on");

			// (without the script that was running: it would hold up
			// every pass)
			BeginWatch (1);
			CallFunction ("main", "interrupted", 0, 0);
			EndWatch ();

			return;
		}

		// Stop calling a failing tick(), so the log is not flooded (the
		// kernel restarts Lua). The serial console runs in tick() too.
		LOGERR ("main.tick() failed, Lua stopped");
		m_bTickFailed = true;
	}
	else
	{
		m_nStoppedTicks = m_nHungryTicks = 0;
	}
}

void CLuaEngine::BeginWatch (unsigned nScale)
{
	m_nWatchScale = nScale;
	m_nTickStart = CTimer::GetClockTicks ();
	m_nTickBegin = m_nTickStart;
	m_nStopStart = m_nTickStart;
	m_nStops = 0;
	m_bLate = false;
	m_bInTick = true;
}

void CLuaEngine::EndWatch (void)
{
	m_bInTick = false;
	SetHookSafely (m_pState, false);
	lj_stop_c = 0;

	unsigned nNow = CTimer::GetClockTicks ();
	unsigned nUs = nNow - m_nTickStart;
	if (m_bLate || (m_nLateUs != 0 && nUs / m_nWatchScale >= Limit (m_nLateUs)))
	{
		// m_bLate: the watchdog saw it (the tick may have been timed
		// again since, md_watchdog_kick)
		m_bLate = false;
		// the MIDI waited: the note ons that are now too late are skipped
		CLuaAPI::MarkLateNoteOns (m_nLateUs);
		// the whole tick (the watchdog's time starts again after each
		// card access: md_watchdog_kick)
		nUs = nNow - m_nTickBegin;
		if (m_nWatchScale == 1)
		{
			LOGWARN ("Lua was busy for %u ms (stopped %u times); "
				 "late note ons skipped", nUs / 1000, m_nStops);
		}
		else
		{
			LOGNOTE ("Lua start took %u ms", nUs / 1000);
		}
	}
}

bool CLuaEngine::Restart (bool bSafe)
{
	if (m_pState != 0)
	{
		lua_close (m_pState);
		m_pState = 0;
	}
	m_nTickRef = LUA_NOREF;
	m_bTickFailed = false;
	m_nStoppedTicks = m_nHungryTicks = 0;
	m_nCollectRef = LUA_NOREF;
	m_bSafe = bSafe;
	// The watchdog on again: the old state's "watchdog off" (the console's,
	// for a long test) must not outlive it, nor the loop it let run
	m_bWatchdogEnabled = true;

	return Initialize ();
}

// ---------------------------------------------------------------------------
// Watchdog

static void WatchdogHandler (TKernelTimerHandle hTimer, void *pParam, void *pContext)
{
	CLuaEngine::Get ()->Watchdog ();
	CTimer::Get ()->StartKernelTimer (MSEC2HZ (WatchdogPeriodMs), WatchdogHandler);
}

void CLuaEngine::StartWatchdog (unsigned nLateMs, unsigned nStopMs, unsigned nRebootS,
				unsigned nResetPin, unsigned nResetHoldMs, unsigned nUnlockHoldMs)
{
	if (nResetPin >= GPIO_PINS)	// (Circle asserts a pin out of range)
	{
		nResetPin = 0;
	}
	if (nStopMs != 0 && nStopMs < MinStopMs)
	{
		nStopMs = MinStopMs;
	}
	unsigned nRebootUs = (nRebootS < 4000 ? nRebootS : 4000) * 1000000;	// (32 bits of us)
	bool bChanged =    !m_bWatchdogStarted || m_nLateUs != nLateMs * 1000
			|| m_nStopUs != nStopMs * 1000 || m_nRebootUs != nRebootUs
			|| (nResetPin != 0 && m_pResetPin == 0);
	m_nLateUs = nLateMs * 1000;
	m_nStopUs = nStopMs * 1000;
	m_nRebootUs = nRebootUs;
	m_nResetHoldMs = nResetHoldMs;
	m_nUnlockHoldMs = nUnlockHoldMs;
	if (nResetPin != 0 && m_pResetPin == 0)
	{
		// (down already, it is still held from before the start (to open the
		// card, say), or shorted: that is no reset asked for now)
		m_nResetHeldMs = NotSeenUp;
		m_pResetPin = new CGPIOPin (nResetPin, GPIOModeInputPullUp);
		m_nResetPin = nResetPin;
	}

	if (bChanged)		// (the boot's second call, with the settings: if they differ)
	{
		LOGNOTE ("Watchdog: Lua is stopped after %u ms, reboot after %u s (0: never); "
			 "late note ons after %u ms; reset button: GPIO %u",
			 nStopMs, nRebootS, nLateMs, nResetPin);
	}

	if (!m_bWatchdogStarted)
	{
		m_bWatchdogStarted = true;
		CTimer::Get ()->StartKernelTimer (MSEC2HZ (WatchdogPeriodMs), WatchdogHandler);
	}
}

// IRQ context, core 0: the main loop (and Lua) is interrupted here
void CLuaEngine::Watchdog (void)
{
	CBootGuard::Look ();

	if (m_pResetPin != 0)
	{
		if (m_pResetPin->Read () == LOW)
		{
			m_nResetHeldMs += WatchdogPeriodMs;
			if (m_nResetHeldMs >= m_nResetHoldMs && m_nResetHeldMs < m_nResetHoldMs + WatchdogPeriodMs)
			{
				RequestReset (true);
			}
			// Held on, with the card locked: a boot that opens it
			if (   m_nUnlockHoldMs != 0 && CBootMode::IsLocked ()
			    && m_nResetHeldMs >= m_nUnlockHoldMs && m_nResetHeldMs < m_nUnlockHoldMs + WatchdogPeriodMs)
			{
				RequestReboot (CBootMode::Normal);
			}
		}
		else
		{
			m_nResetHeldMs = 0;
		}
	}

	if (!m_bInTick || !m_bWatchdogEnabled)
	{
		return;
	}

	unsigned nNow = CTimer::GetClockTicks ();
	unsigned nElapsed = (nNow - m_nTickStart) / m_nWatchScale;

	if (m_nLateUs != 0 && nElapsed >= Limit (m_nLateUs))
	{
		m_bLate = true;
	}

	// From the last stop: code that caught it (the console's pcall) and
	// goes on gets the whole limit again, so the rest of the tick is not
	// stopped too when it takes over one watchdog period
	unsigned nStopUs = StopUs ();
	if (   (nStopUs != 0 && (nNow - m_nStopStart) / m_nWatchScale >= Limit (nStopUs))
	    || PastHardStop (nNow))
	{
		// set again every period: the code may catch the error and go on
		lua_sethook (m_pState, StopHook, LUA_MASKCOUNT, StopCount (nNow));
		lj_stop_c = 1;
	}

	if (m_nRebootUs != 0 && nElapsed >= Limit (m_nRebootUs))
	{
		CBootGuard::Hung ();
		reboot ();
	}
}

// Lua's instructions to the next stop. Past the hard stop every one is
// stopped: with 100, "while true do pcall (f) end" went on for ever, as each
// error landed inside f again
int CLuaEngine::StopCount (unsigned nNow) const
{
	return PastHardStop (nNow) ? 1 : 100;
}

// The stop hook set (or taken away) from the main thread with IRQs off: the
// watchdog's IRQ sets it too, and LuaJIT rewrites its dispatch table in
// two steps (lj_dispatch_update): one interleaved with the other left the
// table hooked while the mode said not, or the other way, for good
void CLuaEngine::SetHookSafely (lua_State *L, bool bStop)
{
	EnterCritical (IRQ_LEVEL);
	if (bStop)
	{
		lua_sethook (L, StopHook, LUA_MASKCOUNT, s_pThis->StopCount (CTimer::GetClockTicks ()));
	}
	else
	{
		lua_sethook (L, 0, 0, 0);
	}
	LeaveCritical ();
}

// The stop's bookkeeping, from the hook or from LuaJIT's pattern matcher
// (lj_stop_c_fn, which then raises its own error): true past the hard stop
bool CLuaEngine::Stopped (lua_State *L)
{
	unsigned nNow = CTimer::GetClockTicks ();
	s_pThis->m_nStopStart = nNow;	// (first: the IRQ sees no stop due, E8)
	SetHookSafely (L, false);
	lj_stop_c = 0;
	s_pThis->m_nStops++;
	if (s_pThis->PastHardStop (nNow))
	{
		// (armed again at once: code that catches it and goes on is
		// stopped too, until the pass ends)
		SetHookSafely (L, true);
		return true;
	}
	// (Lua still answers. Code that catches each stop as it loads, and goes on,
	// is ended by the hard stop: the boot's hardware watchdog came before it)
	CBootGuard::Kick ();
	return false;
}

void CLuaEngine::StopFromC (lua_State *L)
{
	Stopped (L);
}

// Runs in the stuck Lua code: an error stops it (a pcall around it catches
// it: a hook handler is removed, a failed event is reported)
void CLuaEngine::StopHook (lua_State *L, lua_Debug *pDebug)
{
	unsigned nNow = CTimer::GetClockTicks ();
	if (Stopped (L))
	{
		lua_pushfstring (L, "watchdog: one pass of Lua ran for over %d s, stopped",
				 (int) ((nNow - s_pThis->m_nTickBegin) / 1000000));
		lua_error (L);
	}
	// (no place: the same message wherever it stopped, a C function or a
	// line of a module's)
	lua_pushfstring (L, "watchdog: Lua ran for over %d ms, stopped",
			 (int) (s_pThis->StopUs () / 1000 * s_pThis->m_nWatchScale));
	lua_error (L);
}

void CLuaEngine::EnableWatchdog (bool bEnable)
{
	if (bEnable && !m_bWatchdogEnabled)
	{
		// (the hard stop too counts from now: on again at the end of a
		// long pass it was off for, it stopped what came next at once)
		m_nTickBegin = CTimer::GetClockTicks ();
	}
	if (bEnable)
	{
		m_nTickStart = CTimer::GetClockTicks ();
		m_nStopStart = m_nTickStart;
	}
	m_bWatchdogEnabled = bEnable;
}

// From Lua (md_watchdog_kick): the time starts again, and a stop the
// watchdog armed meanwhile (during a long C call: a card write) is taken back
void CLuaEngine::KickWatchdog (void)
{
	if (PastHardStop (CTimer::GetClockTicks ()))
	{
		return;			// (nor the hardware watchdog's)
	}
	m_nTickStart = CTimer::GetClockTicks ();
	m_nStopStart = m_nTickStart;
	lj_stop_c = 0;
	if (m_pState != 0)
	{
		SetHookSafely (m_pState, false);
	}
	CBootGuard::Kick ();
}

void CLuaEngine::NewPass (void)
{
	unsigned nNow = CTimer::GetClockTicks ();
	if (m_bInTick && !PastHardStop (nNow))
	{
		m_nTickBegin = nNow;
	}
	KickWatchdog ();
}

bool CLuaEngine::PastHardStop (unsigned nNow) const
{
	return    m_bInTick && m_bWatchdogEnabled
	       && nNow - m_nTickBegin >= HardStopUs * (m_nWatchScale > 1 ? 3 : 1);
}

// Lua is stuck: the main loop cannot do what is asked. Stuck means past the
// watchdog's stop (lua.watchdog_stop, ten times at the boot: Lua should
// have been stopped by then), and half a second more
bool CLuaEngine::IsStuck (void) const
{
	unsigned nStuckUs = Limit (m_nStopUs != 0 ? StopUs () : 500000) * m_nWatchScale + 500000;
	return m_bInTick && CTimer::GetClockTicks () - m_nTickStart >= nStuckUs;
}

void CLuaEngine::RequestReset (bool bSafe)
{
	m_ResetRequest = bSafe ? ResetSafe : ResetNormal;
	if (IsStuck ())
	{
		CBootGuard::Hung ();
		reboot ();
	}
}

void CLuaEngine::RequestReboot (CBootMode::TMode Mode)
{
	if (Mode != CBootMode::Unknown)
	{
		CBootMode::Request (Mode);
	}
	m_bRebootRequest = true;
	if (IsStuck ())
	{
		CBootGuard::Hung ();
		reboot ();
	}
}

CLuaEngine::TResetRequest CLuaEngine::TakeResetRequest (void)
{
	TResetRequest Request = m_ResetRequest;
	if (Request != ResetNone)		// (else one that an IRQ asks for just now would be lost)
	{
		m_ResetRequest = ResetNone;
	}

	return Request;
}

bool CLuaEngine::TakeRebootRequest (void)
{
	if (!m_bRebootRequest)
	{
		return false;
	}
	m_bRebootRequest = false;

	return true;
}

// An error's text: error () and error ({ ... }) give a value that has none
const char *CLuaEngine::ErrorText (lua_State *L, int nIndex)
{
	const char *pText = lua_tostring (L, nIndex);
	return pText != 0 ? pText : "(an error with no text)";
}

// Calls the function below the nArgs arguments on the stack
bool CLuaEngine::Call (int nArgs, int nResults)
{
	lua_State *L = m_pState;

	// insert debug.traceback as message handler below the function
	int nBase = lua_gettop (L) - nArgs;
	lua_rawgeti (L, LUA_REGISTRYINDEX, m_nTracebackRef);
	lua_insert (L, nBase);

	int nResult = lua_pcall (L, nArgs, nResults, nBase);
	lua_remove (L, nBase);

	if (nResult != 0)
	{
		LOGERR ("%s", ErrorText (L, -1));
		lua_pop (L, 1);

		return false;
	}

	return true;
}

// print(...): like the standard print(), but writes to the Circle logger
int CLuaEngine::Print (lua_State *L)
{
	int nArgs = lua_gettop (L);

	// tostring below the buffer: a long text puts the buffer's pieces on
	// the stack, above it
	lua_getglobal (L, "tostring");
	int nToString = lua_gettop (L);

	luaL_Buffer Buffer;
	luaL_buffinit (L, &Buffer);

	for (int i = 1; i <= nArgs; i++)
	{
		lua_pushvalue (L, nToString);
		lua_pushvalue (L, i);
		lua_call (L, 1, 1);

		if (!lua_isstring (L, -1))
		{
			return luaL_error (L, "'tostring' must return a string to 'print'");
		}

		if (i > 1)
		{
			luaL_addchar (&Buffer, '\t');
		}

		luaL_addvalue (&Buffer);
	}

	luaL_pushresult (&Buffer);
	md_log (LogNotice, lua_tostring (L, -1));

	return 0;
}

// FNV-1a, as lua/embed.py computes it
static uint32_t Hash (const char *pData, size_t nSize)
{
	uint32_t nHash = 2166136261U;
	for (size_t i = 0; i < nSize; i++)
	{
		nHash = (nHash ^ (uint8_t) pData[i]) * 16777619U;
	}

	return nHash;
}

// A built-in module; 0: none has that name
static const TLuaModule *BuiltIn (const char *pName)
{
	for (const TLuaModule *pModule = LuaEmbeddedModules; pModule->pName != 0; pModule++)
	{
		if (strcmp (pModule->pName, pName) == 0)
		{
			return pModule;
		}
	}
	return 0;
}

// nSize bytes inflated from [pStart, pEnd) into pDest, with FNV-1a nHash
static bool InflateChecked (char *pDest, size_t nSize, const char *pStart, const char *pEnd,
			    uintptr_t nHash)
{
	return    Inflate (pDest, nSize, pStart, pEnd - pStart) == (long) nSize
	       && Hash (pDest, nSize) == (uint32_t) nHash;
}

// A module on the card may be compiled: an edited built-in one, and the
// tests' (run with the watchdog off). Any other is user code, interpreted as
// the scripts are, so that the watchdog can stop a loop in it (unless
// scripts.Compile is set)
static bool IsCompiled (lua_State *L, const char *pName)
{
	if (BuiltIn (pName) != 0 || strncmp (pName, "tests.", 6) == 0)
	{
		return true;
	}

	int nTop = lua_gettop (L);
	lua_getfield (L, LUA_REGISTRYINDEX, "_LOADED");
	lua_getfield (L, -1, "scripts");
	bool bCompile = false;
	if (lua_istable (L, -1))
	{
		lua_getfield (L, -1, "Compile");
		bCompile = lua_toboolean (L, -1) != 0;
	}
	lua_settop (L, nTop);
	return bCompile;
}

// ---- Copies without a mark, of releases up to lua-1.6. To go with the third release after it (lua-1.9;
// notes/open.md has what goes with it). SD:/lua/BUILD is the build stamp of the copies on the card. If it is another
// build's, SD:/lua/MANIFEST has each one's SHA-1 as that build wrote it: a module that still has it is not edited
static struct
{
	char Path[48];		// "midi.lua", "foo/bar.lua"
	char Hex[41];
}
s_Manifest[256];
static unsigned s_nManifest = 0;

void CLuaEngine::CheckBuild (void)
{
	s_nManifest = 0;

	FILE *pFile = fopen ("SD:/lua/BUILD", "r");
	if (pFile == 0)
	{
		return;		// none, or modules of the user's own
	}
	char Buffer[16] = "";
	if (fgets (Buffer, sizeof Buffer, pFile) == 0)
	{
		Buffer[0] = '\0';
	}
	fclose (pFile);
	Buffer[strcspn (Buffer, "\r\n")] = '\0';
	if (strcmp (Buffer, LuaEmbeddedBuild) == 0)
	{
		return;
	}

	LOGWARN ("SD:/lua/ has the modules of another build (%s, this kernel's are %s): the edited ones are used. "
		 "If they fail, start again from this release's", Buffer, LuaEmbeddedBuild);
	pFile = fopen ("SD:/lua/MANIFEST", "r");
	if (pFile == 0)
	{
		return;
	}
	char Line[128];				// "sha1  path"
	while (fgets (Line, sizeof Line, pFile) != 0 && s_nManifest < sizeof s_Manifest / sizeof s_Manifest[0])
	{
		Line[strcspn (Line, "\r\n")] = '\0';
		if (strlen (Line) > 42 && strlen (Line + 42) < sizeof s_Manifest[0].Path)
		{
			auto &rEntry = s_Manifest[s_nManifest++];
			memcpy (rEntry.Hex, Line, 40);
			rEntry.Hex[40] = '\0';
			strcpy (rEntry.Path, Line + 42);
		}
	}
	fclose (pFile);
}

static bool IsOldCopy (const char *pPath)
{
	for (unsigned i = 0; i < s_nManifest; i++)
	{
		char Hex[41];
		if (strncmp (pPath, LuaDir, sizeof LuaDir - 1) == 0 && strcmp (s_Manifest[i].Path, pPath + sizeof LuaDir - 1) == 0)
		{
			return CSHA1::File (pPath, Hex) && strcmp (Hex, s_Manifest[i].Hex) == 0;
		}
	}
	return false;
}
// ---- (so far)

enum TCopy { NoCopy, CopyUnedited, CopyEdited };

// Whether a module's text is a copy's; rHash: the one its mark gives
static TCopy WhatCopy (const char *pText, size_t nSize, uint32_t &rHash)
{
	while (nSize > 0 && (pText[nSize - 1] == '\n' || pText[nSize - 1] == '\r'))	// (an editor's)
	{
		nSize--;
	}
	if (nSize < CopyMarkSize - 1)
	{
		return NoCopy;
	}
	nSize -= CopyMarkSize - 1;
	const char *pMark = pText + nSize;
	if ((nSize != 0 && pMark[-1] != '\n') || memcmp (pMark, CopyMark, sizeof CopyMark - 1) != 0)
	{
		return NoCopy;
	}
	char Hex[9] = "";
	memcpy (Hex, pMark + sizeof CopyMark - 1, 8);
	rHash = strtoul (Hex, 0, 16);
	return Hash (pText, nSize) == rHash ? CopyUnedited : CopyEdited;
}

// A file's text pushed; false (nothing pushed): it cannot be read
static bool PushFile (lua_State *L, const char *pPath)
{
	FILE *pFile = fopen (pPath, "r");
	if (pFile == 0)
	{
		return false;
	}
	luaL_Buffer Buffer;
	luaL_buffinit (L, &Buffer);
	size_t nRead;
	do
	{
		nRead = fread (luaL_prepbuffer (&Buffer), 1, LUAL_BUFFERSIZE, pFile);
		luaL_addsize (&Buffer, nRead);
	}
	while (nRead == LUAL_BUFFERSIZE);
	const bool bOK = !ferror (pFile);
	fclose (pFile);
	luaL_pushresult (&Buffer);
	if (!bOK)
	{
		lua_pop (L, 1);
	}
	return bOK;
}

// package.loaders entry: finds a module on the SD card (package.path, empty
// in safe mode). One that does not load is logged and left to the built-in
// searcher.
int CLuaEngine::SDSearcher (lua_State *L)
{
	const char *pName = luaL_checkstring (L, 1);

	if (s_bCardIndexed && !OnCard (L, pName))
	{
		lua_pushfstring (L, "\n\tno file '%s%s.lua' on the card at start-up", LuaDir, pName);
		return 1;
	}

	lua_getglobal (L, "package");
	lua_getfield (L, -1, "searchpath");
	lua_pushstring (L, pName);
	lua_getfield (L, -3, "path");
	lua_call (L, 2, 2);
	if (lua_isnil (L, -2))
	{
		return 1;	// where it looked
	}

	const char *pPath = lua_tostring (L, -2);

	if (!PushFile (L, pPath))
	{
		LOGERR ("%s cannot be read: the built-in module '%s' is used", pPath, pName);
		lua_pushfstring (L, "\n\tcannot read %s", pPath);
		return 1;
	}
	size_t nSize;
	const char *pText = lua_tolstring (L, -1, &nSize);
	const TLuaModule *pBuiltIn = BuiltIn (pName);
	uint32_t nHash = 0;
	const TCopy Copy = WhatCopy (pText, nSize, nHash);
	if (pBuiltIn != 0 && (Copy == CopyUnedited || (Copy == NoCopy && IsOldCopy (pPath))))
	{
		static bool s_bSaid = false;
		if (!s_bSaid)				// (there may be 150)
		{
			LOGNOTE ("SD:/lua/ has unedited copies of built-in modules, %s first: the built-in ones are used", pPath);
			s_bSaid = true;
		}
		lua_pushfstring (L, "\n\t%s is an unedited copy of the built-in one", pPath);
		return 1;
	}
	if (Copy == CopyEdited && pBuiltIn != 0 && nHash != (uint32_t) pBuiltIn->nHash)
	{
		LOGWARN ("%s was edited from another build's: if it fails, start again from this one's", pPath);
	}

	// (text only: LuaJIT does not check bytecode, which a corrupt file
	// could look like. A first line with # is skipped, as loadfile does)
	const size_t nSkip = pText[0] == '#' ? strcspn (pText, "\n") : 0;
	lua_pushfstring (L, "@%s", pPath);
	if (luaL_loadbufferx (L, pText + nSkip, nSize - nSkip, lua_tostring (L, -1), "t") == 0)
	{
		if (!IsCompiled (L, pName))
		{
			luaJIT_setmode (L, -1, LUAJIT_MODE_ALLFUNC | LUAJIT_MODE_OFF);
		}
		lua_pushstring (L, pPath);
		lua_pushcclosure (L, CardModule, 2);	// the chunk, run by it
		return 1;
	}

	LOGERR ("%s", lua_tostring (L, -1));
	LOGERR ("%s does not load: the built-in module '%s' is used", pPath, pName);
	lua_pushfstring (L, "\n\t%s does not load", pPath);

	return 1;
}

// The loader of a module on the card (upvalues: its chunk, its path). One
// that gives no module (nil, true: an empty file, one cut short) or fails
// as it runs, where a built-in module has the name, gives way to that one:
// a card's midi.lua of 0 bytes left MIDI dead, with no error at boot
int CLuaEngine::CardModule (lua_State *L)
{
	s_bCardUsed = true;
	lua_settop (L, 1);			// the name
	lua_pushvalue (L, lua_upvalueindex (1));
	lua_pushvalue (L, 1);
	int nStatus = lua_pcall (L, 1, 1, 0);	// [2]: the module, or the error
	if (nStatus == 0 && !lua_isnil (L, 2) && !lua_isboolean (L, 2))
	{
		return 1;
	}

	lua_pushcfunction (L, EmbeddedSearcher);
	lua_pushvalue (L, 1);
	lua_call (L, 1, 1);			// [3]: the built-in's loader, or not
	if (!lua_isfunction (L, 3))
	{
		lua_settop (L, 2);
		return nStatus == 0 ? 1 : lua_error (L);	// (as it was)
	}

	const char *pPath = lua_tostring (L, lua_upvalueindex (2));
	const char *pName = lua_tostring (L, 1);
	if (nStatus != 0)
	{
		LOGERR ("%s failed: %s", pPath, ErrorText (L, 2));
		LOGERR ("%s: the built-in module '%s' is used", pPath, pName);
	}
	else
	{
		LOGERR ("%s gives no module (empty, or cut short?): the built-in module '%s' is used",
			pPath, pName);
	}
	lua_pushvalue (L, 1);
	lua_call (L, 1, 1);
	return 1;
}

static void Lower (char *pDest, const char *pSource, size_t nSize)
{
	size_t i = 0;
	for (; pSource[i] != '\0' && i < nSize - 1; i++)
	{
		char c = pSource[i];
		pDest[i] = c >= 'A' && c <= 'Z' ? c - 'A' + 'a' : c;
	}
	pDest[i] = '\0';
}

// Adds the .lua files of pDir (prefix: their path relative to SD:/lua/);
// false if there are too many
static bool IndexDir (const char *pDir, const char *pPrefix, unsigned nDepth)
{
	DIR Dir;
	if (f_opendir (&Dir, pDir) != FR_OK)
	{
		return true;
	}

	bool bOK = true;
	FILINFO Info;
	while (bOK && f_readdir (&Dir, &Info) == FR_OK && Info.fname[0] != '\0')
	{
		char Name[48];
		Lower (Name, Info.fname, sizeof Name);
		char Relative[48];
		if (   strlen (Info.fname) >= sizeof Name
		    || snprintf (Relative, sizeof Relative, "%s%s", pPrefix, Name) >= (int) sizeof Relative)
		{
			bOK = false;	// a path too long to keep: search the card
		}
		else if (Info.fattrib & AM_DIR)
		{
			if (Name[0] != '.' && nDepth < 4)
			{
				char Path[96], Prefix[48];
				bOK =    snprintf (Path, sizeof Path, "%s/%s", pDir, Info.fname) < (int) sizeof Path
				      && snprintf (Prefix, sizeof Prefix, "%s/", Relative) < (int) sizeof Prefix
				      && IndexDir (Path, Prefix, nDepth + 1);
			}
		}
		else
		{
			size_t n = strlen (Name);
			if (n > 4 && strcmp (Name + n - 4, ".lua") == 0)
			{
				if (s_nCardModules == MaxCardModules)
				{
					bOK = false;
				}
				else
				{
					strcpy (s_CardModules[s_nCardModules++], Relative);
				}
			}
		}
	}
	f_closedir (&Dir);

	return bOK;
}

void CLuaEngine::IndexCard (void)
{
	s_nCardModules = 0;
	s_bCardIndexed = IndexDir ("SD:/lua", "", 0);
	if (!s_bCardIndexed)
	{
		LOGNOTE ("SD:/lua/ has too many files to index: every module is looked for there");
	}
}

// Might module pName be on the card? True if package.path is not the
// default (a script changed it: it is searched)
bool CLuaEngine::OnCard (lua_State *L, const char *pName)
{
	lua_getglobal (L, "package");
	lua_getfield (L, -1, "path");
	const char *pPath = lua_tostring (L, -1);
	bool bDefault = pPath != 0 && strcmp (pPath, LuaPath) == 0;
	lua_pop (L, 2);
	if (!bDefault)
	{
		return true;
	}

	char Module[48];
	Lower (Module, pName, sizeof Module);
	for (char *p = Module; *p != '\0'; p++)
	{
		if (*p == '.')
		{
			*p = '/';
		}
	}
	char File[48], Init[48];
	if (   snprintf (File, sizeof File, "%s.lua", Module) >= (int) sizeof File
	    || snprintf (Init, sizeof Init, "%s/init.lua", Module) >= (int) sizeof Init)
	{
		return true;
	}
	for (unsigned i = 0; i < s_nCardModules; i++)
	{
		if (strcmp (s_CardModules[i], File) == 0 || strcmp (s_CardModules[i], Init) == 0)
		{
			return true;
		}
	}

	return false;
}

// The built-in modules for lua/main.lua (lua.restore_modules: the source as a copy, marked)
static unsigned EmbeddedCount (void)
{
	unsigned n = 0;
	while (LuaEmbeddedModules[n].pName != 0)
	{
		n++;
	}
	return n;
}

const char *md_lua_builtin_name (unsigned nIndex)
{
	return nIndex < EmbeddedCount () ? LuaEmbeddedModules[nIndex].pName : 0;
}

int md_lua_builtin_source (unsigned nIndex, char *pBuffer, unsigned nSize)
{
	if (nIndex >= EmbeddedCount ())
	{
		return -1;
	}

	const TLuaModule *pModule = &LuaEmbeddedModules[nIndex];
	const unsigned nTotal = pModule->nSize + CopyMarkSize;
	if (pBuffer == 0 || nSize < nTotal)
	{
		return (int) nTotal;
	}

	if (!InflateChecked (pBuffer, pModule->nSize, pModule->pStart, pModule->pEnd, pModule->nHash))
	{
		return -1;
	}
	char Mark[CopyMarkSize + 1];
	snprintf (Mark, sizeof Mark, "%s%08X\n", CopyMark, (unsigned) pModule->nHash);
	memcpy (pBuffer + pModule->nSize, Mark, CopyMarkSize);

	return (int) nTotal;
}

// A built-in module's bytecode (lua/embed.py --bytecode), loaded: the
// chunk pushed, true. False (nothing pushed) if it has none, or it does not
// load (a LuaJIT that is not the one that made it): its source is then
// parsed, as without bytecode, and that logged once.
bool CLuaEngine::LoadBytecode (lua_State *L, const TLuaModule *pModule)
{
	static bool s_bWarned = false;

	if (pModule->pBytecode == 0)
	{
		return false;
	}

	char *pCode = (char *) lua_newuserdata (L, pModule->nBytecodeSize + 1);
	if (   InflateChecked (pCode, pModule->nBytecodeSize, pModule->pBytecode,
			       pModule->pBytecodeEnd, pModule->nBytecodeHash)
	    && luaL_loadbuffer (L, pCode, pModule->nBytecodeSize, pModule->pName) == 0)
	{
		lua_remove (L, -2);	// (the userdata: collected later)
		return true;
	}

	if (!s_bWarned)
	{
		s_bWarned = true;
		LOGWARN ("Built-in module %s: its bytecode does not load (%s): the sources are parsed",
			 pModule->pName, lua_isstring (L, -1) ? lua_tostring (L, -1) : "damaged");
	}
	lua_settop (L, lua_gettop (L) - (lua_isuserdata (L, -1) ? 1 : 2));

	return false;
}

// package.loaders entry: finds a module among the built-in ones
int CLuaEngine::EmbeddedSearcher (lua_State *L)
{
	const char *pName = luaL_checkstring (L, 1);

	const TLuaModule *pModule = BuiltIn (pName);
	if (pModule != 0)
	{
		if (LoadBytecode (L, pModule))
		{
			return 1;
		}

		// The source lives only as long as it is being loaded
		char *pSource = (char *) lua_newuserdata (L, pModule->nSize + 1);
		if (!InflateChecked (pSource, pModule->nSize, pModule->pStart, pModule->pEnd,
				     pModule->nHash))
		{
			return luaL_error (L, "built-in module '%s' is corrupt", pName);
		}

		lua_pushfstring (L, "@lua/%s.lua", pName);
		if (luaL_loadbuffer (L, pSource, pModule->nSize, lua_tostring (L, -1)) != 0)
		{
			return lua_error (L);
		}

		return 1;	// the chunk (the userdata is collected later)
	}

	lua_pushfstring (L, "\n\tno built-in module '%s'", pName);

	return 1;
}

int CLuaEngine::Panic (lua_State *L)
{
	LOGPANIC ("Unprotected Lua error: %s", lua_tostring (L, -1));

	return 0;
}
