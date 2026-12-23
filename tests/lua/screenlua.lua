-- Test of the HDMI screen's Lua side (lua/screen.lua, notes/hdmi.md §4).
-- Run with the console command "test screenlua".
--
-- With the log held off the panes (only injected lines reach them):
--   1. Text: UTF-8 to code page 437, characters it lacks, broken UTF-8,
--      raw bytes; colours by name and number.
--   2. Lines on the background and their joins, cell by cell: a box with a
--      divider and a cross line, single meeting double, a mix code page
--      437 has no character for (the nearest).
--   3. A framed layout whose frames share lines: the joins where they
--      meet, the titles, the panes' places inside their frames.
--   4. Text panes: a field written again unchanged draws nothing, runs of
--      colours, a bar, a toggle, a picture (blit), cut at the edge.
--   5. Log panes: filtered by source, printed lines; a log line's UTF-8
--      as cells (C++'s mapping).
--   6. The hook screen.layout: run when a handler is added and removed.
--   7. Pictures (SD:/pictures/banner.lua, made by tools/ansi2lua.py):
--      loaded, blitted whole, from a later row, cut at a pane's edges.
--   8. Layouts refused (by Lua and by C++), the old one kept; the setting
--      screen.panes applied (waiting while a layout not the setting's is
--      shown), a bad one refused, the default again.
--   9. Colours defined, then undefined: their places' own RGB again (the
--      pixels as they were).
-- The hash covers the cells after each part, and the pixels once.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local hooks = require "hooks"
local config = require "config"
local hash = require "tests.hash"
local screentest = require "tests.screentest"

local M = {}

local function nums(t) return table.concat(t, ",") end

local bytes = screentest.bytes

