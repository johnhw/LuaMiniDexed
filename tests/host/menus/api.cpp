// api.cpp: what the kernel tells Lua of its natives (luaapi.cpp's _NATIVE), and the TGs' parameters, as a Lua table:
// for world.lua's stand-ins
#include <cstdio>
#include "lua_support/luaapi.h"
#include "core/tgparam.h"

#define NATIVE_ROW(type, name, params) printf ("  { \"%s\", \"%s\" },\n", #name, #type);
#define PARAM_ROW(id, name, min, max, def, setting) \
	printf ("  { \"%s\", %d, %d, %d, %d },\n", name, (int) (min), (int) (max), (int) (def), (int) (setting));

int main ()
{
	printf ("return { cdef = [==[%s]==],\nnatives = {\n", LUAAPI_STR (LUAAPI_TYPES SCREENINFO_TYPES));
	LUAAPI_FUNCTIONS (NATIVE_ROW)
	printf ("}, params = {\n");
	TG_PARAMETERS (PARAM_ROW)
	printf ("} }\n");
}
