-- Test of the HDMI console (core/screenconsole.cpp, notes/hdmi.md). Run
-- with the console command "test screen".
--
-- With the log held off the pane, fixed lines go in (each severity, a line
-- that wraps, a flood of more lines than the pane has rows); the hash
-- covers the cells after each step and the pixels at the end (the font,
-- the palette, the renderer). Once settled, every cell's pixels are its
-- glyph's, off-screen and in the framebuffer: full width, in a narrow pane
-- at an unaligned column (scrolled by the DMA through the frame clock),
-- and after fast streams. Then the frame clock, through the main loop's
-- own Update: the frames in 600 ms (within one of fps x 0.6), and the frame
-- times a 200 ms stall skipped.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local s = ffi.new("md_screen_info")
  N.md_screen_stats(s, 1)
  if s.available == 0 then
    log("no screen (screen.enabled false, or no framebuffer)")
    return false
  end
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end

  h:add(("%dx%d, %dx%d cells"):format(s.width, s.height, s.columns, s.rows))
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  T.md_test_screen_run(100, 0)
  h:add(N.md_screen_hash())

  -- one line of each severity, then one that wraps
  for sev = 0, 4 do
    T.md_test_screen_line(sev, "00:00:01.00", "test", ("severity %d: a line of the log"):format(sev))
  end
  T.md_test_screen_line(3, "00:00:02.00", "wrap", ("0123456789"):rep(45))
  T.md_test_screen_line(3, "", "", "no time, no source")
  T.md_test_screen_run(100, 0)
  h:add(N.md_screen_hash())

  -- a flood: more lines than the pane has rows, all at once
  N.md_screen_stats(s, 1)
  for i = 1, 3 * s.rows do
    T.md_test_screen_line(i % 5, "00:00:03.00", "flood", ("line %d of the flood"):format(i))
  end
  T.md_test_screen_run(100, 0)
  h:add(N.md_screen_hash())
  N.md_screen_stats(s, 0)
  check(s.redraws >= 1, "the flood redrawn, not scrolled")
  check(s.lines_dropped > 0, "the flood's oldest lines dropped (more than the ring holds)")

  -- a few lines after it: one scroll, the cells moved
  N.md_screen_stats(s, 1)
  T.md_test_screen_line(2, "00:00:04.00", "after", "a warning after the flood")
  T.md_test_screen_line(1, "00:00:04.00", "after", "and an error")
  T.md_test_screen_run(100, 0)
  h:add(N.md_screen_hash())
  N.md_screen_stats(s, 0)
  check(s.scrolls == 1, ("one scroll for two lines (%d)"):format(s.scrolls))
  h:add(T.md_test_screen_pixels())

  -- settled, the pixels are the cells': off-screen and on the screen
  T.md_test_screen_run(300, 0)
  check(T.md_test_screen_verify(0) == 0, "full width: the pixels match the cells")
  check(T.md_test_screen_verify(1) == 0, "full width: the screen matches the cells")

  -- a pane narrower than the screen, at a column no DMA width divides:
  -- its scrolls move only its columns (the DMA's source and destination
  -- strides), through the frame clock
  local function settled(what)
    T.md_test_screen_run(400, 0)
    local off, on = T.md_test_screen_verify(0), T.md_test_screen_verify(1)
    check(off == 0, ("%s: the pixels match the cells (%d wrong)"):format(what, off))
    check(on == 0, ("%s: the screen matches the cells (%d wrong)"):format(what, on))
  end
  check(T.md_test_screen_pane(s.columns, 0, 1, 1) == 0, "a pane off the screen refused")
  check(T.md_test_screen_pane(7, 5, 61, 20) == 1, "a narrow pane")
  N.md_screen_stats(s, 1)
  for i = 1, 30 do
    T.md_test_screen_line(i % 5, "00:00:05.00", "narrow", ("line %d in a narrow pane, long enough to wrap once"):format(i))
    if i % 3 == 0 then T.md_test_screen_run(70, 0) end
  end
  N.md_screen_stats(s, 0)
  check(s.scrolls >= 5, ("the narrow pane scrolled (%d)"):format(s.scrolls))
  settled("narrow pane")
  h:add(N.md_screen_hash())

  -- a fast stream (a line every 4 ms, scrolls and draws overlapping): once
  -- it stops, nothing is left undrawn
  for i = 1, 60 do
    T.md_test_screen_line(i % 5, "00:00:06.00", "fast", ("fast line %d"):format(i))
    T.md_test_screen_run(4, 0)
  end
  settled("fast stream")
  h:add(N.md_screen_hash())
  check(T.md_test_screen_pane(0, 0, s.columns, s.rows) == 1, "the whole screen again")
  T.md_test_screen_line(3, "00:00:07.00", "fast", "a fast stream, full width")
  for i = 1, 80 do
    T.md_test_screen_line(i % 5, "00:00:07.00", "fast", ("fast line %d"):format(i))
    T.md_test_screen_run(2, 0)
  end
  settled("fast stream, full width")
  h:add(N.md_screen_hash())

  -- the frame clock: 600 ms of the loop's Update
  N.md_screen_rate(30, 4000)
  N.md_screen_stats(s, 1)
  local frames = T.md_test_screen_run(600, 0)
  check(math.abs(frames - 18) <= 1, ("18 frames in 600 ms at 30 a second (%d)"):format(frames))
  -- a 200 ms stall: the frame times it missed are skipped, not made up
  N.md_screen_stats(s, 1)
  frames = T.md_test_screen_run(100, 200)
  N.md_screen_stats(s, 0)
  check(s.skipped >= 5 and s.skipped <= 7, ("a 200 ms stall skips 5 to 7 frame times (%d)"):format(s.skipped))
  check(frames <= 4, ("no burst after the stall (%d frames in 100 ms)"):format(frames))
  check(s.late == 1, ("one late frame (%d)"):format(s.late))

  T.md_test_screen_clear()
  T.md_test_screen_hold(0)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
