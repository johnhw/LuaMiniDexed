-- The HDMI screen's costs on the Pi (notes/hdmi.md, stage 1): what the
-- screen takes from the main loop now, and what copies to the framebuffer
-- cost, for the new console's budget.
--
-- Usage: tools/deploy.py put tests/hw/screenbench.lua lua/screenbench.lua,
-- reboot (Lua modules are indexed at boot), then on the console:
--   lua sb = require "screenbench"
--   lua sb.copies()            the copy costs (draws over the screen)
--   lua sb.run(10, 0)          10 s idle: the main loop and the screen
--   lua sb.run(10, 5)          10 s with 5 log lines every 10 ms
-- run() reports when it ends (in the log).

local ffi, N = require "ffi", require "native"
local sched = require "sched"

local M = {}

local function stats(reset)
  local s = ffi.new("md_screen_info")
  N.md_screen_stats(s, reset and 1 or 0)
  return s
end

function M.info()
  local s = stats(false)
  print(("screen: available %d, %dx%d"):format(s.available, s.width, s.height))
  return s
end

-- each copy nCount times; the mean in us, and MB/s
local function copy(name, mode, x, y, w, h, arg, count)
  local us = N.test.md_test_screen_copy(mode, x, y, w, h, arg, count)
  if us == 0 then
    print(("%-34s failed (no screen, or a bad area)"):format(name))
    return
  end
  local each = us / count
  print(("%-34s %8.1f us  %6.0f MB/s"):format(name, each, w * h * 2 / each))
end

function M.copies()
  local s = M.info()
  if s.available == 0 then return end
  local W, H = s.width, s.height
  local Row = 18                   -- a cell row of the 10x18 font
  local modes = { [0] = "DMA, waited", [1] = "CPU memcpy", [3] = "DMA, started" }
  for _, m in ipairs { 0, 1, 3 } do
    copy(("one cell row %dx%d, %s"):format(W, Row, modes[m]), m, 0, 0, W, Row, 0, 50)
    copy(("half pane %dx%d, %s"):format(W / 2, H, modes[m]), m, 0, 0, W / 2, H, 0, 10)
    copy(("whole screen, %s"):format(modes[m]), m, 0, 0, W, H, 0, 5)
  end
  copy(("scroll half pane by a row (cached)"), 2, 0, 0, W / 2, H, Row, 10)
  copy(("scroll whole screen by a row (cached)"), 2, 0, 0, W, H, Row, 10)
end

-- seconds of the main loop, with lines log lines every 10 ms (0: idle)
function M.run(seconds, lines)
  stats(true)
  local start = sched.now()
  local n, task = 0
  if lines > 0 then
    task = sched.every(10, function()
      for _ = 1, lines do
        n = n + 1
        N.md_log(3, ("screenbench: line %d of the flood, some text to make it a typical length"):format(n))
      end
    end)
  end
  sched.after(seconds * 1000, function()
    if task then task:cancel() end
    local s = stats(false)
    local elapsed = (sched.now() - start) / 1e6
    print(("screenbench: %.1f s, %d lines; passes %d (%.0f/s), worst pass %d us"):format(
      elapsed, n, s.passes, s.passes / elapsed, s.pass_worst))
    print(("screenbench: worst: synth %d us, lua %d us, screen %d us"):format(
      s.synth_worst, s.lua_worst, s.screen_worst))
    print(("screenbench: screen total %d us (%.1f%% of core 0), %d busy updates"):format(
      s.screen_total, s.screen_total / (elapsed * 1e4), s.screen_busy))
  end)
end

return M
