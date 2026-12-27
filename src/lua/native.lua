-- native.lua: the C functions of src/lua_support/luaapi.h, as FFI function pointers.
--
--   local native = require "native"
--   native.md_tg_keydown(1, 60, 100)              -- TG 1 (TGs count from 1, as in Lua)
--
-- The types (md_event, md_fileinfo) are declared to the FFI as well, so
-- ffi.new("md_event") works once this module is loaded.
--
-- On bare metal ffi.C cannot find symbols (there is no dlopen), so the
-- kernel hands over a table _NATIVE { cdef = "...", { name, pointer, type },
-- test = { ... }, constants = { ... } }. native.test holds the functions
-- only tests and the console's debug commands use (md_test_*);
-- native.constants the numbers Lua must agree with C++
-- on, by C++'s names (MaxSysEx, ChannelOmni, trace = { synth = 1, ... }, ...).
-- native.safe is true in safe mode (Lua started again after failing:
-- no user scripts, no startup.lua), native.restarted after a full reset (Lua started
-- again while the hardware went on: not at power on); read them here, not the kernel's globals.

local ffi = require "ffi"

local api = assert(rawget(_G, "_NATIVE"), "no native API (not running on MiniDexed?)")

ffi.cdef(api.cdef)

local M = { test = {}, constants = api.constants or {},
            safe = rawget(_G, "MINIDEXED_SAFE") == true,
            restarted = (rawget(_G, "MINIDEXED_START") or 1) > 1 }
for _, f in ipairs(api) do
  M[f[1]] = ffi.cast(f[3], f[2])
end
for _, f in ipairs(api.test or {}) do
  M.test[f[1]] = ffi.cast(f[3], f[2])
end

return M
