-- The HDMI console's costs on the Pi (notes/hdmi.md): what it takes from
-- the main loop, idle or with the log flooded.
--
-- Usage: tools/deploy.py put tests/hw/screenbench.lua lua/screenbench.lua,
-- reboot (Lua modules are indexed at boot), then on the console:
--   lua sb = require "screenbench"
--   lua sb.run(10, 0)          10 s idle: the main loop and the screen
--   lua sb.run(10, 5)          10 s with 5 log lines every 10 ms
-- run() reports when it ends (in the log).

local ffi = require "ffi"
local native = require "native"
local sched = require "sched"
local screen = require "screen"

local M = {}

-- The main loop's times (md_loop_stats; no module wraps it: only the
-- console's "stats" and this read it)
local function loop_stats(reset)
  local l = ffi.new("md_loop_info")
  native.md_loop_stats(l, reset and 1 or 0)
  return l
end

function M.info()
  local s = screen.stats()
  print(("screen: available %d, %dx%d, %dx%d cells, %d fps, budget %d us"):format(
    s.available, s.width, s.height, s.columns, s.rows, s.fps, s.budget_us))
  return s
end

-- seconds of the main loop, with lines log lines every 10 ms (0: idle)
function M.run(seconds, lines)
  screen.stats(true)
  loop_stats(true)
  local start = sched.now()
  local n, task = 0
  if lines > 0 then
    task = sched.every(10, function()
      for _ = 1, lines do
        n = n + 1
        native.md_log(3, ("screenbench: line %d of the flood, some text to make it a typical length"):format(n))
      end
    end)
  end
  sched.after(seconds * 1000, function()
    if task then task:cancel() end
    local s, l = screen.stats(), loop_stats(false)
    local elapsed = (sched.now() - start) / 1e6
    print(("screenbench: %.1f s, %d lines; passes %d (%.0f/s), worst pass %d us"):format(
      elapsed, n, l.passes, l.passes / elapsed, l.pass_worst))
    print(("screenbench: worst: synth %d us, lua %d us, screen %d us"):format(
      l.synth_worst, l.lua_worst, l.screen_worst))
    print(("screenbench: screen total %d us (%.1f%% of core 0), %d busy updates"):format(
      l.screen_total, l.screen_total / (elapsed * 1e4), l.screen_busy))
    print(("screenbench: %d frames, %d late, %d skipped, %d waited for a copy, %d over budget, worst %d us"):format(
      s.frames, s.late, s.skipped, s.copy_waits, s.over_budget, s.worst_us))
    print(("screenbench: %d copies (worst %d us), %d cells, %d scrolls, %d redraws, %d lines, %d dropped"):format(
      s.copies, s.copy_worst_us, s.cells, s.scrolls, s.redraws, s.lines, s.lines_dropped))
  end)
end

return M
