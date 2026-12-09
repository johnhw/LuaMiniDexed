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

struct lua_State;

// Owns the LuaJIT state that runs MiniDexed's non-audio logic.
// Must only be used from core 0 (Lua states are not thread-safe).
//
// require() finds modules on the SD card first (SD:/lua/name.lua or
// SD:/lua/name/init.lua), then among the modules built into the kernel
// (src/lua/*.lua), so any built-in module can be replaced from the SD card.
class CLuaEngine
{
public:
	CLuaEngine (void);
	~CLuaEngine (void);

	// Creates the Lua state and opens the standard libraries (including
	// jit, ffi and bit). print() goes to the Circle logger.
	bool Initialize (void);

	// Runs a chunk of Lua source; errors are logged with a traceback
	bool RunString (const char *pSource, const char *pChunkName = "=string");

	// Runs a Lua file, e.g. "SD:/lua/startup.lua"
	bool RunFile (const char *pPath);

	// Calls require(pModule)[pFunction] with the nArgs values on top of
	// the stack. On success leaves nResults results on the stack; on
	// failure logs the error with a traceback and pops the arguments.
	bool CallFunction (const char *pModule, const char *pFunction,
			   int nArgs, int nResults);

	// Checks the interpreter, FFI and file loading; logs the results
	bool SelfTest (void);

	// Calls main.start() (lua/main.lua) once the system is up, and keeps
	// main.tick for Tick()
	bool Start (void);

	// Calls main.tick() from the main loop
	void Tick (void);

	// main.tick() failed: Lua has stopped
	bool HasStopped (void) const	{ return m_bTickFailed; }

	lua_State *GetState (void)	{ return m_pState; }

private:
	bool Call (int nArgs, int nResults = 0);	// pcall with traceback, logs errors

	static int EmbeddedSearcher (lua_State *L);

	static int Print (lua_State *L);
	static int Panic (lua_State *L);

private:
	lua_State *m_pState;
	int m_nTickRef;			// registry reference to main.tick, or LUA_NOREF
	bool m_bTickFailed;
};

#endif
