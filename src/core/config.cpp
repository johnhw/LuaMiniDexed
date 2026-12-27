//
// config.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// Original author of this class:
//	R. Stange <rsta2@o2online.de>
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
#include "config.h"
#include "luaengine.h"
#include "effects.h"
#include "encoder.h"
#include "mididevice.h"
#include "screenconsole.h"
#include "bootguard.h"
#include "bootmode.h"
#include "ramcard.h"
#include "tg.h"			// (BlockFrames)
#include <circle/logger.h>
#include <assert.h>
#include <string.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
}

LOGMODULE ("config");

CConfig::CConfig (const char *pFileName)
:	m_FileName (pFileName)
{
#define DEF_VALUE(name, path)	m_##name = DEFAULT_##name;
#define DEF_N(name, path)	m_n##name = DEFAULT_##name;
#define DEF_B(name, path)	m_b##name = DEFAULT_##name;
	CONFIG_FIELDS (DEF_N, DEF_B, DEF_VALUE)
#undef DEF_VALUE
#undef DEF_N
#undef DEF_B
}

CConfig::~CConfig (void)
{
}

// Pushes the value at a path ("sound.device") of the table on top of the
// Lua stack: nil if a part of it is not there
static void LuaGetPath (lua_State *L, const char *pPath)
{
	lua_pushvalue (L, -1);
	while (*pPath != '\0')
	{
		const char *pEnd = strchr (pPath, '.');
		size_t nLength = pEnd ? (size_t) (pEnd - pPath) : strlen (pPath);
		if (!lua_istable (L, -1))
		{
			lua_pop (L, 1);
			lua_pushnil (L);

			return;
		}
		lua_pushlstring (L, pPath, nLength);
		lua_gettable (L, -2);
		lua_remove (L, -2);
		pPath += nLength + (pEnd ? 1 : 0);
	}
}

// Readers for one setting (a path) of the table on top of the Lua stack.
// A setting that is not there keeps its value (the default); false if it
// has the wrong type.

// 1: the value is pushed; 0: not there; -1: of another type (logged)
static int LuaGetField (lua_State *L, const char *pPath, int nType)
{
	LuaGetPath (L, pPath);
	if (lua_type (L, -1) == nType)
	{
		return 1;
	}

	int nResult = 0;
	if (!lua_isnil (L, -1))
	{
		LOGERR ("config.lua: %s is a %s, expected a %s", pPath,
			luaL_typename (L, -1), lua_typename (L, nType));
		nResult = -1;
	}
	lua_pop (L, 1);

	return nResult;
}

static bool LuaGet (lua_State *L, const char *pPath, unsigned *pValue)
{
	int nFound = LuaGetField (L, pPath, LUA_TNUMBER);
	if (nFound <= 0)
	{
		return nFound == 0;
	}

	lua_Number Value = lua_tonumber (L, -1);
	lua_pop (L, 1);
	if (!(0 <= Value && Value <= 0xFFFFFFFFU) || Value != (lua_Number) (unsigned) Value)
	{
		LOGERR ("config.lua: %s is out of range", pPath);

		return false;
	}

	*pValue = (unsigned) Value;

	return true;
}

static bool LuaGetBool (lua_State *L, const char *pPath, bool *pValue)
{
	int nFound = LuaGetField (L, pPath, LUA_TBOOLEAN);
	if (nFound <= 0)
	{
		return nFound == 0;
	}

	*pValue = lua_toboolean (L, -1);
	lua_pop (L, 1);

	return true;
}

static bool LuaGet (lua_State *L, const char *pPath, std::string *pValue)
{
	int nFound = LuaGetField (L, pPath, LUA_TSTRING);
	if (nFound <= 0)
	{
		return nFound == 0;
	}

	size_t nLength;
	const char *pString = lua_tolstring (L, -1, &nLength);
	pValue->assign (pString, nLength);
	lua_pop (L, 1);

	return true;
}

bool CConfig::ReadLuaTable (lua_State *L)
{
	bool bOK = true;

#define READ_N(name, path)	bOK &= LuaGet (L, path, &m_n##name);
#define READ_B(name, path)	bOK &= LuaGetBool (L, path, &m_b##name);
#define READ_S(name, path)	bOK &= LuaGet (L, path, &m_##name);
	CONFIG_FIELDS (READ_N, READ_B, READ_S)
#undef READ_N
#undef READ_B
#undef READ_S

	return bOK;
}

