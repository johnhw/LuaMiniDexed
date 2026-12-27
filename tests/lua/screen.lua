-- Test of the HDMI console (core/screenconsole.cpp, notes/hdmi.md). Run
-- with the console command "test screen".
--
-- With the log held off the panes, fixed lines go in; the hash covers the
-- cells after each step and the pixels twice (the font, the palette, the
-- renderer). Once settled, every cell's pixels are its glyph's, off-screen
-- and in the framebuffer ("settled" below).
--   1. The default layout (one log pane, the whole screen within C++'s
--      margins): each severity, a line that wraps, a flood of more lines
--      than the pane has rows, a scroll of two lines.
--   2. Layouts refused (too many panes, no kind, off the screen, empty,
--      overlapping, no list), and the old one kept.
--   3. A narrow log pane at a column no DMA width divides: its scrolls
--      move only its columns (the DMA's strides), and fast streams.
--   4. Four panes: log panes filtered by source and by severity, one that
--      cuts long lines, one only printed to; a text pane. The background's
--      writes skip the panes' cells, a pane's stop at its edge; the lines
--      printed to a pane kept by a layout with it in the same place, not
--      by one with it elsewhere; the log's colours; two panes scrolling at
--      once (the DMA's moves chained); paging back and forward; a pane
--      cleared; a palette change drawn over several frames by the budget.
--      A pane paged back keeps its rows while lines come, however it is
--      drawn again, and the next page goes on from them; the rows gone from
--      the history, it is at the oldest left.
--   5. The frame clock, through the main loop's own Update: the frames in
--      600 ms (within one of fps x 0.6, less the times a busy host made
--      them skip), and the frame times a 200 ms stall skipped.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

local KIND = { text = 1, log = 2 }

-- md_screen_layout from a list of { x, y, w, h, kind, attr, level, wrap,
-- source } (kind: "text", "log" or a number; default a log pane, white on
-- black, every severity, wrapped, every source)
-- (an empty list: as C++'s default, one log pane within its margins, 4
-- and 2 cells)
local function layout(panes)
  if #panes == 0 then
    local s = ffi.new("md_screen_info")
    N.md_screen_stats(s, 0)
    panes = { { x = 4, y = 2, w = s.columns - 8, h = s.rows - 4 } }
  end
  local a = ffi.new("md_pane_spec[?]", math.max(#panes, 1))
  for i, p in ipairs(panes) do
    local s = a[i - 1]
    s.x, s.y, s.w, s.h = p.x, p.y, p.w, p.h
    s.kind = KIND[p.kind or "log"] or p.kind
    s.attr = p.attr or 0x07
    s.level = p.level or 4
    s.wrap = p.wrap == false and 0 or 1
    ffi.copy(s.source, p.source or "")
  end
  return N.md_screen_layout(a, #panes)
end
local function no_panes() return N.md_screen_layout(nil, 0) end

-- A pane's text, its rows joined by "|"
local function text(pane, w, h)
  local buf = ffi.new("char[?]", w)
  local rows = {}
  for row = 0, h - 1 do
    local n = N.md_pane_read(pane, 0, row, buf, nil, w)
    rows[#rows + 1] = ffi.string(buf, n)
  end
  return table.concat(rows, "|")
end

local function cell(pane, col, row)
  local c, a = ffi.new("char[1]"), ffi.new("uint16_t[1]")
  if N.md_pane_read(pane, col, row, c, a, 1) ~= 1 then return nil end
  return ffi.string(c, 1), a[0]
end

-- The attribute of the first cell of some text in a pane (nil: not there)
local function attr_of(pane, w, h, needle)
  local buf = ffi.new("char[?]", w)
  for row = 0, h - 1 do
    local n = N.md_pane_read(pane, 0, row, buf, nil, w)
    local col = ffi.string(buf, n):find(needle, 1, true)
    if col then return select(2, cell(pane, col - 1, row)) end
  end
end

function M.run(log)
  if not screentest.available(log) then return false end
  local s = ffi.new("md_screen_info")
  N.md_screen_stats(s, 1)
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local function settled(what) screentest.settled(check, what) end

  screentest.held(function()
    -- 1. the default layout
    h:add(("%dx%d, %dx%d cells"):format(s.width, s.height, s.columns, s.rows))
    check(layout {} == 0, "the default layout")
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())

    -- one line of each severity, then one that wraps
    for sev = 0, 4 do
      T.md_test_screen_line(sev, "00:00:01.00", "test", ("severity %d: a line of the log"):format(sev))
    end
    T.md_test_screen_line(3, "00:00:02.00", "wrap", ("0123456789"):rep(45))
    T.md_test_screen_line(3, "", "", "no time, no source")
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())

    -- a flood: more lines than the pane has rows, all at once
    N.md_screen_stats(s, 1)
    for i = 1, 3 * s.rows do
      T.md_test_screen_line(i % 5, "00:00:03.00", "flood", ("line %d of the flood"):format(i))
    end
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())
    N.md_screen_stats(s, 0)
    check(s.redraws >= 1, "the flood redrawn, not scrolled")
    check(s.lines_dropped > 0, "the flood's oldest lines dropped (more than the ring holds)")

    -- a few lines after it: one scroll, the cells moved
    N.md_screen_stats(s, 1)
    T.md_test_screen_line(2, "00:00:04.00", "after", "a warning after the flood")
    T.md_test_screen_line(1, "00:00:04.00", "after", "and an error")
    T.md_test_screen_run(100, 0)
    h:add(T.md_test_screen_hash())
    N.md_screen_stats(s, 0)
    check(s.scrolls == 1, ("one scroll for two lines (%d)"):format(s.scrolls))
    h:add(T.md_test_screen_pixels())
    settled("full width")

    -- 2. layouts refused, the old one kept
    local before = T.md_test_screen_hash()
    local many = {}
    for i = 1, 17 do many[i] = { x = i - 1, y = 0, w = 1, h = 1 } end
    check(layout(many) == 1 * 256 + 17, "17 panes refused")
    check(layout { { x = 0, y = 0, w = 10, h = 5, kind = 3 } } == 2 * 256 + 1, "a pane of no kind refused")
    check(layout { { x = 0, y = 0, w = 10, h = 5 }, { x = s.columns - 5, y = 0, w = 6, h = 5 } } == 3 * 256 + 2,
          "a pane off the screen refused")
    check(layout { { x = 0, y = 0, w = 10, h = 5 }, { x = 0, y = 10, w = 0, h = 5 } } == 3 * 256 + 2,
          "an empty pane refused")
    check(layout { { x = 0, y = 0, w = 10, h = 5 }, { x = 9, y = 4, w = 5, h = 5 } } == 4 * 256 + 2,
          "overlapping panes refused")
    check(N.md_screen_layout(nil, 1) == 2 * 256 + 1, "a missing list refused")
    check(T.md_test_screen_hash() == before, "a refused layout changes nothing")

    -- 3. a narrow pane at an unaligned column; the lines before it gone
    T.md_test_screen_clear()
    check(layout { { x = 7, y = 5, w = 61, h = 20 } } == 0, "a narrow pane")
    N.md_screen_stats(s, 1)
    for i = 1, 30 do
      T.md_test_screen_line(i % 5, "00:00:05.00", "narrow", ("line %d in a narrow pane, long enough to wrap once"):format(i))
      if i % 3 == 0 then T.md_test_screen_run(70, 0) end
    end
    N.md_screen_stats(s, 0)
    check(s.scrolls >= 5, ("the narrow pane scrolled (%d)"):format(s.scrolls))
    settled("narrow pane")
    h:add(T.md_test_screen_hash())

    -- a fast stream (a line every 4 ms, scrolls and draws overlapping): once
    -- it stops, nothing is left undrawn
    for i = 1, 60 do
      T.md_test_screen_line(i % 5, "00:00:06.00", "fast", ("fast line %d"):format(i))
      T.md_test_screen_run(4, 0)
    end
    settled("fast stream")
    h:add(T.md_test_screen_hash())
    local c1 = ffi.new("char[1]")
    check(no_panes() == 0 and N.md_pane_read(1, 0, 0, c1, nil, 1) == 0, "no panes: the background only")
    check(layout {} == 0, "the default again")
    for i = 1, 80 do
      T.md_test_screen_line(i % 5, "00:00:07.00", "fast", ("fast line %d"):format(i))
      T.md_test_screen_run(2, 0)
    end
    settled("fast stream, full width")
    h:add(T.md_test_screen_hash())

    -- 4. four panes
    T.md_test_screen_clear()
    local four = {
      { x = 1, y = 1, w = 60, h = 20, attr = 0x0107, source = "alpha,beta" },	-- 1
      { x = 62, y = 1, w = 40, h = 20, level = 2, wrap = false },		-- 2
      { x = 1, y = 22, w = 50, h = 10, kind = "text", attr = 0x010F },		-- 3
      { x = 104, y = 1, w = 50, h = 30, level = 0 },				-- 4
    }
    check(layout(four) == 0, "four panes")

    -- the background's writes skip the panes; a pane's stop at its edge
    N.md_pane_put(0, 0, 1, ("#"):rep(80), 80, nil, 0x0E)
    check(cell(0, 0, 1) == "#" and cell(0, 61, 1) == "#", "the background written around the panes")
    check(cell(1, 0, 0) == " " and cell(2, 0, 0) == " ", "the background's write skipped the panes")
    N.md_pane_put(3, 45, 0, "0123456789", 10, nil, 0x010E)
    check(text(3, 50, 1):sub(46) == "01234", "a pane's write cut at its edge")
    check(cell(0, 51, 22) == " ", "nothing written past a pane's edge")
    check(N.md_pane_read(3, 45, 0, nil, nil, 10) == 5, "a read cut at a pane's edge")
    N.md_pane_put(3, 0, 1, "abc", 3, ffi.new("uint16_t[3]", 0x010C, 0x010D, 0x010E), 0)
    local _, a = cell(3, 1, 1)
    check(a == 0x010D, "attributes a cell each")
    check(N.md_pane_print(3, "no", 0x07, 0) == 0, "a text pane is not printed to")
    check(N.md_pane_print(9, "no", 0x07, 0) == 0, "no pane 9")
    check(N.md_pane_print(4, "printed to pane 4", 0x0A, 0) == 1, "printed to a log pane")

    -- the filters
    T.md_test_screen_line(3, "00:00:08.00", "alpha", "an alpha notice")
    T.md_test_screen_line(2, "00:00:08.00", "beta", "a beta warning")
    T.md_test_screen_line(1, "00:00:08.00", "gamma", "a gamma error")
    T.md_test_screen_line(4, "00:00:08.00", "alphabet", "not alpha")
    T.md_test_screen_line(1, "00:00:08.00", "beta", ("a long beta error "):rep(5))
    settled("four panes")
    h:add(T.md_test_screen_hash())
    local p1, p2, p4 = text(1, 60, 20), text(2, 40, 20), text(4, 50, 30)
    check(p1:find("an alpha notice") and p1:find("a beta warning") and not p1:find("gamma")
          and not p1:find("not alpha"), "pane 1: its sources only")
    check(p2:find("a beta warning") and p2:find("a gamma error") and not p2:find("alpha"),
          "pane 2: warnings and errors only")
    check(p4:find("printed to pane 4") and not p4:find("alpha"), "pane 4: what is printed to it only")
    -- (pane 1's wrapped rows start under the text: the spaces aside)
    check(select(2, p1:gsub("%s", ""):gsub("betaerror", "")) == 5
          and select(2, p2:gsub("beta error", "")) == 1,
          "pane 1 wraps a long line, pane 2 cuts it")

    -- the log's colours: an error's foreground changed, the panes written
    -- again; then as they were
    check(attr_of(2, 40, 20, "a gamma error") == 0x09, "an error in bright red")
    N.md_screen_log_colours(ffi.new("uint16_t[2]", 0x010F, 0x0D), 2)
    settled("the log's colours")
    check(attr_of(2, 40, 20, "a gamma error") == 0x0D, "an error in the colour set")
    N.md_screen_log_colours(ffi.new("uint16_t[2]", 0x010F, 0x09), 2)   -- (screen.LogColours's)
    settled("the log's colours again")

    -- printed lines: kept by the same layout again, not by a pane elsewhere
    check(layout(four) == 0, "the four panes again")
    settled("the four panes again")
    check(text(4, 50, 30):find("printed to pane 4", 1, true), "the same place: its printed line kept")
    four[4].y = 2
    check(layout(four) == 0, "pane 4 moved")
    settled("pane 4 moved")
    check(not text(4, 50, 30):find("printed to pane 4", 1, true), "pane 4 elsewhere: no printed line")
    four[4].y = 1
    check(layout(four) == 0, "pane 4 back")
    settled("pane 4 back")
    check(text(4, 50, 30):find("printed to pane 4", 1, true), "pane 4 back: its line again")
    check(layout { four[1], four[4] } == 0, "pane 4 as another layout's second")
    settled("pane 4 as another layout's second")
    check(text(2, 50, 30):find("printed to pane 4", 1, true), "the same place, whatever its number")
    check(layout(four) == 0, "the four once more")

    -- two panes scrolling at once (warnings from alpha: panes 1 and 2)
    N.md_screen_stats(s, 1)
    for i = 1, 40 do
      T.md_test_screen_line(2, "00:00:09.00", "alpha", ("warning %d to two panes"):format(i))
      if i % 4 == 0 then T.md_test_screen_run(70, 0) end
    end
    settled("two panes scrolling")
    N.md_screen_stats(s, 0)
    check(s.scrolls >= 10, ("both panes scrolled (%d)"):format(s.scrolls))
    h:add(T.md_test_screen_hash())

    -- paging back and forward
    local following = T.md_test_screen_hash()
    check(N.md_pane_scroll(1, 5) == 5, "pane 1 paged back 5 rows")
    settled("paged back")
    check(text(1, 60, 20):find("warning 35 to two panes", 1, true)
          and not text(1, 60, 20):find("warning 36 to", 1, true), "pane 1 shows the rows before")
    h:add(T.md_test_screen_hash())
    local most = N.md_pane_scroll(1, 100000)
    check(most > 5, ("paged back to the oldest (%d)"):format(most))
    settled("paged back to the oldest")
    check(text(1, 60, 20):find("an alpha notice", 1, true), "the oldest line shown")
    -- lines that come while paged back do not move it
    T.md_test_screen_line(2, "00:00:10.00", "alpha", "while paged back")
    settled("a line while paged back")
    check(not text(1, 60, 20):find("while paged back", 1, true), "paged back, a new line not shown")
    check(N.md_pane_scroll(1, -1000000) == 0, "following again")
    settled("following again")
    check(text(1, 60, 20):find("while paged back", 1, true), "following, the new line shown")
    check(T.md_test_screen_hash() ~= following, "the pane moved on by the line")

    -- a pane cleared forgets its lines, one printed just before too
    T.md_test_screen_line(3, "00:00:11.00", "alpha", "a warning just before")
    N.md_pane_clear(1, 0x0107)
    T.md_test_screen_line(3, "00:00:11.00", "alpha", "after the clear")
    settled("pane cleared")
    p1 = text(1, 60, 20)
    check(p1:find("after the clear", 1, true) and not p1:find("warning", 1, true), "a cleared pane forgot its lines")
    check(N.md_pane_scroll(1, 10) == 0, "nothing to page back to after a clear")
    h:add(T.md_test_screen_hash())

    -- a palette change: every cell drawn again, over several frames
    N.md_screen_stats(s, 1)
    N.md_screen_palette(1, 0x203080)
    T.md_test_screen_run(400, 0)
    N.md_screen_stats(s, 0)
    check(s.over_budget >= 2, ("the redraw spread over frames (%d over budget)"):format(s.over_budget))
    check(T.md_test_screen_verify(1) == 0, "the frames drew it all")
    h:add(T.md_test_screen_pixels())
    N.md_screen_palette(1, 0xAA0000)

    -- back to the default
    T.md_test_screen_clear()
    check(layout {} == 0, "the default layout again")
    settled("the default layout again")

    -- paged back while lines come: the same rows, also written again, and
    -- the next page from them
    T.md_test_screen_clear()
    check(layout { { x = 1, y = 1, w = 60, h = 10 } } == 0, "a pane to page")
    local made = 0
    local function more(n)
      for _ = 1, n do
        made = made + 1
        T.md_test_screen_line(3, "", "", ("row %d"):format(made))
        if made % 32 == 0 then T.md_test_screen_run(50, 0) end
      end
      T.md_test_screen_run(100, 0)
    end
    local function top(want, what)
      T.md_test_screen_run(100, 0)
      local row = tonumber(text(1, 60, 1):match("row (%d+)"))
      check(row == want, ("%s: row %s at the top (want %d)"):format(what, tostring(row), want))
    end
    local function written_again()      -- (the log's colours, as they are)
      N.md_screen_log_colours(ffi.new("uint16_t[2]", 0x010F, 0x09), 2)
    end
    more(60)
    N.md_pane_scroll(1, 9)
    top(42, "paged back a page")
    more(5)
    top(42, "5 lines more")
    N.md_pane_scroll(1, 9)
    top(33, "a page further")
    more(20)
    written_again()
    top(33, "20 lines more, the pane written again")
    N.md_pane_scroll(1, 9)
    top(24, "a page further still")
    more(600)                           -- (512 are kept)
    written_again()
    top(made - 511, "its rows gone: the oldest left")
    check(N.md_pane_scroll(1, -1000000) == 0, "following")
    top(made - 9, "following")
    T.md_test_screen_clear()
    check(layout {} == 0, "the default layout once more")
    settled("the default layout once more")

    -- 5. the frame clock: 600 ms of the loop's Update
    N.md_screen_rate(30, 4000)
    N.md_screen_stats(s, 1)
    local frames = T.md_test_screen_run(600, 0)
    N.md_screen_stats(s, 0)
    -- (a busy host makes frames late: those skip their times, so the count
    -- may fall short by what was skipped, never go over)
    check(frames <= 19 and frames + s.skipped >= 17,
          ("18 frames in 600 ms, less those skipped (%d; %d late, %d skipped, %d waited, worst %d us)")
          :format(frames, s.late, s.skipped, s.copy_waits, s.worst_us))
    -- a 200 ms stall: the frame times it missed are skipped, not made up
    N.md_screen_stats(s, 1)
    frames = T.md_test_screen_run(100, 200)
    N.md_screen_stats(s, 0)
    check(s.skipped >= 5 and s.late >= 1, ("a 200 ms stall skips its 6 frame times, within one (%d, %d late)")
          :format(s.skipped, s.late))
    check(frames <= 4, ("no burst after the stall (%d frames in 100 ms)"):format(frames))
  end)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
