-- Test of the HDMI screen's robustness (notes/hdmi.md §5, stage 6). Run
-- with the console command "test screenrobust" (tests/run-screenfault.sh
-- tests what needs the main loop: full resets, Lua stopped, a script
-- printing without end).
--
-- With the log held off the panes (only injected lines reach them):
--   1. Odd arguments to screen.lua: each call returns, or throws an error
--      of screen.lua's own ("screen: ..."), quickly. Places far off the
--      screen (2^32 and more: C++ takes them as unsigned) draw nothing,
--      rather than wrapping round to the top left.
--   2. The natives given places, panes and counts out of range.
--   3. A panic's drawing (md_test_screen_panic: without the halt): a panic
--      line in its colours, the framebuffer matching the cells.
--   4. A reset (screen.reset, md_screen_reset as a full reset calls it):
--      the default layout again, the palette's own colours (the same
--      pixels as before a colour was changed).
--   5. A flood of printed lines into a log pane: it keeps up, drops what
--      it must, and ends with the last lines shown and every pixel right.
-- The hash covers the cells after each part.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

local Far = { 2^32, 2^32 + 1, 2^40, 2^53, 1e300 }

function M.run(log)
  if not screentest.available(log) then return false end
  local s = screen.stats()                      -- (the rate, put back after part 2)
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local function settled(what) screentest.settled(check, what) end
  -- fn(...) returns, or throws screen.lua's own error, within 50 ms
  local function odd(what, fn, ...)
    local t0 = N.md_clock_us()
    local ok, err = pcall(fn, ...)
    local us = N.md_clock_us() - t0
    check(ok or tostring(err):find("^screen: "), ("%s: %s"):format(what, tostring(err)))
    check(us < 50000, ("%s: took %d us"):format(what, us))
    return ok, err
  end

  screentest.held(function()
    local cols, rows = screen.size()
    check(screen.layout {
      { name = "t", kind = "text", x = 0, y = 0, w = 60, h = 20, border = "single" },
      { name = "l", x = 60, y = 0, w = 60, h = 20, border = "double", title = "log" },
    }, "a layout")
    local t, l = screen.pane("t"), screen.pane("l")
    local art = { rows = { { "AB", "\x1F\x1F" } } }
    settled("the layout")

    -- 1. odd arguments to screen.lua
    local before = T.md_test_screen_hash()
    for _, f in ipairs(Far) do
      odd("put far right " .. f, t.put, t, f, 0, "X")
      odd("put far down " .. f, t.put, t, 0, f, "X")
      odd("text far " .. f, screen.text, f, f, "X")
      odd("blit far " .. f, screen.blit, nil, f, 0, art)
      odd("blit in a pane far " .. f, screen.blit, t, 0, f, art)
      odd("hline far " .. f, screen.hline, f, 0, 5)
      odd("vline far " .. f, screen.vline, 0, f, 5)
      odd("box far " .. f, screen.box, f, f, 10, 10, { title = "x", fill = true })
      odd("box ending far " .. f, screen.box, f - 5, 0, 10, 10)
      odd("read far " .. f, t.read, t, f, f, 3)
    end
    check(T.md_test_screen_hash() == before, "places far off the screen draw nothing")

    odd("hline very long", screen.hline, 0, rows - 1, 2^40)
    odd("vline very long", screen.vline, cols - 1, 0, 2^40, "double")
    odd("box very big", screen.box, 125, 25, 2^40, 2^40, { fill = true, title = "big", align = "right" })
    odd("bar very wide", t.bar, t, 0, 0, 2^40, 0.5)
    odd("bar of NaN", t.bar, t, 0, 1, 5, 0 / 0)
    odd("bar of a string", t.bar, t, 0, 1, 5, "half")
    local ok, c = odd("read very many", t.read, t, 0, 0, 2^40)
    check(ok and #c == t.w, "a read cut at the pane's edge")
    odd("read -1", t.read, t, 0, 0, -1)
    for _, n in ipairs { 2^40, -2^40, 2^31, -2^31 - 1, 0 / 0, 1 / 0, -1 / 0, 0.5, "1" } do
      odd("page " .. tostring(n), l.page, l, n)
    end
    check(l:page(-2^40) == 0, "paged forward past the end: following the log")
    odd("print to a text pane", t.print, t, "x")
    odd("a colour out of range", t.put, t, 0, 0, { "a", { 300 } })
    odd("a colour of a table", t.put, t, 0, 0, "a", {})
    odd("palette 256", screen.palette, 256, 0)
    odd("palette -1", screen.palette, 1, -1)
    odd("palette NaN", screen.palette, 1, 0 / 0)
    odd("blit a string", screen.blit, nil, 0, 0, "art")
    odd("blit a bad row", screen.blit, nil, 0, 0, { rows = { 1 } })
    odd("blit a short row", screen.blit, nil, 0, 0, { rows = { { "abc", "\7" } } })
    odd("a field of odd values", t.field, t, 3, 12.5, false)
    odd("UTF-8 cut short", t.put, t, 0, 4, "\xE2\x94")
    check(select(1, screen.picture("SD:/no/such.lua")) == nil, "a picture that is not there: nil")
    check(select(1, screen.picture("SD:/minidexed.lua")) == nil, "a file that is not a picture: nil")
    local hash0 = T.md_test_screen_hash()
    for i, list in ipairs {
      "x", { 1 }, { { x = 65536, y = 0, w = 10, h = 10 } }, { { x = 0, y = 0, w = 2^32 + 10, h = 10 } },
      { { x = 0, y = 2^32, w = 10, h = 10 } }, { { x = 0, y = 0, w = 10, h = 10, source = { 1, {} } } },
      { { x = 0, y = 0, w = 10, h = 10, source = ("s"):rep(24) } }, { { x = -1, y = 0, w = 10, h = 10 } },
      { { x = 0.5, y = 0, w = 10, h = 10 } }, { { x = 0 / 0, y = 0, w = 10, h = 10 } },
      { { x = 0, y = 0, w = 10, h = 10, level = 9 } }, { { x = 0, y = 0, w = 10, h = 10, fg = "puce" } },
      { { x = 0, y = 0, w = 10, h = 10, [1] = 2 } }, { { x = 0, y = 0, w = 10, h = 10, wrap = "yes" } },
    } do
      local ok2, got, err = pcall(screen.layout, list)
      check(ok2 and got == nil and type(err) == "string", ("layout %d refused: %s"):format(i, tostring(got)))
    end
    check(T.md_test_screen_hash() == hash0 and screen.pane("t") == t, "refused layouts keep the old one")
    h:add(T.md_test_screen_hash())

    -- 2. the natives out of range
    local cbuf = ffi.new("char[8]")
    N.md_pane_put(17, 0, 0, "X", 1, nil, 7)
    N.md_pane_put(99, 0, 0, "X", 1, nil, 7)
    N.md_pane_put(1, 0xFFFFFFFF, 0xFFFFFFFF, "X", 1, nil, 7)
    N.md_pane_put(1, 0, 0, nil, 5, nil, 7)
    N.md_pane_clear(17, 7)
    N.md_screen_palette(256, 0xFFFFFF)
    N.md_screen_palette(0xFFFFFFFF, 0)
    check(N.md_pane_read(17, 0, 0, cbuf, nil, 1) == 0, "read pane 17: nothing")
    check(N.md_pane_read(1, 0xFFFFFFFF, 0, cbuf, nil, 8) == 0, "read far right: nothing")
    check(N.md_pane_read(1, 0, 0, nil, nil, 8) == 8, "read into nothing: counted")
    check(N.md_pane_print(0, "x", 7, 0) == 0 and N.md_pane_print(1, "x", 7, 0) == 0
          and N.md_pane_print(17, "x", 7, 0) == 0 and N.md_pane_print(2, nil, 7, 0) == 0,
          "print to the background, a text pane, no pane, nothing: refused")
    check(N.md_pane_scroll(2, 0x7FFFFFFF) >= 0 and N.md_pane_scroll(2, -0x80000000) == 0,
          "scroll the most either way")
    check(N.md_pane_scroll(1, 5) == 0 and N.md_pane_scroll(17, 5) == 0, "scroll a text pane, no pane")
    check(T.md_test_screen_hash() == hash0, "out of range: nothing drawn")
    N.md_screen_rate(0, 0)
    check(screen.stats().fps == 1 and screen.stats().budget_us == 200, "rate 0: the least")
    N.md_screen_rate(0xFFFFFFFF, 0xFFFFFFFF)
    check(screen.stats().fps == 60 and screen.stats().budget_us == 30000, "rate huge: the most")
    N.md_screen_rate(s.fps, s.budget_us)
    settled("after the odd arguments")

    -- 3. a panic's drawing
    T.md_test_screen_clear()
    screen.layout()
    T.md_test_screen_line(2, "00:00:00.00", "test", "a warning before it")
    T.md_test_screen_line(0, "00:00:00.00", "test", "PANIC: injected")
    T.md_test_screen_panic()
    check(T.md_test_screen_verify(1) == 0, "a panic: the framebuffer is the cells (copied at once)")
    local lp = screen.pane("log")
    local text, attrs = lp:read(0, lp.h - 1, lp.w)
    local at = text:find("PANIC", 1, true)
    local a = at and attrs[at] or 0
    check(a == 0x010F, ("a panic line: bright white on red (%04X in %s)"):format(a, text))
    h:add(T.md_test_screen_hash())

    -- 4. a reset
    local function scene()
      T.md_test_screen_clear()
      screen.layout { { name = "all", kind = "text", x = 0, y = 0, w = cols, h = rows } }
      screen.pane("all"):put(0, 0, "Reset \1\2 ═╬", "bright_white", "blue")
      screen.pane("all"):put(0, 1, "every colour", "red", "white")
      settled("the scene")
      return T.md_test_screen_pixels()
    end
    local pixels = scene()
    screen.palette("white", 0x123456)
    screen.palette("blue", 0xFFFF00)
    check(scene() ~= pixels, "colours changed: other pixels")
    screen.reset()
    T.md_test_screen_hold(1)
    local _, _, aw = screen.area()
    check(#screen.panes == 1 and screen.pane("log") and screen.pane("log").w == aw,
          "screen.reset: the default layout")
    check(scene() == pixels, "screen.reset: the palette's own colours")
    screen.palette("white", 0x123456)
    N.md_screen_reset()
    T.md_test_screen_hold(1)
    check(N.md_pane_read(2, 0, 0, cbuf, nil, 1) == 0 and N.md_pane_read(1, cols - 9, rows - 5, cbuf, nil, 1) == 1
          and N.md_pane_read(1, cols - 8, rows - 5, cbuf, nil, 1) == 0,
          "md_screen_reset: one pane, the screen within the default margins (4, 2)")
    screen.layout()
    check(scene() == pixels, "md_screen_reset: the palette's own colours")

    -- 5. a flood into a log pane
    T.md_test_screen_clear()
    screen.layout {
      { name = "a", x = 0, y = 0, w = 96, h = 60, border = "single", level = "none" },
      { name = "b", x = 96, y = 0, w = 96, h = 60, border = "single", level = "none", wrap = false },
    }
    local pa, pb = screen.pane("a"), screen.pane("b")
    local s0 = screen.stats()
    local t0 = N.md_clock_us()
    local lines = 3000
    for i = 1, lines do
      pa:print(("flood %d: %s"):format(i, ("abcdefghij"):rep(i % 25)))
      pb:print(("flood %d"):format(i), i % 16)
      if i % 100 == 0 then T.md_test_screen_run(2, 0) end
    end
    local us = N.md_clock_us() - t0
    settled("after the flood")
    local s1 = screen.stats()
    check(us < 30e6, ("%d lines printed in %d ms"):format(lines * 2, math.floor(us / 1000)))
    log(("flood: %d lines in %d ms; %d dropped, %d frames, %d scrolls, %d redraws"):format(
      lines * 2, math.floor(us / 1000), s1.lines_dropped - s0.lines_dropped, s1.frames - s0.frames,
      s1.scrolls - s0.scrolls, s1.redraws - s0.redraws))
    local last = pb:read(0, pb.h - 1, 10)
    check(last == "flood 3000", "the last line shown: " .. last)
    h:add(pb:read(0, pb.h - 1, pb.w))

  end)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
