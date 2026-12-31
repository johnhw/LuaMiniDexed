-- Test of the faults that the correctness review of 31 December 2026 found, each as it would have shown: run with the
-- console command "test hunt6".
--
--   owners         what MiniDexed does for a script (sched.own: a reboot that waits for a save, a save that waits)
--                  goes on once the script is unloaded; a script's own long work goes with it
--   library        the voice library opens after the script that opened it went while it was read
--   segments       the displays' refresh goes on through a System Reset
--   curves         a slot's curve moved to another target puts the first back
--
-- Leaves TG 1 as the performance had it.

local events = require "events"
local hooks = require "hooks"
local performance = require "performance"
local pump = require "tests.pump"
local sched = require "sched"
local scripts = require "scripts"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function pass()
    events.drain()
    sched.run()
    performance.tick()
  end
  local function wait(ms) pump.wait(ms, pass) end
  -- A script that runs fn as it is loaded, and goes at once
  local function by_a_script(fn)
    rawset(_G, "hunt6_fn", fn)
    local ok, why = scripts.load("hunt6-script", "hunt6_fn()")
    check(ok, "the script loads: " .. tostring(why))
    scripts.unload("hunt6-script")
    rawset(_G, "hunt6_fn", nil)
  end

  -- owners
  local ran = {}
  by_a_script(function()
    sched.own.after(10, function() ran.own = tostring(hooks.owner_now() or "nobody's") end)
    sched.own.work(function(pause) for _ = 1, 3 do pause() end end, function(ok) ran.own_work = ok end, 0)
    sched.after(10, function() ran.its = true end)
    sched.work(function(pause) for _ = 1, 3 do pause() end end, function() ran.its_work = true end, 0)
  end)
  wait(100)
  check(ran.own == "nobody's", "sched.own: goes on, as nobody's")
  check(ran.own_work == true, "sched.own.work: goes on")
  check(not ran.its and not ran.its_work, "a script's own: gone with it")

  -- library
  do
    local L = require("synth").library()
    hooks.run("file.changed", "SD:/sysex/library/x.syx", "write")       -- (to be read again)
    by_a_script(function() L.open() end)
    for _ = 1, 40 do
      if L.ready() then break end
      wait(100)
    end
    check(L.ready(), "library: read, the script gone")
  end

  -- segments: the task that refreshes them (there is none here)
  do
    local config = require "config"
    local was = config.get "display.segments"
    local before = {}
    for _, t in ipairs(sched.list()) do before[t] = true end
    config.set("display.segments", { { mode = "tg" } })
    local task
    for _, t in ipairs(sched.list()) do if t.period and not before[t] then task = t end end
    check(task ~= nil, "segments: refreshed")
    require("midi").input("test", 0xFF)
    wait(50)
    check(task and not task.cancelled, "segments: after a System Reset too")
    config.set("display.segments", was)
  end

  -- curves
  do
    local curves, S = require "curves", require "synth"
    local volume = S.get(1, "volume")
    local setting = volume == 90 and 80 or 90
    S.set(1, "volume", setting)
    local slot = curves.play { target = "volume", tg = 1, points = { { 0, 10 } } }
    wait(100)
    check(math.abs(curves.applied("volume", 1) - 10) < 1, "curves: moves the volume")
    curves.play { slot = slot, target = "pan", tg = 1, points = { { 0, 20 } } }
    wait(100)
    check(math.abs(curves.applied("volume", 1) - setting) < 1, "curves: moved to another target, the first is as set")
    curves.stop(slot)
    wait(100)
    S.set(1, "volume", volume)
  end
  return checks.done()
end

return M
