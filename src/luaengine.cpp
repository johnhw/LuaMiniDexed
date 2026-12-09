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
#include <circle/logger.h>
#include <circle/timer.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <luajit.h>
}

LOGMODULE ("lua");

// Executable memory for JIT machine code and FFI callbacks
static const size_t ExecMemPoolSize = 2 * 1024 * 1024;
static const size_t ExecMemCallbackReserve = 64 * 1024;	// not used for JIT code

CLuaEngine::CLuaEngine (void)
:	m_pState (0)
{
}

CLuaEngine::~CLuaEngine (void)
{
	if (m_pState != 0)
	{
		lua_close (m_pState);
		m_pState = 0;
	}
}

bool CLuaEngine::Initialize (void)
{
	assert (m_pState == 0);

	m_pState = luaL_newstate ();
	if (m_pState == 0)
	{
		LOGERR ("Cannot create Lua state");

		return false;
	}

	lua_atpanic (m_pState, Panic);

	luaL_openlibs (m_pState);

	lua_pushcfunction (m_pState, Print);
	lua_setglobal (m_pState, "print");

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

	LOGNOTE ("%s initialized", LUAJIT_VERSION);

	return true;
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

	return Call (0);
}

bool CLuaEngine::RunFile (const char *pPath)
{
	assert (m_pState != 0);
	assert (pPath != 0);

	if (luaL_loadfile (m_pState, pPath) != 0)
	{
		LOGERR ("%s", lua_tostring (m_pState, -1));
		lua_pop (m_pState, 1);

		return false;
	}

	return Call (0);
}

// Calls the function below the nArgs arguments on the stack, discards results
bool CLuaEngine::Call (int nArgs)
{
	lua_State *L = m_pState;

	// insert debug.traceback as message handler below the function
	int nBase = lua_gettop (L) - nArgs;
	lua_getglobal (L, "debug");
	lua_getfield (L, -1, "traceback");
	lua_remove (L, -2);
	lua_insert (L, nBase);

	int nResult = lua_pcall (L, nArgs, 0, nBase);
	lua_remove (L, nBase);

	if (nResult != 0)
	{
		LOGERR ("%s", lua_tostring (L, -1));
		lua_pop (L, 1);

		return false;
	}

	return true;
}

// print(...): like the standard print(), but writes to the Circle logger
int CLuaEngine::Print (lua_State *L)
{
	int nArgs = lua_gettop (L);

	luaL_Buffer Buffer;
	luaL_buffinit (L, &Buffer);

	lua_getglobal (L, "tostring");
	for (int i = 1; i <= nArgs; i++)
	{
		lua_pushvalue (L, -1);		// tostring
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
	lua_pop (L, 1);				// tostring

	luaL_pushresult (&Buffer);
	LOGNOTE ("%s", lua_tostring (L, -1));

	return 0;
}

int CLuaEngine::Panic (lua_State *L)
{
	LOGPANIC ("Unprotected Lua error: %s", lua_tostring (L, -1));

	return 0;
}

// Used by SelfTest() to check FFI calls into C/C++ through a function pointer
static int SelfTestAdd (int a, int b)
{
	return a + b;
}

// Used by SelfTest() to check FFI callbacks (C/C++ calling Lua)
static int SelfTestCallback (int (*pFunction) (int), int nValue)
{
	return pFunction (nValue);
}

bool CLuaEngine::SelfTest (void)
{
	assert (m_pState != 0);
	lua_State *L = m_pState;
	bool bOK = true;

	// 1. Interpreter
	bOK &= RunString (
		"print(('Hello from %s on %s/%s, JIT compiler %s'):format("
		"  jit.version, jit.os, jit.arch, jit.status() and 'on' or 'off'))",
		"=selftest");

	// 2. FFI: call a C function through a pointer handed over from C++
	// (ffi.C cannot resolve symbols on bare metal, as there is no dlopen())
	lua_pushlightuserdata (L, (void *) SelfTestAdd);
	lua_setglobal (L, "_selftest_add");
	bOK &= RunString (
		"local ffi = require('ffi')\n"
		"local add = ffi.cast('int (*)(int, int)', _selftest_add)\n"
		"assert(add(2, 3) == 5, 'FFI call returned a wrong result')\n"
		"local buf = ffi.new('uint8_t[?]', 16)\n"
		"for i = 0, 15 do buf[i] = i * 3 end\n"
		"assert(buf[15] == 45)\n"
		"_selftest_add = nil\n"
		"print('FFI ok')",
		"=selftest");

	// 3. FFI callback: C++ calls a Lua function (needs executable memory)
	if (CExecutableMemory::IsAvailable ())
	{
		lua_pushlightuserdata (L, (void *) SelfTestCallback);
		lua_setglobal (L, "_selftest_callback");
		bOK &= RunString (
			"local ffi = require('ffi')\n"
			"local call = ffi.cast('int (*)(int (*)(int), int)', _selftest_callback)\n"
			"local cb = ffi.cast('int (*)(int)', function(x) return x * 2 end)\n"
			"assert(call(cb, 21) == 42, 'FFI callback returned a wrong result')\n"
			"cb:free()\n"
			"_selftest_callback = nil\n"
			"print('FFI callback ok')",
			"=selftest");
	}

	// 4. Speed: a simple loop, timed with the system timer. With the JIT
	// compiler on, the loop must have been compiled to a trace.
	unsigned nStart = CTimer::GetClockTicks ();
	bOK &= RunString (
		"local s = 0\n"
		"for i = 1, 1000000 do s = s + i % 7 end\n"
		"assert(s == 2999998)\n"
		"if jit.status() then\n"
		"  assert(require('jit.util').traceinfo(1), 'loop was not compiled')\n"
		"end",
		"=selftest");
	unsigned nMicros = CTimer::GetClockTicks () - nStart;
	LOGNOTE ("1M loop iterations took %u.%03u ms", nMicros / 1000, nMicros % 1000);

	// 5. Loading a script from the SD card (optional file)
	FILE *pFile = fopen ("SD:/lua/startup.lua", "r");
	if (pFile != 0)
	{
		fclose (pFile);

		LOGNOTE ("Running SD:/lua/startup.lua");
		bOK &= RunFile ("SD:/lua/startup.lua");
	}

	lua_gc (L, LUA_GCCOLLECT, 0);
	LOGNOTE ("Self test %s, %d KB in use, %u KB machine code",
		 bOK ? "passed" : "FAILED", lua_gc (L, LUA_GCCOUNT, 0),
		 (unsigned) (CExecutableMemory::GetUsed () / 1024));

	return bOK;
}
