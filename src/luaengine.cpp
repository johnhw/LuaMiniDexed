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
#include "inflate.h"
#include <circle/logger.h>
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

// Lua modules built into the kernel (luamodules.S, generated from lua/*.lua
// by lua/embed.py): raw deflate data, with the size and FNV-1a hash of the
// source
struct TLuaModule
{
	const char *pName;
	const char *pStart;
	const char *pEnd;
	uintptr_t nSize;
	uintptr_t nHash;
};

extern "C" const TLuaModule LuaEmbeddedModules[];

// Where require() looks for modules on the SD card
static const char LuaPath[] = "SD:/lua/?.lua;SD:/lua/?/init.lua";

// Executable memory for JIT machine code and FFI callbacks
static const size_t ExecMemPoolSize = 2 * 1024 * 1024;
static const size_t ExecMemCallbackReserve = 64 * 1024;	// not used for JIT code

CLuaEngine::CLuaEngine (void)
:	m_pState (0),
	m_nTickRef (LUA_NOREF),
	m_bTickFailed (false)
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

	// The C functions Lua calls through the FFI (lua/native.lua)
	CLuaAPI::Register (m_pState);

	// Module search: SD card first, then the built-in modules
	lua_getglobal (m_pState, "package");
	lua_pushstring (m_pState, LuaPath);
	lua_setfield (m_pState, -2, "path");
	lua_pushstring (m_pState, "");
	lua_setfield (m_pState, -2, "cpath");
	lua_getfield (m_pState, -1, "loaders");
	lua_pushcfunction (m_pState, EmbeddedSearcher);
	lua_rawseti (m_pState, -2, (int) lua_objlen (m_pState, -2) + 1);
	lua_pop (m_pState, 2);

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

bool CLuaEngine::CallFunction (const char *pModule, const char *pFunction,
			       int nArgs, int nResults)
{
	assert (m_pState != 0);
	lua_State *L = m_pState;
	int nBase = lua_gettop (L) - nArgs;
	assert (nBase >= 0);

	// require (pModule)
	lua_getglobal (L, "require");
	lua_pushstring (L, pModule);
	if (!Call (1, 1))
	{
		lua_settop (L, nBase);

		return false;
	}

	lua_getfield (L, -1, pFunction);
	lua_remove (L, -2);
	if (!lua_isfunction (L, -1))
	{
		LOGERR ("%s.%s is not a function", pModule, pFunction);
		lua_settop (L, nBase);

		return false;
	}

	lua_insert (L, nBase+1);		// function below the arguments

	return Call (nArgs, nResults);
}

bool CLuaEngine::Start (void)
{
	assert (m_pState != 0);
	lua_State *L = m_pState;

	if (!CallFunction ("main", "start", 0, 0))
	{
		return false;
	}

	lua_getglobal (L, "require");
	lua_pushstring (L, "main");
	if (!Call (1, 1))
	{
		return false;
	}

	lua_getfield (L, -1, "tick");
	lua_remove (L, -2);
	if (!lua_isfunction (L, -1))
	{
		LOGERR ("main.tick is not a function");
		lua_pop (L, 1);

		return false;
	}

	m_nTickRef = luaL_ref (L, LUA_REGISTRYINDEX);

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
	if (!Call (0))
	{
		// Stop calling a failing tick(), so the log is not flooded. The
		// serial console runs in tick() too, so it is gone as well.
		LOGERR ("main.tick() failed, Lua stopped");
		m_bTickFailed = true;

		// C++ plays all MIDI again, so the instrument does not go silent
		CLuaAPI::ResetRoutes ();
	}
}

// Calls the function below the nArgs arguments on the stack
bool CLuaEngine::Call (int nArgs, int nResults)
{
	lua_State *L = m_pState;

	// insert debug.traceback as message handler below the function
	int nBase = lua_gettop (L) - nArgs;
	lua_getglobal (L, "debug");
	lua_getfield (L, -1, "traceback");
	lua_remove (L, -2);
	lua_insert (L, nBase);

	int nResult = lua_pcall (L, nArgs, nResults, nBase);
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

// package.loaders entry: finds a module among the built-in ones
int CLuaEngine::EmbeddedSearcher (lua_State *L)
{
	const char *pName = luaL_checkstring (L, 1);

	for (const TLuaModule *pModule = LuaEmbeddedModules; pModule->pName != 0; pModule++)
	{
		if (strcmp (pModule->pName, pName) == 0)
		{
			// The source lives only as long as it is being loaded
			char *pSource = (char *) lua_newuserdata (L, pModule->nSize + 1);
			long nSize = Inflate (pSource, pModule->nSize, pModule->pStart,
					      pModule->pEnd - pModule->pStart);
			if (   nSize != (long) pModule->nSize
			    || Hash (pSource, pModule->nSize) != (uint32_t) pModule->nHash)
			{
				return luaL_error (L, "built-in module '%s' is corrupt (inflate: %d)",
						   pName, (int) nSize);
			}

			lua_pushfstring (L, "@lua/%s.lua", pName);
			if (luaL_loadbuffer (L, pSource, pModule->nSize, lua_tostring (L, -1)) != 0)
			{
				return lua_error (L);
			}

			return 1;	// the chunk (the userdata is collected later)
		}
	}

	lua_pushfstring (L, "\n\tno built-in module '%s'", pName);

	return 1;
}

int CLuaEngine::Panic (lua_State *L)
{
	LOGPANIC ("Unprotected Lua error: %s", lua_tostring (L, -1));

	return 0;
}