// Calls config.load (path, platform). On success leaves its settings table
// on the stack (and logs its message), else leaves the stack as it was.
bool CConfig::CallLoad (CLuaEngine *pLua, bool bRunning)
{
	assert (pLua != 0);
	lua_State *L = pLua->GetState ();
	assert (L != 0);
	int nTop = lua_gettop (L);

	// config.load (path, platform)
	std::string Path = "SD:/" + m_FileName;
	lua_pushstring (L, Path.c_str ());

	lua_createtable (L, 0, 10);
	lua_pushnumber (L, RASPPI);		lua_setfield (L, -2, "Model");
	lua_pushnumber (L, AllToneGenerators);	lua_setfield (L, -2, "AllToneGenerators");
	lua_pushnumber (L, MaxNotes);		lua_setfield (L, -2, "MaxNotes");
#ifdef ARM_ALLOW_MULTI_CORE
	lua_pushboolean (L, 1);
#else
	lua_pushboolean (L, 0);
#endif
	lua_setfield (L, -2, "MultiCore");
	// the limits of the C++ code the settings meet
	lua_pushnumber (L, CMIDIDevice::ThruRoutes);	lua_setfield (L, -2, "ThruRoutes");
	lua_pushnumber (L, CControlEncoder::MaxEncoders); lua_setfield (L, -2, "MaxEncoders");
	lua_pushnumber (L, CEffects::MaxSteps);		lua_setfield (L, -2, "MaxRouteSteps");
	lua_pushnumber (L, CScreenConsole::MaxPanes);	lua_setfield (L, -2, "MaxPanes");
	// the boot-loop guard's safe level (bootguard.h; config.lua applies it)
	lua_pushnumber (L, CBootGuard::GetLevel ());	lua_setfield (L, -2, "SafeLevel");
	// the boot's mode (bootmode.h): the one asked for this boot (once it is
	// settled, the boot's), and whether this Pi can lock its card
	if (CBootMode::GetRequest () != CBootMode::Unknown)
	{
		lua_pushstring (L, CBootMode::GetName (CBootMode::GetRequest ()));
		lua_setfield (L, -2, "BootMode");
	}
	lua_pushboolean (L, CBootMode::CanLock ());	lua_setfield (L, -2, "CanLock");
	// a cut sync that could not be finished: the card is locked, whatever the mode (ramcard.h)
	lua_pushboolean (L, CRAMCard::IsUnfinished ());	lua_setfield (L, -2, "CardUnfinished");
	lua_pushnumber (L, CTG::BlockFrames);			lua_setfield (L, -2, "BlockFrames");
	if (bRunning)						// (what the sound was started with)
	{
		lua_createtable (L, 0, 3);
		lua_pushnumber (L, GetSampleRate ());		lua_setfield (L, -2, "sample_rate");
		lua_pushnumber (L, GetChunkSize ());		lua_setfield (L, -2, "chunk_size");
		lua_pushboolean (L, GetQuadDAC8Chan ());	lua_setfield (L, -2, "quad_dac_8chan");
		lua_setfield (L, -2, "Sound");
	}

	if (!pLua->CallFunction ("config", "load", 2, 2))
	{
		lua_settop (L, nTop);

		return false;
	}

	if (lua_isstring (L, -1))
	{
		LOGWARN ("%s: %s", m_FileName.c_str (), CLuaEngine::ErrorText (L, -1));
	}
	lua_pop (L, 1);

	if (!lua_istable (L, -1))
	{
		lua_settop (L, nTop);

		return false;
	}

	return true;
}

bool CConfig::Load (CLuaEngine *pLua)
{
	lua_State *L = pLua->GetState ();
	int nTop = lua_gettop (L);

	bool bOK = CallLoad (pLua) && ReadLuaTable (L);
	lua_settop (L, nTop);
	if (!bOK)
	{
		LOGERR ("lua/config.lua failed, trying the built-in one");
		LoadBuiltIn (pLua);
	}

	return bOK;
}

// config.load again with the built-in modules only (not those on the SD card)
bool CConfig::LoadBuiltIn (CLuaEngine *pLua)
{
	*this = CConfig (m_FileName.c_str ());

	lua_State *L = pLua->GetState ();
	int nTop = lua_gettop (L);

	lua_getglobal (L, "package");
	lua_getfield (L, -1, "path");			// package, path
	lua_pushstring (L, "");
	lua_setfield (L, -3, "path");
	// Every module loaded so far goes (config.lua's, and what they
	// require: a broken SD copy of any of them would stay), but the
	// libraries and native (its FFI declarations cannot be made twice)
	static const char Forget[] =
		"for k, v in pairs(package.loaded) do "
		"if k ~= 'native' and k ~= 'ffi' and k ~= '_G' and _G[k] ~= v "
		"and not k:match('^jit%.') and not k:match('^string%.') "
		"and not k:match('^table%.') then package.loaded[k] = nil end end";
	if (luaL_dostring (L, Forget) != 0)
	{
		lua_pop (L, 1);				// (the message)
	}
	int nSaved = lua_gettop (L);			// package, path

	bool bOK = CallLoad (pLua) && ReadLuaTable (L);

	lua_settop (L, nSaved);
	lua_setfield (L, -2, "path");			// restored
	lua_settop (L, nTop);
	if (!bOK)
	{
		LOGERR ("%s: cannot be loaded, using the defaults", m_FileName.c_str ());

		*this = CConfig (m_FileName.c_str ());
	}

	return bOK;
}

bool CConfig::Reload (CLuaEngine *pLua)
{
	lua_State *L = pLua->GetState ();
	int nTop = lua_gettop (L);

	bool bOK = CallLoad (pLua, true);
	lua_settop (L, nTop);

	return bOK;
}