function M.run(log)
  if not screentest.available(log) then return false end
  local s = screen.stats()                      -- (a md_screen_info, read again below)
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local function same(got, want, what)
    check(got == want, ("%s: %s (want %s)"):format(what, bytes(got), bytes(want)))
  end
  local bg = screen.background
  -- what a background cell has: its byte
  local function at(x, y)
    return (bg:read(x, y, 1))
  end
  local function settled(what) screentest.settled(check, what) end

  screentest.held(function()
    local cols, rows = screen.size()
    h:add(("%dx%d cells"):format(cols, rows))

    -- 1. text and colours
    same(screen.cells("┌─┐│└┘├┤┬┴┼"), "\xDA\xC4\xBF\xB3\xC0\xD9\xC3\xB4\xC2\xC1\xC5", "single lines")
    same(screen.cells("╔═╗║╚╝╟╢╦"), "\xC9\xCD\xBB\xBA\xC8\xBC\xC7\xB6\xCB", "double lines")
    same(screen.cells("█▀▄▌▐░▒▓"), "\xDB\xDF\xDC\xDD\xDE\xB0\xB1\xB2", "blocks")
    same(screen.cells("é→♪☺ß"), "\x82\x1A\x0D\x01\xE1", "letters and symbols")
    same(screen.cells("plain ASCII"), "plain ASCII", "ASCII as it is")
    same(screen.cells("a\tb\n\0c\127"), "a b  c ", "control characters as spaces")
    same(screen.cells("日本 €"), "?? ?", "characters code page 437 lacks")
    same(screen.cells("a\xFFb\xC3"), "a?b?", "broken UTF-8")
    same(screen.cells("\xE2\x94x"), "?x", "a sequence cut short")
    same(screen.cells(screen.raw("\xC4\xFF")), "\xC4\xFF", "raw bytes")
    check(screen.attr("red", "blue") == 1 + 256 * 4, "red on blue")
    check(screen.attr() == 7, "white on black by default")
    check(screen.attr(14, "Bright_Black") == 14 + 256 * 8, "numbers and names in any case")
    check(not pcall(screen.attr, "mauve"), "an unknown colour refused")
    check(screen.attr(16, 255) == 16 + 256 * 255, "xterm's colours by number")
    check(not pcall(screen.attr, 256), "colour 256 refused")
    check(screen.rgb(0x1A, 0x1A, 0x1A) == 0x1A1A1A and screen.rgb(300, -5, 0.5) == 0xFF0000, "rgb")
    local panel = screen.define("panel", 0x1A1A1A)
    check(panel == 255 and screen.colour("panel") == 255, "a defined colour: the top place")
    check(screen.define("panel_too", 0x1A1A1A) == 255, "the same RGB shares its place")
    check(screen.define("menu_bg", 0x002040) == 254, "the next one down")
    check(screen.define("panel", 0x333333) == 253, "a name defined again: a place for its new RGB")
    check(not pcall(screen.define, "x", 0x1000000) and not pcall(screen.define, 5, 0), "bad definitions refused")
    check(screen.define("red", 0x123456) == nil and screen.colour("red") == 1, "a built-in name refused")
    check(screen.define("menu_bg", 0x204060) == 254, "a name alone in its place: recoloured there")
    check(screen.undefine("menu_bg") and screen.colours.menu_bg == nil, "undefined")
    check(screen.define("other", 0x445566) == 254, "a place given back: taken again first")
    check(screen.undefine("nothing") == nil, "undefining a name not defined refused")
    screen.colours.mauve = 13
    check(screen.attr("mauve") == 13, "a colour name added")
    screen.colours.mauve = nil

    -- 2. lines on the background (one small pane in a corner)
    check(screen.layout { { kind = "text", x = 180, y = 50, w = 12, h = 10 } }, "a small layout")
    screen.box(10, 5, 20, 8)
    screen.hline(10, 8, 20)               -- a divider: its ends join the sides
    screen.vline(20, 5, 8)                -- and a line across both
    same(at(10, 5) .. at(29, 5) .. at(10, 12) .. at(29, 12), "\xDA\xBF\xC0\xD9", "the corners")
    same(at(10, 8) .. at(29, 8), "\xC3\xB4", "the divider's ends ├ ┤")
    same(at(20, 5) .. at(20, 12) .. at(20, 8), "\xC2\xC1\xC5", "the cross line's ┬ ┴ ┼")
    same(at(15, 5) .. at(10, 7), "\xC4\xB3", "the edges")
    screen.box(40, 5, 10, 5, { style = "double" })
    screen.hline(40, 7, 10, "single")
    same(at(40, 7) .. at(49, 7) .. at(45, 7), "\xC7\xB6\xC4", "single into double: ╟ ╢ ─")
    screen.hline(60, 20, 11)
    screen.vline(65, 18, 5, "double")
    same(at(65, 20) .. at(65, 18) .. at(65, 22), "\xD7\xBA\xBA", "double across single: ╫, ends ║")
    screen.box(80, 20, 10, 10)
    screen.vline(80, 22, 4, "double")     -- ends on the box's side: no ╨ and │ mix
    same(at(80, 25) .. at(80, 22), "\xBA\xBA", "the nearest for a mix: ║")
    screen.box(100, 30, 20, 6, { style = "none", fill = true, bg = "blue", title = "Filled", align = "centre" })
    same(at(100, 30) .. at(106, 30) .. at(107, 30), " \x20F", "a frameless box: filled, its title centred")
    check(not pcall(screen.box, 0, 0, 1, 5), "a 1-wide box refused")
    check(not pcall(screen.hline, 0, 0, 5, "dotted"), "an unknown style refused")
    screen.text(1, 1, "background ┤text├", "yellow")
    same(at(12, 1) .. at(17, 1), "\xB4\xC3", "text on the background")
    local _, a = bg:read(1, 1, 1)
    check(a[1] == 3, "in its colour")
    screen.text(185, 55, "hidden")        -- in the pane: the background skips it
    check(N.md_pane_read(1, 5, 5, nil, nil, 1) == 1 and at(185, 55) == " ", "the background skips a pane's cells")
    h:add(T.md_test_screen_hash())

    -- 3. a framed layout, its frames sharing lines
    local L = {
      { name = "log", x = 0, y = 0, w = 100, h = 60, border = "double", title = "Log" },
      { name = "lua", x = 99, y = 0, w = 93, h = 30, border = "double", title = "Lua",
        source = "lua", align = "right" },
      { name = "status", kind = "text", x = 99, y = 29, w = 93, h = 31, border = "single",
        title = "Status", fg = "bright_white", bg = "blue", title_fg = "yellow" },
    }
    local ok, err = screen.layout(L)
    check(ok, "the framed layout: " .. tostring(err))
    same(at(0, 0) .. at(99, 0) .. at(191, 0), "\xC9\xCB\xBB", "top: ╔ ╦ ╗")
    same(at(99, 29) .. at(191, 29), "\xC7\xB6", "where status meets lua and log: ╟ ╢")
    same(at(99, 59) .. at(0, 59) .. at(191, 59), "\xCF\xC8\xD9", "bottom: ╧ ╚ ┘")
    same(at(99, 10) .. at(99, 40) .. at(150, 29), "\xBA\xB3\xC4",
         "shared lines: the later frame's (║ above, │ below, ─)")
    same(bg:read(2, 0, 5), " Log ", "the log's title, left")
    same(bg:read(185, 0, 5), " Lua ", "the lua's title, right")
    local _, ta = bg:read(102, 29, 1)
    same(bg:read(101, 29, 8), " Status ", "the status title")
    check(ta[1] == 3, "the title in its colour")
    local log_p, lua_p, st = screen.pane("log"), screen.pane("lua"), screen.pane(3)
    check(log_p and lua_p and st == screen.pane("status"), "the panes by name and number")
    check(log_p.x == 1 and log_p.y == 1 and log_p.w == 98 and log_p.h == 58, "the log inside its frame")
    check(st.x == 100 and st.y == 30 and st.w == 91 and st.h == 29, "the status inside its frame")
    local _, sa = st:read(0, 0, 1)
    check(sa[1] == 15 + 256 * 4, "the status pane's colours")
    h:add(T.md_test_screen_hash())

    -- 4. text panes
    st:field(0, "Volume", 100)
    st:field(1, "Voice", "E.PIANO 1")
    settled("fields")
    same(st:read(0, 0, 11), "Volume 100 ", "a field")
    local _, fa = st:read(0, 0, 8)
    check(fa[1] == 8 + 1024 and fa[8] == 15 + 1024, "the label dim, the value in the pane's colour")
    N.md_screen_stats(s, 1)
    st:field(0, "Volume", 100)
    st:field(1, "Voice", "E.PIANO 1")
    T.md_test_screen_run(200, 0)
    N.md_screen_stats(s, 0)
    check(s.cells == 0, ("fields written again unchanged draw nothing (%d cells)"):format(s.cells))
    N.md_screen_stats(s, 1)
    st:field(0, "Volume", 99)
    T.md_test_screen_run(200, 0)
    N.md_screen_stats(s, 0)
    check(s.cells >= 1 and s.cells <= 3, ("a changed field draws its changed cells (%d)"):format(s.cells))
    same(st:read(0, 0, 11), "Volume 99  ", "the old value's digit cleared")
    local after = st:put(0, 3, { "Vol ", "dim", "100", { "yellow", "red" }, "!" })
    check(after == 8, "runs: the column after them")
    local rc, ra = st:read(0, 3, 8)
    same(rc, "Vol 100!", "runs")
    check(nums(ra) == "1032,1032,1032,1032,259,259,259,1039", "runs' colours: " .. nums(ra))
    st:bar(0, 5, 10, 0.55, "green")
    same(st:read(0, 5, 10), "\xDB\xDB\xDB\xDB\xDB\xDD\xB0\xB0\xB0\xB0", "a bar at 0.55: five and a half")
    st:bar(0, 6, 4, 2)
    same(st:read(0, 6, 4), "\xDB\xDB\xDB\xDB", "a bar kept to full")
    st:toggle(0, 7, "MUTE", true)
    local _, ma = st:read(0, 7, 1)
    check(ma[1] == 4 + 256 * 15, "a toggle on: its colours swapped")
    st:put(85, 8, "cut at the edge")
    same(st:read(85, 8, 6), "cut at", "a put cut at the pane's edge")
    same(at(191, 38), "\xB3", "the frame beyond it untouched")
    screen.blit(st, 20, 10, { rows = { { "\xDB\xB1", "\x1E\x0C" }, { "ab", "\x07\x70" } } })
    local pc, pa = st:read(20, 10, 2)
    check(pc == "\xDB\xB1" and nums(pa) == "270,12", "a picture's first row (16 colours): " .. nums(pa))
    pc, pa = st:read(20, 11, 2)
    check(pc == "ab" and nums(pa) == "7,1792", "and its second: " .. nums(pa))
    screen.blit(st, 30, 10, { colours = 256, rows = { { "xy", "\xC4\xEE\x10\x00" } } })
    pc, pa = st:read(30, 10, 2)
    check(pc == "xy" and nums(pa) == ("%d,%d"):format(0xC4 + 256 * 0xEE, 16), "a picture of 256 colours: " .. nums(pa))
    check(not pcall(screen.blit, st, 0, 0, { colours = 256, rows = { { "xy", "\1\2\3" } } }), "its row too short")
    check(not pcall(st.print, st, "x"), "a text pane takes no print")
    h:add(T.md_test_screen_hash())

    -- 5. log panes
    T.md_test_screen_line(3, "00:00:01.00", "lua", "from Lua")
    T.md_test_screen_line(3, "00:00:01.00", "midi", "from MIDI")
    T.md_test_screen_line(3, "00:00:01.00", "lua", "UTF-8 é→♪ 日 \xFF\ttab")   -- (the log's text is UTF-8)
    lua_p:print("printed\nand a second", "bright_green")
    settled("log panes")
    -- a pane's text, its rows with something on them joined by "|"
    local function lines(p)
      local out = {}
      for row = 0, p.h - 1 do
        local t = (p:read(0, row, p.w)):gsub("%s+$", "")
        if t ~= "" then out[#out + 1] = t end
      end
      return table.concat(out, "|")
    end
    local lt, gt = lines(lua_p), lines(log_p)
    check(lt:find("from Lua.*|.*printed|and a second$"), "the lua pane: Lua's line and the printed ones: " .. lt)
    check(lt:find("UTF-8 \x82\x1A\x0D ? ? tab", 1, true), "a log line's UTF-8 as cells: " .. bytes(lt:match("UTF%-8.*") or ""))
    check(not lt:find("MIDI", 1, true), "the lua pane: not MIDI's")
    check(gt:find("from Lua.*|.*from MIDI|") and not gt:find("printed", 1, true),
          "the log pane: both, not the printed ones: " .. gt)
    h:add(T.md_test_screen_hash())
    h:add(T.md_test_screen_pixels())

    -- 6. the hook
    local function header()
      screen.text(120, 59, " hooked ", "bright_red")
    end
    hooks.on("screen.layout", header, "test")
    same(bg:read(120, 59, 8), " hooked ", "a hook added: the background drawn again with it")
    hooks.off("screen.layout", "test")
    same(at(121, 59), "\xC4", "the hook removed: drawn again without it")

    -- 7. pictures (tools/ansi2lua.py's, from SD:/pictures): blitted whole,
    -- from a later row, and cut at a pane's edge
    local pic, perr = screen.picture("SD:/pictures/banner.lua")
    check(pic and pic.w == 80 and pic.h == 8 and #pic.rows == 8 and pic.title == "MiniDexed",
          "a picture loaded: " .. tostring(perr))
    pic = pic or { w = 0, h = 0, rows = {} }
    st:clear()
    screen.blit(st, 2, 1, pic)
    local whole_ok = true
    for i, r in ipairs(pic.rows) do
      local c, a2 = st:read(2, i, 80)
      local want = {}                     -- (a byte a cell: fg | bg << 4)
      for k = 1, #r[2] do local b = r[2]:byte(k); want[k] = b % 16 + 256 * math.floor(b / 16) end
      whole_ok = whole_ok and c == r[1] and nums(a2) == nums(want)
    end
    check(whole_ok, "the picture's cells, every row")
    screen.blit(st, 2, 12, pic, 6)                -- its last three rows
    local c6 = st:read(2, 12, 80)
    check(pic.rows[6] and c6 == pic.rows[6][1] and (st:read(2, 15, 1)) == " ",
          "blitted from row 6: three rows")
    screen.blit(lua_p, 30, 25, pic)               -- 61 columns and 3 rows of it
    local cut = lua_p:read(30, 27, 80)
    check(#cut == 61 and pic.rows[3] and cut == pic.rows[3][1]:sub(1, 61), "cut at the pane's edges")
    same(at(191, 27) .. at(191, 28), "\xBA\xBA", "the frame beside it untouched")
    check(not screen.picture("SD:/pictures/none.lua"), "no picture file: nil")
    check(not pcall(screen.blit, st, 0, 0, { rows = { { "ab" } } }), "a row without attributes refused")
    settled("pictures")
    h:add(T.md_test_screen_hash())
    h:add(T.md_test_screen_pixels())

    -- 8. layouts refused, the old one kept
    local before = T.md_test_screen_hash()
    local function refused(list, want, what)
      local ok2, why = screen.layout(list)
      check(not ok2 and tostring(why):find(want, 1, true), ("%s refused (%s)"):format(what, tostring(why)))
    end
    refused({ { name = "a", x = 0, y = 0, w = 5, h = 5 }, { name = "a", x = 10, y = 0, w = 5, h = 5 } },
            "two panes named a", "two of a name")
    refused({ { x = 0, y = 0, w = 5, h = 5, colour = "red" } }, "colour is not a field", "an unknown field")
    refused({ { x = 0, y = 0, w = 5, h = 5, fg = "mauve" } }, "mauve is not a colour", "an unknown colour")
    refused({ { x = 0, y = 0, w = 2, h = 5, border = "single" } }, "at least 3 x 3", "a frame too small")
    refused({ { x = 0, y = 0, w = 5, h = 5, level = "loud" } }, "level loud", "an unknown level")
    refused({ { x = 0, y = 0, w = 5, h = 5, kind = "picture" } }, "picture is not a kind", "an unknown kind")
    refused({ { name = "a", x = 0, y = 0, w = 10, h = 10 }, { name = "b", x = 5, y = 5, w = 10, h = 10 } },
            "pane 2 (b): overlaps", "overlapping panes (C++)")
    refused({ { x = 190, y = 0, w = 5, h = 5 } }, "off the screen", "a pane off the screen (C++)")
    check(T.md_test_screen_hash() == before and screen.pane("status") == st, "the old layout kept")

    -- the setting: it waits while a layout not the setting's is shown
    check(config.set("screen.panes", { { name = "x", x = 0, y = 0, w = 10, h = 10 } }) == "live"
          and screen.pane("status") == st and not screen.pane("x"), "a setting waits")
    config.set("screen.panes", nil)
    check(screen.layout() == true and screen.pane("log") ~= nil, "the setting's layout again")
    before = T.md_test_screen_hash()
    check(config.set("screen.panes", { { name = "a", x = 0, y = 0, w = 10, h = 10 },
                                       { name = "b", x = 5, y = 5, w = 10, h = 10 } }) == "live",
          "a bad setting taken (and warned of)")
    check(T.md_test_screen_hash() == before, "a bad setting keeps the layout")
    check(config.set("screen.panes", { { name = "top", x = 0, y = 0, w = 192, h = 10, border = "single" },
                                       { name = "rest", x = 0, y = 9, w = 192, h = 51, border = "single" } })
          == "live", "a setting applied at once")
    same(at(0, 9) .. at(191, 9), "\xC3\xB4", "its frames joined")
    check(screen.pane("top") and screen.pane("top").h == 8, "its panes")
    h:add(T.md_test_screen_hash())
    config.set("screen.panes", nil)
    local _, _, aw = screen.area()
    check(#screen.panes == 1 and screen.pane("log").w == aw, "the default again: one log pane, named log, within the margins")
    settled("the default layout")

    -- 9. the places' own colours
    screen.layout({})
    for place = 200, 255 do screen.text(place - 200, 0, "\219", place) end
    local pixels = T.md_test_screen_pixels()
    for i = 1, 40 do screen.define("own" .. i, 0x102030 + i * 0x040404) end
    check(T.md_test_screen_pixels() ~= pixels, "colours defined: their places' cells in them")
    for i = 1, 40 do screen.undefine("own" .. i) end
    check(T.md_test_screen_pixels() == pixels, "undefined: the places' own colours again")

  end)
  check(screen.colours.panel == nil, "screen.reset forgets defined colours")  -- (held's)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
