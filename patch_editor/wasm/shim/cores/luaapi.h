// The browser build's stand-in for lua_support/luaapi.h: the synth cores' own natives (coreapi.h), which JavaScript
// calls by their names, as Lua does (js/prepare.js); and what they use of the host's. Those of a core that is not
// compiled here (the DX7's: core_dexed.cpp has its own) are declared, and nothing more.
#ifndef _luaapi_h
#define _luaapi_h
#include <stdint.h>
#include <stddef.h>
#include <emscripten/emscripten.h>
#include "cores/cores.h"

class CMiniDexed;
class CLuaAPI
{
public:
	static CMiniDexed *GetSynthesizer (void);
};

extern "C" {
#define DECLARE_NATIVE(type, name, params)	EMSCRIPTEN_KEEPALIVE type name params;
CORE_FUNCTIONS (DECLARE_NATIVE)
CORE_TEST_FUNCTIONS (DECLARE_NATIVE)
// There is no clock: who gives a native a time to work for gets one step of it for 0, and all of it for more
static inline double md_clock_us (void)		{ return 0; }
}
#endif
