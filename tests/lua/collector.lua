-- Test of the garbage collected in the main loop's passes (collector.lua). Run with the console command
-- "test collector".
--
-- A pass that makes garbage must not pay for what others left: LuaJIT, on its own, frees megabytes within
-- one such pass now and then (20 to 35 ms on a Pi 4). Counted in KB, not in time.

local collector = require "collector"
local native = require "native"

local M = {}

-- (15 KB or so a pass: a pass's part of the collecting, 1 ms at the most, keeps up with it on a Pi 4 too)
local Things, Passes = 50, 3600

function M.run(log)
  local failed = 0
  local function check(ok, what, more)
    if ok then return end
    failed = failed + 1
    log(("FAILED %s: %s"):format(what, tostring(more)))
  end

  -- n passes, each with the same garbage made, then the collector's part: the most that was freed
  -- while garbage was made, and the most memory there was
  local function passes(n, tick, things)
    local freed, most = 0, 0
    for _ = 1, n do
      native.md_watchdog_kick()
      local before = collectgarbage "count"
      local t = {}
      for i = 1, things or Things do t[i] = { fn = function() return i end, args = { n = 0 } } end
      local after = collectgarbage "count"
      freed, most = math.max(freed, before - after), math.max(most, after)
      if tick then tick() end
    end
    return freed, most
  end

  collectgarbage()
  local start = collectgarbage "count"
  -- (collector.KBUs and MostUs are for a Pi 4, whose cycle takes 6.3 us for each KB in use, in the steps that the collector makes
  -- and with half as much garbage as there is in use. In QEMU it takes 20: LuaJIT began its own. So more for a slower one)
  collectgarbage "stop"
  while collectgarbage "count" < 1.5 * start do passes(1) end
  collectgarbage "restart"
  local from = native.md_clock_us()
  repeat until collectgarbage("step", 0) or native.md_clock_us() - from > 1e6
  local cycle = (native.md_clock_us() - from) / start
  collectgarbage()
  local kb_us, most_us, slower = collector.KBUs, collector.MostUs, math.max(1, cycle / 6.3)
  collector.KBUs, collector.MostUs = kb_us * slower, most_us * slower
  local freed, most = passes(Passes, collector.tick, Things)
  log(("a cycle takes %.1f us for each KB in use"):format(cycle))
  log(("%d KB in use; at most %d with garbage; at most %d freed as more was made"):format(start, most, freed))
  check(freed <= 0, "nothing freed where garbage is made", freed)
  -- (LuaJIT begins its own at its pause, 200%: twice what was in use)
  local own = collectgarbage("setpause", 200)
  collectgarbage("setpause", own)
  check(most < start * own / 100, "a cycle is over before LuaJIT begins its own", most)

  -- nothing is done when there is nothing to do
  collectgarbage()
  collector.tick()
  local count = collectgarbage "count"
  for _ = 1, 1000 do collector.tick() end
  check(math.abs(collectgarbage "count" - count) < 8, "at rest, no garbage of its own", collectgarbage "count" - count)

  -- LuaJIT's settings are as they were, and a stop holds
  passes(Passes / 6, collector.tick)
  local pause = collectgarbage("setpause", 200)
  check(pause == 200, "the pause", pause)
  collectgarbage()
  collector.tick()
  while collectgarbage "count" < 1.3 * collector.base do passes(1) end
  collector.tick()                      -- (it has begun a cycle, and is not through)
  collectgarbage "stop"
  local kept
  freed, most, kept = 0, 0, collectgarbage "count"
  freed, most = passes(300, collector.tick, 300)
  check(not collectgarbage "isrunning" and most > 2 * kept and freed <= 0, "stopped", most)
  collectgarbage "restart"
  collectgarbage()
  collector.KBUs, collector.MostUs = kb_us, most_us

  return failed == 0
end

return M
