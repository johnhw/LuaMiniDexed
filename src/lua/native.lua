-- native.lua: the C functions of src/lua_support/luaapi.h, as FFI function pointers.
--
--   local native = require "native"
--   native.md_keydown(0, 60, 100)
--
-- The types (md_event, md_fileinfo) are declared to the FFI as well, so
-- ffi.new("md_event") works once this module is loaded.
--
-- On bare metal ffi.C cannot find symbols (there is no dlopen), so the
-- kernel hands over a table _NATIVE { cdef = "...", { name, pointer, type } }.

local ffi = require "ffi"

local api = assert(rawget(_G, "_NATIVE"), "no native API (not running on MiniDexed?)")

ffi.cdef(api.cdef)

local M = {}
for _, f in ipairs(api) do
	M[f[1]] = ffi.cast(f[3], f[2])
end

return M
