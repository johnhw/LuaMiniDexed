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
#include <circle/logger.h>
#include <assert.h>
#include <string.h>

extern "C"
{
#include <lua.h>
#include <lauxlib.h>
}

LOGMODULE ("config");

CConfig::CConfig (FATFS *pFileSystem, const char *pFileName)
:	m_pFileSystem (pFileSystem),
	m_FileName (pFileName),
	m_bUSBGadgetMode (false)
{
#define DEF_VALUE(name, path, def)	m_##name = def;
#define DEF_N(name, path, def)	m_n##name = def;
#define DEF_B(name, path, def)	m_b##name = def;
#define DEF_IP(name, path)
	CONFIG_FIELDS (DEF_N, DEF_B, DEF_VALUE, DEF_IP)
#undef DEF_VALUE
#undef DEF_N
#undef DEF_B
#undef DEF_IP
}

CConfig::~CConfig (void)
{
}

unsigned CConfig::GetTGsCore1 (void) const
{
#ifndef ARM_ALLOW_MULTI_CORE
	return 0;
#else
	// Core 1 also mixes and runs the effects, after the others are done:
	// it plays about a quarter (8: 2, 16: 4, 32: 8; 1: 1, 3: 1)
	return m_nToneGenerators - 2 * GetTGsCore23 ();
#endif
}

unsigned CConfig::GetEngineTypeId (void) const
{
	static const char *Engines[] = {"msfa", "mki", "opl"};	// lua/config.lua's
	for (unsigned i = 0; i < sizeof Engines / sizeof Engines[0]; i++)
	{
		if (m_EngineType == Engines[i])
		{
			return i;
		}
	}

	return 0;
}

unsigned CConfig::GetTGsCore23 (void) const
{
#ifndef ARM_ALLOW_MULTI_CORE
	return 0;
#else
	// 8: 3, 16: 6, 32: 12; never more than half (1: 0, 3: 1)
	unsigned nTGs = (3 * m_nToneGenerators + 7) / 8;
	return nTGs <= m_nToneGenerators / 2 ? nTGs : m_nToneGenerators / 2;
#endif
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

// An IP address is a table { a, b, c, d }, or nil if not set
static bool LuaGet (lua_State *L, const char *pPath, CIPAddress *pValue)
{
	int nFound = LuaGetField (L, pPath, LUA_TTABLE);
	if (nFound <= 0)
	{
		return nFound == 0;
	}

	u8 Address[4];
	bool bOK = true;
	for (int i = 0; bOK && i < 4; i++)
	{
		lua_rawgeti (L, -1, i+1);
		lua_Number Value = lua_tonumber (L, -1);
		bOK = lua_isnumber (L, -1) && 0 <= Value && Value <= 255;
		Address[i] = (u8) Value;
		lua_pop (L, 1);
	}
	lua_pop (L, 1);

	if (!bOK)
	{
		LOGERR ("config.lua: %s is not a valid IP address", pPath);

		return false;
	}

	pValue->Set (Address);

	return true;
}

bool CConfig::ReadLuaTable (lua_State *L)
{
	bool bOK = true;

#define READ_N(name, path, def)	bOK &= LuaGet (L, path, &m_n##name);
#define READ_B(name, path, def)	bOK &= LuaGetBool (L, path, &m_b##name);
#define READ_S(name, path, def)	bOK &= LuaGet (L, path, &m_##name);
#define READ_IP(name, path)	bOK &= LuaGet (L, path, &m_I##name);
	CONFIG_FIELDS (READ_N, READ_B, READ_S, READ_IP)
#undef READ_N
#undef READ_B
#undef READ_S
#undef READ_IP

	return bOK;
}

// Calls config.load (path, platform). On success leaves its settings table
// on the stack (and logs its message), else leaves the stack as it was.
bool CConfig::CallLoad (CLuaEngine *pLua)
{
	assert (pLua != 0);
	lua_State *L = pLua->GetState ();
	assert (L != 0);
	int nTop = lua_gettop (L);

	// config.load (path, platform)
	std::string Path = "SD:/" + m_FileName;
	lua_pushstring (L, Path.c_str ());

	lua_createtable (L, 0, 7);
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

	if (!pLua->CallFunction ("config", "load", 2, 2))
	{
		lua_settop (L, nTop);

		return false;
	}

	if (lua_isstring (L, -1))
	{
		LOGWARN ("%s: %s", m_FileName.c_str (), lua_tostring (L, -1));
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
		*this = CConfig (m_pFileSystem, m_FileName.c_str ());

		if (!LoadBuiltIn (pLua))
		{
			LOGERR ("%s: cannot be loaded, using the defaults", m_FileName.c_str ());

			*this = CConfig (m_pFileSystem, m_FileName.c_str ());
		}
	}

	return bOK;
}

// config.load with the built-in modules only (not those on the SD card)
bool CConfig::LoadBuiltIn (CLuaEngine *pLua)
{
	LOGERR ("lua/config.lua failed, trying the built-in one");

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

	return bOK;
}

bool CConfig::Reload (CLuaEngine *pLua)
{
	lua_State *L = pLua->GetState ();
	int nTop = lua_gettop (L);

	bool bOK = CallLoad (pLua);
	lua_settop (L, nTop);

	return bOK;
}
