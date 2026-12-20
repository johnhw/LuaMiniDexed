-- The helper of tests/run-screenfault.sh (put on the card as
-- SD:/lua/tests/screenfault.lua): what a script leaves on the HDMI screen,
-- and how it stands after a full reset, Lua stopped, a script printing
-- without end.
--
--   screenfault.mess()          a script's layout, colours and frame rate
--   screenfault.check(label)    "screenfault: LABEL: ..." the panes, the
--                               rate and a hash of a fixed scene's pixels
--                               (the palette's colours); the setting's
--                               layout put back after
--   screenfault.flood(ms, n)    a task printing n lines a tick to the log
--                               and to a log pane, for ms, and one counting
--                               ticks
--   screenfault.flooded()       "screenfault: flood: ..." whether the
--                               main loop, the screen and the tasks went on
--   screenfault.mark(), screenfault.moved(label)   whether frames are
--                               drawn between them

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local sched = require "sched"
local config = require "config"

local M = {}

local function say(fmt, ...)
  print("screenfault: " .. fmt:format(...))
end

function M.mess()
  screen.layout {
    { name = "a", kind = "text", x = 0, y = 0, w = 50, h = 10, border = "double", title = "a script's" },
    { name = "b", x = 50, y = 0, w = 50, h = 10, level = "none" },
  }
  screen.pane("a"):put(0, 0, "left behind", "yellow")
  screen.palette("white", 0x808080)
  screen.palette("black", 0x000080)
  N.md_screen_rate(5, 4000)
end

local function scene()
  local cols, rows = screen.size()
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  screen.layout { { name = "all", kind = "text", x = 0, y = 0, w = cols, h = rows } }
  screen.pane("all"):put(0, 0, "Scene \1 ═╬ white on black", "white", "black")
  screen.pane("all"):put(0, 1, "bright on blue", "bright_white", "blue")
  for _ = 1, 15 do
    T.md_test_screen_run(200, 0)
    if T.md_test_screen_verify(0) == 0 then break end
  end
  local pixels = T.md_test_screen_pixels()
  T.md_test_screen_clear()
  T.md_test_screen_hold(0)
  screen.layout(config.get("screen.panes"))
  return pixels
end

function M.check(label)
  local cbuf = ffi.new("char[1]")
  local s = screen.stats()
  say("%s: panes %d (C++: pane 2 %s), first %s, fps %d, scene %08X", label, #screen.panes,
      N.md_pane_read(2, 0, 0, cbuf, nil, 1) == 1 and "there" or "not there",
      screen.panes[1] and screen.panes[1].name or "-", s.fps, scene())
end

local flood
local frames_at_mark = 0

function M.flood(ms, n)
  local log = screen.pane("b") or screen.pane("log")
  flood = { ticks = 0, lines = 0, s0 = screen.stats(), t0 = N.md_clock_us() }
  local stop = sched.now() + ms * 1000
  sched.every(1, function()
    if sched.now() >= stop then return false end
    for _ = 1, n do
      flood.lines = flood.lines + 1
      print(("flood %d %s"):format(flood.lines, ("=~"):rep(flood.lines % 40)))
      if log and log.kind == "log" then log:print(("printed %d"):format(flood.lines)) end
    end
  end)
  sched.every(10, function()
    if sched.now() >= stop then return false end
    flood.ticks = flood.ticks + 1
  end)
end

function M.flooded()
  local s1 = screen.stats()
  local ms = (N.md_clock_us() - flood.t0) / 1000
  print(("screenfault: flood (not compared): %d lines, %d ticks, %d frames, %d dropped in %d ms"):format(
    flood.lines, flood.ticks, s1.frames - flood.s0.frames, s1.lines_dropped - flood.s0.lines_dropped, ms))
  -- QEMU is slow: these only say the loop, the tasks and the screen went on
  say("flood: lines printed %s, the counting task ran %s, frames drawn %s",
      flood.lines >= 100 and "yes" or "no", flood.ticks >= 10 and "yes" or "no",
      s1.frames - flood.s0.frames >= 5 and "yes" or "no")
end

function M.mark()
  frames_at_mark = screen.stats().frames
end

function M.moved(label)
  say("%s: frames drawn %s", label,
      screen.stats().frames - frames_at_mark >= 2 and "yes" or "no")
end

return M
