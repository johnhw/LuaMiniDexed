-- Test of the HDMI screen's splash (screen.splash; md_screen_freeze). Run
-- with the console command "test splash".
--
--   1. A layout (a framed log pane and a text pane), settled.
--   2. The splash (SD:/pictures/logo.lua, 1000 ms): the same panes at once;
--      the frames draw the splash (within their budget) and send it out,
--      once, and the hold begins; the frame after, the same cells as
--      before (the text pane's and the background's kept, the log panes'
--      lines taken again);
--      then they go on drawing the off-screen pixels, which match the
--      cells, but none goes out: the framebuffer still shows the splash,
--      the picture's cells in it.
--   3. After the time: the framebuffer matches the cells again.
--   4. Refusals: no such file, not a picture, a bad time: nil and why (or
--      screen.lua's error), the layout and the screen untouched.
--   5. md_screen_freeze(0) lets go at once.
--   6. The boot's fade (md_screen_fade): refused after the boot; in the
--      boot's window again (md_test_screen_boot), 300 ms held 100, ease 2,
--      it takes that long, and the colours are as they were after it (the
--      same pixels as before; the framebuffer matches the cells).
-- The hash covers the cells after each part.

local N = require "native"
local T = N.test
local screen = require "screen"
local hash = require "tests.hash"

local M = {}

M.Picture = "SD:/pictures/logo.lua"

function M.run(log)
  local s = screen.stats()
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
  local function verify()
    return T.md_test_screen_verify(0), T.md_test_screen_verify(1)
  end
  local function settled(what)
    local off, on
    for _ = 1, 15 do
      T.md_test_screen_run(200, 0)
      off, on = verify()
      if off == 0 and on == 0 then break end
    end
    check(off == 0 and on == 0, ("%s: the pixels match the cells (%d, %d wrong)"):format(what, off, on))
  end

  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  local layout = {
    { name = "log", x = 2, y = 2, w = 100, h = 30, border = "single", title = "Log" },
    { name = "t", kind = "text", x = 110, y = 2, w = 60, h = 10 },
  }
  check(screen.layout(layout), "a layout")
  local panes = screen.panes
  for i = 1, 5 do T.md_test_screen_line(3, "", "test", "line " .. i) end
  screen.pane("t"):put(0, 0, "text pane", "bright_yellow")
  settled("the layout")
  local before = T.md_test_screen_hash()
  h:add(before)

  -- 2. the splash
  local art = assert(screen.picture(M.Picture))
  check(art.w == 129 and art.h == 10, ("the picture is %sx%s"):format(tostring(art.w), tostring(art.h)))
  local c0 = screen.stats().copies
  local ok, err = screen.splash(M.Picture, 1000)
  check(ok, "the splash: " .. tostring(err))
  check(screen.panes == panes and screen.pane("t") and screen.pane("log"), "the layout's panes are back")
  -- the frames draw the splash, then send it out: the hold begins
  local t0 = N.md_clock_us()
  while screen.stats().copies == c0 and N.md_clock_us() - t0 < 3e6 do T.md_test_screen_run(20, 0) end
  local th = N.md_clock_us()
  check(screen.stats().copies == c0 + 1, ("the splash sent out once (%d)"):format(screen.stats().copies - c0))
  T.md_test_screen_run(50, 0)         -- (the log panes take their lines again: the frame after)
  check(T.md_test_screen_hash() == before, "the layout's cells are back once the splash is out")
  T.md_test_screen_line(3, "", "test", "behind the splash")
  local off, on
  repeat
    T.md_test_screen_run(50, 0)
    off, on = verify()
  until off == 0 or N.md_clock_us() - th > 800000
  local held = N.md_clock_us() - th < 900000
  check(off == 0, ("behind the splash the pixels are drawn (%d wrong)"):format(off))
  if held then
    check(on > 1000, ("the framebuffer still shows the splash (%d cells differ)"):format(on))
    check(screen.stats().copies == c0 + 1, ("one copy out, the splash's (%d)"):format(screen.stats().copies - c0))
  else
    log("(the host was slow: the hold was over before it was checked)")
  end
  h:add(T.md_test_screen_hash())

  -- 3. after the time
  while N.md_clock_us() - th < 1100000 do T.md_test_screen_run(50, 0) end
  settled("after the splash")
  local pl = screen.pane("log")
  local last = pl:read(0, pl.h - 1, 40)
  check(last:find("behind the splash", 1, true), "the line logged behind it shows: " .. last)
  h:add(T.md_test_screen_hash())

  -- 4. refusals
  local now = T.md_test_screen_hash()
  local got, why = screen.splash("SD:/pictures/no-such-picture.lua", 100)
  check(got == nil and type(why) == "string", "no such file: " .. tostring(why))
  got, why = screen.splash({ w = 3 }, 100)
  check(got == nil and why == "not a picture (no rows)", "not a picture: " .. tostring(why))
  got, why = pcall(screen.splash, art, -5)
  check(not got and tostring(why):find("^screen: "), "a bad time: " .. tostring(why))
  check(T.md_test_screen_hash() == now and screen.panes == panes, "refusals keep the layout")
  settled("after the refusals")

  -- 5. let go at once
  check(screen.splash(art, 10000), "a long splash")
  N.md_screen_freeze(0)
  settled("let go")
  check(T.md_test_screen_hash() == now, "the layout after a let-go splash")
  h:add(T.md_test_screen_hash())

  -- 6. the fade: only at boot
  local px = T.md_test_screen_pixels()
  local f0 = N.md_clock_us()
  check(N.md_screen_fade(300, 100, 2000) == 0 and N.md_clock_us() - f0 < 100000, "no fade after the boot")
  T.md_test_screen_boot(1)
  f0 = N.md_clock_us()
  check(N.md_screen_fade(300, 100, 2000) == 1, "the fade, in the boot's window")
  local took = N.md_clock_us() - f0
  T.md_test_screen_boot(0)
  check(took >= 400000 and took < 10e6, ("the fade took %d ms"):format(math.floor(took / 1000)))
  check(T.md_test_screen_pixels() == px, "the colours are as they were after the fade")
  settled("after the fade")
  check(T.md_test_screen_hash() == now, "the cells after the fade")
  h:add(T.md_test_screen_hash())

  screen.layout()
  T.md_test_screen_clear()
  T.md_test_screen_hold(0)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
