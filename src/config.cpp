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
#include <Properties/propertiesfatfsfile.h>
#include <circle/logger.h>
#include <assert.h>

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
#define DEF_VALUE(name, def)	m_##name = def;
#define DEF_N(name, def)	m_n##name = def;
#define DEF_B(name, def)	m_b##name = def;
#define DEF_IP(name)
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
	return m_nToneGenerators > MinToneGenerators ? TGsCore1 + TGsCore1Opt : TGsCore1;
#endif
}

unsigned CConfig::GetTGsCore23 (void) const
{
#ifndef ARM_ALLOW_MULTI_CORE
	return 0;
#else
	return m_nToneGenerators > MinToneGenerators ? TGsCore23 + TGsCore23Opt : TGsCore23;
#endif
}

// Readers for one field of the table on top of the Lua stack
static bool LuaGetField (lua_State *L, const char *pName, int nType)
{
	lua_getfield (L, -1, pName);
	if (lua_type (L, -1) != nType)
	{
		LOGERR ("config.lua: %s is a %s, expected a %s", pName,
			luaL_typename (L, -1), lua_typename (L, nType));
		lua_pop (L, 1);

		return false;
	}

	return true;
}

static bool LuaGet (lua_State *L, const char *pName, unsigned *pValue)
{
	if (!LuaGetField (L, pName, LUA_TNUMBER))
	{
		return false;
	}

	lua_Number Value = lua_tonumber (L, -1);
	lua_pop (L, 1);
	if (!(0 <= Value && Value <= 0xFFFFFFFFU) || Value != (lua_Number) (unsigned) Value)
	{
		LOGERR ("config.lua: %s is out of range", pName);

		return false;
	}

	*pValue = (unsigned) Value;

	return true;
}

static bool LuaGetBool (lua_State *L, const char *pName, bool *pValue)
{
	if (!LuaGetField (L, pName, LUA_TBOOLEAN))
	{
		return false;
	}

	*pValue = lua_toboolean (L, -1);
	lua_pop (L, 1);

	return true;
}

static bool LuaGet (lua_State *L, const char *pName, std::string *pValue)
{
	if (!LuaGetField (L, pName, LUA_TSTRING))
	{
		return false;
	}

	size_t nLength;
	const char *pString = lua_tolstring (L, -1, &nLength);
	pValue->assign (pString, nLength);
	lua_pop (L, 1);

	return true;
}

// An IP address is a table { a, b, c, d }, or nil if not set
static bool LuaGet (lua_State *L, const char *pName, CIPAddress *pValue)
{
	lua_getfield (L, -1, pName);
	if (lua_isnil (L, -1))
	{
		lua_pop (L, 1);

		return true;
	}

	u8 Address[4];
	bool bOK = lua_istable (L, -1);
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
		LOGERR ("config.lua: %s is not a valid IP address", pName);

		return false;
	}

	pValue->Set (Address);

	return true;
}

bool CConfig::ReadLuaTable (lua_State *L)
{
	bool bOK = true;

#define READ_N(name, def)	bOK &= LuaGet (L, #name, &m_n##name);
#define READ_B(name, def)	bOK &= LuaGetBool (L, #name, &m_b##name);
#define READ_S(name, def)	bOK &= LuaGet (L, #name, &m_##name);
#define READ_IP(name)		bOK &= LuaGet (L, #name, &m_I##name);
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

	lua_createtable (L, 0, 6);
	lua_pushnumber (L, MinToneGenerators);	lua_setfield (L, -2, "MinToneGenerators");
	lua_pushnumber (L, AllToneGenerators);	lua_setfield (L, -2, "AllToneGenerators");
	lua_pushnumber (L, DefToneGenerators);	lua_setfield (L, -2, "DefToneGenerators");
	lua_pushnumber (L, MaxNotes);		lua_setfield (L, -2, "MaxNotes");
	lua_pushnumber (L, DefaultNotes);	lua_setfield (L, -2, "DefaultNotes");
#ifdef ARM_ALLOW_MULTI_CORE
	lua_pushboolean (L, 1);
#else
	lua_pushboolean (L, 0);
#endif
	lua_setfield (L, -2, "MultiCore");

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
		LoadFallback ();
	}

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

// Without lua/config.lua: each setting of the table straight from the file
// (Circle's parser), so that the hardware is still set up as configured.
// The settings lua/config.lua derives keep their defaults, except
// EngineType.
void CConfig::LoadFallback (void)
{
	LOGERR ("%s: lua/config.lua failed, reading the file without it", m_FileName.c_str ());

	*this = CConfig (m_pFileSystem, m_FileName.c_str ());

	CPropertiesFatFsFile Properties (m_FileName.c_str (), m_pFileSystem);
	if (!Properties.Load ())
	{
		LOGERR ("%s: cannot read it, using the defaults", m_FileName.c_str ());

		return;
	}

#define FALLBACK_N(name, def)	m_n##name = Properties.GetNumber (#name, m_n##name);
#define FALLBACK_B(name, def)	m_b##name = Properties.GetNumber (#name, m_b##name) != 0;
#define FALLBACK_S(name, def)	m_##name = Properties.GetString (#name, m_##name.c_str ());
#define FALLBACK_IP(name)	if (const u8 *pIP = Properties.GetIPAddress (#name)) m_I##name.Set (pIP);
	CONFIG_FIELDS (FALLBACK_N, FALLBACK_B, FALLBACK_S, FALLBACK_IP)
#undef FALLBACK_N
#undef FALLBACK_B
#undef FALLBACK_S
#undef FALLBACK_IP

	// The file's 1, 2, 3 are the engine's MSFA, MKI, OPL (0, 1, 2)
	unsigned nEngine = Properties.GetNumber ("EngineType", 1);
	m_nEngineType = nEngine >= 1 && nEngine <= 3 ? nEngine - 1 : 0;
}
