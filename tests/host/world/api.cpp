// api.cpp: what the kernel tells Lua of its natives (luaapi.cpp's _NATIVE), its constants among it, and the TGs'
// parameters, as a Lua table, for natives.lua (lib.sh's make_api builds and runs this)
#include <cstdio>
#include "lua_support/luaapi.h"
#include "lua_support/luaengine.h"
#include "core/minidexed.h"
#include "core/screenconsole.h"
#include "core/tgparam.h"
#include "midi/gamepad.h"
#include "midi/midiparser.h"
#include "support/blackbox.h"
#include "support/filework.h"
#include "support/trace.h"

#define NATIVE_ROW(type, name, params) printf ("  { \"%s\", \"%s\" },\n", #name, #type);
#define CONSTANT(name, value) printf ("%s = %d, ", #name, (int) (value));
#define PARAM_ROW(id, name, min, max, def, setting) \
	printf ("  { \"%s\", %d, %d, %d, %d },\n", name, (int) (min), (int) (max), (int) (def), (int) (setting));

int main ()
{
	printf ("return { cdef = [==[%s]==],\nnatives = {\n", LUAAPI_STR (LUAAPI_TYPES SCREENINFO_TYPES));
	LUAAPI_FUNCTIONS (NATIVE_ROW)
	printf ("}, constants = { ");
	LUAAPI_CONSTANTS (CONSTANT)
	printf ("trace = { ");
	LUAAPI_TRACE_CONSTANTS (CONSTANT)
	printf ("}, files = { ");
	LUAAPI_FILE_CONSTANTS (CONSTANT)
	printf ("} }, params = {\n");
	TG_PARAMETERS (PARAM_ROW)
	printf ("} }\n");
}
