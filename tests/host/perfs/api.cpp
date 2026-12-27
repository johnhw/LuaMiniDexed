// api.cpp: what world.lua needs of the natives, as a Lua table: their types, names and
// results, and the TG parameters
#include <cstdio>
#include "lua_support/luaapi.h"
#include "core/tgparam.h"
#define FUNCTION(ret, name, ...) printf ("{ \"%s\", \"%s\" },\n", #name, #ret);
#define PARAM(id, name, min, max, def, setting) \
	printf ("{ \"%s\", %d, %d, %d, %d },\n", name, (int) (min), (int) (max), (int) (def), (int) (setting));
int main ()
{
	printf ("return { cdef = [==[%s]==],\nfuncs = {\n", LUAAPI_STR (LUAAPI_TYPES SCREENINFO_TYPES));
	LUAAPI_FUNCTIONS (FUNCTION)
	puts ("},\nparams = {");
	TG_PARAMETERS (PARAM)
	puts ("} }");
}
