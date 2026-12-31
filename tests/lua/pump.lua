-- pump.lua: what the in-kernel tests wait with, a PC keyboard's keys, and garbage measured (not a test).
--
--   local pump = require "tests.pump"
--   pump.wait(ms [, pass])     ms go by; pass(), if given, is called over and over meanwhile
--   pump.settle([pass])        till no performance is loaded or saved: true and the passes it took, or false after 40 s
--   pump.report(to, code, mods)   a keyboard's report of one key down (code 0: none), as USB sends it, to
--                              pckeyboard.new's function, or to midi.keys
--   pump.press(to, code, mods)    a key pressed, and let go
--   pump.garbage(fn)           the KB of garbage that fn() makes, once it is compiled; the caller judges

local ffi = require "ffi"
local native = require "native"
local performance = require "performance"

local M = {}

function M.wait(ms, pass)
  local from = native.md_clock_us()
  while native.md_clock_us() - from < ms * 1000 do
    native.md_watchdog_kick()
    if pass then pass() end
  end
end

-- (a load takes well under a second, but far longer on a busy computer: so one limit, a high one)
function M.settle(pass)
  local from, passes = native.md_clock_us(), 0
  while performance.busy() do
    if native.md_clock_us() - from > 40e6 then return false end
    native.md_watchdog_kick()
    performance.tick()
    if pass then pass() end
    passes = passes + 1
  end
  return true, passes
end

local bytes = ffi.new("uint8_t[8]")
function M.report(to, code, mods)
  bytes[0], bytes[1] = mods or 0, code
  to(bytes, 8, "ukbd-test")
end

function M.press(to, code, mods)
  M.report(to, code, mods)
  M.report(to, 0)
end

-- Interpreted code makes garbage that compiled code does not, and so does the compiler itself. So fn runs once to be
-- compiled, and is measured with the compiler off. What LuaJIT compiles differs from run to run, and now and then a
-- piece is left out: then all is compiled anew, five times at most, and the least counts.
function M.garbage(fn)
  local least = math.huge
  for _ = 1, 5 do
    jit.flush()
    fn()
    collectgarbage() collectgarbage "stop"
    jit.off()
    local before = collectgarbage "count"
    fn()
    least = math.min(least, collectgarbage "count" - before)
    jit.on()
    collectgarbage "restart"
    if least < 1 then break end
  end
  return least
end

return M
