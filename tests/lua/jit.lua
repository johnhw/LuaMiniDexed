-- Test of LuaJIT on the target (what CLuaEngine::SelfTest checked at every
-- boot until Step 6). Run with the console command "test jit".
--
-- A hot loop is compiled to a trace (where the JIT compiler is on) and
-- timed; an FFI callback (a Lua function called through a C function
-- pointer, which needs executable memory) gives the right result.
-- Logs the timing; the hash covers only the results.

local ffi = require "ffi"
local native = require "native"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local ok = true

  local t0 = tonumber(native.md_clock_us())
  local s = 0
  for i = 1, 1000000 do s = s + i % 7 end
  local us = tonumber(native.md_clock_us()) - t0
  h:add(s)
  ok = ok and s == 2999998
  log(("1M loop iterations: %d us, JIT compiler %s"):format(us, jit.status() and "on" or "off"))
  if jit.status() then
    local compiled = require("jit.util").traceinfo(1) ~= nil
    h:add(tostring(compiled))
    ok = ok and compiled
  end

  -- FFI callbacks need the JIT's executable memory (64-bit builds)
  if jit.arch == "arm64" then
    local cb = ffi.cast("int (*)(int)", function(x) return x * 2 end)
    local r = cb(21)
    cb:free()
    h:add(r)
    ok = ok and r == 42
  end

  log("hash " .. h:hex())
  return ok
end

return M
