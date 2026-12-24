-- Test of LuaJIT's C-stack floor (luajit-baremetal.diff, lj_cstack_floor:
-- set by luaengine.cpp). Run with the console command "test recursion".
--
-- Recursion that goes through C at each level (string.gsub's function,
-- table.sort's comparator, __tostring through string.format) nests C frames on
-- core 0's stack, which nothing guards: without the floor it ran past the
-- stack's end into the kernel's memory (a hang, or worse). Each must now be
-- a "stack overflow" error that pcall catches, and the system go on.
-- The hash covers the results (not how deep each got: that varies with the
-- frames' sizes).

local hash = require "tests.hash"
local hooks = require "hooks"

local M = {}

-- f called until it errs: the error, and that it was a stack overflow
local function overflow(f)
  local ok, err = pcall(f)
  return not ok and tostring(err):find("stack overflow", 1, true) ~= nil, err
end

function M.run(log)
  local h = hash.new()
  local ok = true
  local function case(name, f)
    local caught, err = overflow(f)
    log(("%s: %s"):format(name, caught and "stack overflow caught" or ("NOT caught: " .. tostring(err))))
    h:add(name .. tostring(caught))
    ok = ok and caught
  end

  -- string.gsub with a function: a C frame of about 1.7 KB a level
  local function g() return (("x"):gsub("x", g)) end
  case("gsub", g)

  -- table.sort's comparator, sorting again
  local function s(a, b) table.sort({ 3, 2, 1 }, s) return a < b end
  case("sort", function() table.sort({ 2, 1 }, s) end)

  -- __tostring that formats itself: string.format calls it from C
  -- (luaL_callmeta). (Not tostring(self): LuaJIT's tostring tail-calls
  -- __tostring, a loop the Lua watchdog stops, not a recursion.)
  local t = setmetatable({}, { __tostring = function(self) return ("%s"):format(self) end })
  case("tostring", function() return tostring(t) end)

  -- Coroutines, each resumed by the one before: a resume nests a C frame
  -- too, and each has a Lua stack of its own, so none overflowed
  local function w() return coroutine.wrap(w)() end
  case("coroutines", w)

  -- Handlers that call each other without end, in a coroutine (as in a
  -- performance's load): hooks.lua makes one more for each. The error is
  -- the innermost's; the ones around it go on.
  local deep, first = 0, nil
  local function handler()
    deep = deep + 1
    local called, why = hooks.as("recursion test", handler)
    if not called then first = first or tostring(why) end
  end
  local co = coroutine.create(function() return hooks.as("recursion test", handler) end)
  local resumed, called = coroutine.resume(co)
  local stopped = resumed and called and deep == hooks.MaxNested
    and first ~= nil and first:find("stack overflow", 1, true) ~= nil
  log(("handlers: %s"):format(stopped and "stopped" or ("NOT stopped: %d, %s"):format(deep, tostring(first))))
  h:add("handlers" .. tostring(stopped))
  ok = ok and stopped

  -- After them, Lua (and C under it) as ever
  local r = ("abc"):gsub("b", function() return "B" end)
  h:add(r)
  ok = ok and r == "aBc"
  log("after: " .. r)

  log("hash " .. h:hex())
  return ok
end

return M
