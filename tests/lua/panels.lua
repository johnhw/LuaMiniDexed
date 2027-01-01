-- Test of the screen's panels and widgets (lua/panels.lua, notes/hdmi.md).
-- Run with the console command "test panels".
--
-- With the log held off the panes:
--   0. The margins (screen.margin_x, _y): the default layout and panels
--      within them, laid out again when they change; then none, for the rest.
--   1. Where panels go: splits by size and weight filling the screen,
--      each part its own cells (no line shared), the rest shared out;
--      splits refused.
--   2. A layout like the user's: frames side by side, titles, panes only where
--      needed (fixed widgets on the background).
--   3. Each widget against sources the test sets: channels and indicators
--      (counts lit for a hold), a VU meter (falling, its peak held), a bar
--      with its value over it, values (a colour table, a rate in frames, a
--      broken source), side by side; a log printed to.
--   4. Unchanged sources draw nothing; screen.redraw keeps everything.
--   5. Refused layouts (too many panes, bad widgets, a widget placed
--      twice) keep the screen; options not known or of the wrong kind
--      refused, numbers out of range clamped; a layout of another's stops
--      the panels.
--   6. Times in ms (every); a NaN count does not keep a square lit; a bar's
--      label not in ASCII; a failing source reported by its panel's
--      number when it has no name.
--   7. A widget too slow time after time is stopped; the others go on.
--   8. A table: headings, a cell drawn only when it changes, colours by
--      value, pages, rows past the count blank, a count that fails; a value
--      formatted only when it changes; paged by hand (panels.page, the
--      action) and held, its range shown, nothing to page when all fit; tables
--      (and a bad range) refused.
--   9. The default dashboard (hdmilayout.lua) whose panels cannot be shown:
--      its load fails, saying why, and nothing of it is left.
--  10. A frame with nothing to change makes little garbage; the updates
--      over StepMs are warned of once a layout.
--  11. A cover whose layout beneath no longer fits (the margins changed):
--      uncovered, the setting's layout, not the cover still.
--  12. What a script's screen.layout handler draws on a frame stays, when
--      the panels are shown as when the background is drawn again, and it
--      finds the new panels.
--  13. A meter's attack and peak_release.
--  14, 15. A bar with no label; squares with two colours.
--  16. A scroller: round and round, with a gap, down, once, to and fro, its pause and speed.
--  17. Large text, imported colour glyphs and highlighting for stage cues.
-- The hash covers selected cells and pixels. Other parts check cells directly.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local screenfont = require "screenfont"
local scripts = require "scripts"
local config = require "config"
local fault = require "fault"
local actions = require "actions"
local sched = require "sched"
local hooks = require "hooks"
local midi = require "midi"
local keycodes = require "keycodes"
local hash = require "tests.hash"
local pump = require "tests.pump"
local screentest = require "tests.screentest"

local M = {}

local bytes = screentest.bytes

function M.run(log)
  if not screentest.available(log) then return false end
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
  local function at(x, y) return (screen.background:read(x, y, 1)) end
  local function settled(what) screentest.settled(check, what) end
  local function refused(tree, want, what)
    local ok, err = panels.show(tree)
    check(not ok and tostring(err):find(want, 1, true), ("%s: %s"):format(what, tostring(err)))
  end

  screentest.held(function()
    local cols, rows = screen.size()
    h:add(("%dx%d cells"):format(cols, rows))

    -- 0. the margins
    config.set("screen.margin_x", 4)
    config.set("screen.margin_y", 2)
    local function box(t) return ("%d,%d,%d,%d"):format(t.x, t.y, t.w, t.h) end
    same(("%d,%d,%d,%d"):format(screen.area()), "4,2,184,56", "the area within the margins")
    screen.layout()
    same(box(screen.pane("log")), "4,2,184,56", "the default layout: within them")
    check(panels.show { name = "all", title = "All" }, "a panel shown")
    same(box(panels.get("all")), "4,2,184,56", "a panel: within them")
    same(screen.background:read(4, 2, 1) .. screen.background:read(3, 2, 1), "\xDA ",
         "its frame's corner, nothing outside")
    config.set("screen.margin_x", 0)
    same(box(panels.get("all")), "0,2,192,56", "margin_x 0: the panels laid out again")
    config.set("screen.margin_y", 0)
    same(box(panels.get("all")), "0,0,192,60", "margin_y 0: the whole screen")
    panels.stop()

    -- 1. where panels go
    local function spans(tree, w, hh)
      local out = {}
      for _, p in ipairs(panels.places(tree, 0, 0, w, hh)) do
        out[#out + 1] = ("%s:%d,%d,%d,%d"):format(p.panel.name or "?", p.x, p.y, p.w, p.h)
      end
      return table.concat(out, " ")
    end
    same(spans({ cols = { { name = "a", size = 30 }, { name = "b" }, { name = "c", weight = 2 }, { name = "d" } } }, 192, 60),
         "a:0,0,30,60 b:30,0,41,60 c:71,0,81,60 d:152,0,40,60",
         "columns: a size, weights, the cells left over to the largest share")
    same(spans({ rows = { { cols = { { name = "a" }, { name = "b" } } }, { name = "log", size = 12 } } }, 192, 60),
         "a:0,0,96,48 b:96,0,96,48 log:0,48,192,12", "rows of columns, tiling the screen")
    same(spans({ name = "all" }, 192, 60), "all:0,0,192,60", "one panel, the whole screen")
    check(not pcall(panels.places, { cols = { { size = 100 }, { size = 100 } } }, 0, 0, 192, 60),
          "fixed sizes that do not fill it refused")
    check(not pcall(panels.places, { cols = { { size = 191 }, {} } }, 0, 0, 192, 60), "a part too small refused")
    check(not pcall(panels.places, { cols = { { weight = 0 } } }, 0, 0, 192, 60), "a weight of 0 refused")
    check(not pcall(panels.places, { rows = {} }, 0, 0, 192, 60), "an empty split refused")

    -- 2. a layout like the user's
    local v = { ch = {}, usb = true, kbd = 0, level = 0, vol = 0.24, cpu = 50, temp = 68 }
    local yes, no = function() return true end, function() return false end
    local tree = { rows = {
      { cols = {
        { size = 30, name = "audio", title = "Audio", widgets = {
          panels.channels(function(c) return v.ch[c] or 0 end, { heading = { "MIDI", "Channels" } }),
          panels.gap(),
          panels.indicators({ { "USB", function() return v.usb end }, { "UART", no },
                              { "KBD", function() return v.kbd end } }, { heading = "Inputs" }),
          panels.gap(),
          panels.vu("L", function() return v.level end),
          panels.gap(),
          panels.bar("Master volume", function() return v.vol end),
          panels.gap(),
          panels.indicators({ { "Reverb", yes }, { "Chorus", no }, { "FX", no },
                              { "EQ", no }, { "Comp.", no }, { "Delay", yes } }, { columns = 3, column_width = 9 }),
        } },
        { rows = {
          { name = "osc", title = "OSC", widgets = { panels.log { heading = "Path            Values" } } },
          { name = "midi", title = "MIDI", widgets = { panels.log { heading = "Event Ch Val  Velocity" } } },
        } },
        { weight = 2, name = "title", border = "double", widgets = {
          panels.gap(2), panels.label("LuaMiniDexed", { align = "centre", fg = "bright_red" }) } },
        { name = "stats", title = "Stats", widgets = {
          panels.row(panels.value("TG", function() return 8 end, { width = 8 }),
                     panels.value("Poly", function() return 16 end)),
          panels.value("CPU", function() return v.cpu end,
                       { label_width = 10, format = "%d%%", colours = { { 70, "green" }, { 85, "yellow" }, { 100, "red" } } }),
          panels.value("Temp", function() return v.temp end, { label_width = 10, format = "%dC" }),
          panels.value("Broken", function() error("no source") end, { label_width = 10 }),
        } },
      } },
      { size = 12, name = "log", title = "System log", align = "left", widgets = { panels.log {} } },
    } }
    local ok, err = panels.show(tree)
    check(ok, "the layout shown: " .. tostring(err))
    check(#screen.panes == 5, ("panes only where needed: %d (want 5)"):format(#screen.panes))
    same(at(29, 0) .. at(30, 0) .. at(29, 47) .. at(0, 48) .. at(191, 48) .. at(71, 0),
         "\xBF\xDA\xD9\xDA\xBF\xC9", "frames side by side, each whole (no joins)")
    same(screen.background:read(12, 0, 5), "Audio", "a title, centred")
    same(screen.background:read(3, 48, 10), "System log", "a title on the left")
    local title = panels.get("title")
    check(title and not title.text_pane and not title.log_pane, "fixed widgets take no pane")
    local tx = title.ix + title.pad + math.floor((title.iw - 2 * title.pad - 12) / 2)
    same(screen.background:read(tx, title.iy + 2, 12), "LuaMiniDexed", "a label on the background, centred")
    local _, ta = screen.background:read(tx, title.iy + 2, 1)
    check(ta[1] == 9 + 256 * 234, "its colours: " .. tostring(ta[1]))
    same(screen.background:read(32, 1, 12), "Path        ", "a log's heading on the background")
    local audio, stats = panels.get("audio"), panels.get("stats")
    local ap, sp = audio.text_pane, stats.text_pane
    check(ap and sp and audio.log_pane == nil, "text panes for panels whose widgets change")
    h:add(T.md_test_screen_hash())
    settled("the layout")

    -- 3. widgets
    local function attrs(pane, col, row, n)
      local _, a = pane:read(col, row, n)
      return table.concat(a, ",")
    end
    local Off, On = 237 + 256 * 234, 10 + 256 * 234
    same(ap:read(1, 0, 16), "123456789ABCDEFG", "the channels' names")
    same(ap:read(18, 0, 4) .. ap:read(18, 1, 8), "MIDIChannels", "their heading, two lines")
    check(attrs(ap, 1, 1, 3) == ("%d,%d,%d"):format(Off, Off, Off), "channels unlit: " .. attrs(ap, 1, 1, 3))
    v.ch[3] = 1
    panels.update(1)
    check(attrs(ap, 3, 1, 1) == tostring(On), "a channel's count changed: lit")
    panels.update(5)
    check(attrs(ap, 3, 1, 1) == tostring(On), "lit for its hold (6 frames)")
    panels.update(1)
    check(attrs(ap, 3, 1, 1) == tostring(Off), "then unlit")
    same(ap:read(1, 3, 25), "USB\254  UART\254 KBD\254  Inputs ", "indicators and their heading")
    check(attrs(ap, 4, 3, 1) == tostring(On) and attrs(ap, 11, 3, 1) == tostring(Off), "USB lit, UART not")
    v.kbd = 1
    panels.update(1)
    check(attrs(ap, 16, 3, 1) == tostring(On), "KBD lit by a count")
    same(ap:read(1, 10, 26), "Reverb\254  Chorus\254  FX   \254  ", "indicators in columns, lined up")
    same(ap:read(1, 11, 16), "EQ    \254  Comp. \254", "their second row")
    check(attrs(ap, 7, 10, 1) == tostring(On) and attrs(ap, 24, 11, 1) == tostring(On), "Reverb and Delay lit")

    -- the VU meter: 25 cells after "L", in pane row 5
    local function vu() local _, a = ap:read(2, 5, 25); return a end
    local a = vu()
    check(a[1] == 22 + 256 * 234 and a[25] == 52 + 256 * 234, "a silent meter: its dim colours")
    v.level = 1
    panels.update(1)
    a = vu()
    check(a[1] == 2 + 256 * 234 and a[20] == 3 + 256 * 234 and a[25] == 9 + 256 * 234, "full scale: its colours")
    -- (the dynamics in dB and seconds: frames at screen.fps, 30 here)
    local fps = config.get("screen.fps")
    check(fps == 30, "screen.fps 30: " .. tostring(fps))
    v.level = 0
    panels.update(18)                             -- 0.6 s at 20 dB/s: -12 dB, 18.75 cells
    a = vu()
    check(a[19] == 3 + 256 * 234 and a[20] == 58 + 256 * 234,
          ("falling 20 dB a second: %d, %d"):format(a[19], a[20]))
    check(a[25] == 9 + 256 * 234 and a[24] == 52 + 256 * 234, "its peak held (1 s)")
    panels.update(24)             -- 1.4 s: the peak falling from 1 s, -8 dB (21 cells)
    a = vu()
    check(a[25] == 52 + 256 * 234 and a[22] == 52 + 256 * 234 and a[21] == 3 + 256 * 234,
          ("then the peak falling 20 dB a second: %d %d %d"):format(a[21], a[22], a[25]))
    panels.update(120)
    a = vu()
    check(a[25] == 52 + 256 * 234 and a[1] == 22 + 256 * 234, "then gone")
    v.level = 10 ^ (-24 / 20)                      -- (-24 dB: half the meter)
    panels.update(1)
    a = vu()
    check(a[12] == 2 + 256 * 234 and a[13] == 2 + 256 * 234 and a[14] == 22 + 256 * 234,
          ("-24 dB, half way (in halves): %s"):format(attrs(ap, 13, 5, 3)))
    same(ap:read(14, 5, 1), "\221", "the half cell")

    -- the bar: "[", 24 cells, "]" in pane row 8
    same(ap:read(1, 7, 13), "Master volume", "the bar's label")
    same(ap:read(1, 8, 26), "[" .. ("\219"):rep(6) .. ("\176"):rep(4) .. "24%" .. ("\176"):rep(11) .. "]",
         "a bar with its value over its middle")
    v.vol = 0.5
    panels.update(2)
    same(ap:read(12, 8, 3), "50%", "its value changed")
    local _, ba = ap:read(12, 8, 3)
    check(ba[1] == 234 + 256 * 15 and ba[2] == 234 + 256 * 15 and ba[3] == 15 + 256 * 234,
          "the value's colours swapped where the bar is full: " .. table.concat(ba, ","))
    same(screen.cells("x") .. table.concat((function()
           local out = {}
           for _, r in ipairs(screen.bar_runs(4, 1, "100%", 15, 0)) do
             if type(r) ~= "table" or getmetatable(r) then out[#out + 1] = screen.cells(r) end
           end
           return out
         end)()), "x100%", "screen.bar_runs: the text when it fits")

    -- values
    same(sp:read(1, 0, 16), "TG 8    Poly 16 ", "values side by side")
    same(sp:read(1, 1, 13), "CPU       50%", "a value, a label column")
    check(attrs(sp, 11, 1, 1) == tostring(2 + 256 * 234), "its colour from the table")
    same(sp:read(1, 3, 13), "Broken    err", "a broken source: err")
    check(attrs(sp, 11, 3, 1) == tostring(9 + 256 * 234), "in red")
    panels.update(5)                              -- (every widget's count from 0)
    v.cpu = 90
    panels.update(2)
    same(sp:read(11, 1, 3), "50%", "a value's rate: every 5 frames")
    panels.update(3)
    same(sp:read(11, 1, 3), "90%", "then shown")
    check(attrs(sp, 11, 1, 1) == tostring(1 + 256 * 234), "red now")

    -- logs
    panels.get("midi"):print("NtOn  1  C#4  67", "green")
    panels.get("osc"):print("/tg/volume/1    99")
    check(not pcall(function() panels.get("stats"):print("x") end), "printing to a panel with no log refused")
    settled("the widgets")                        -- (a log's lines reach its cells in a frame)
    local ml, found = panels.get("midi").log_pane, nil
    for r = 0, ml.h - 1 do
      if ml:read(0, r, 16) == "NtOn  1  C#4  67" then found = r end
    end
    check(found ~= nil, "a line printed to a panel's log")
    h:add(T.md_test_screen_hash())
    h:add(T.md_test_screen_pixels())

    -- 4. unchanged: nothing drawn
    local puts = 0
    local real = sp.put
    sp.put = function(...) puts = puts + 1; return real(...) end
    panels.update(20)
    check(puts == 0, ("unchanged values write nothing (%d writes)"):format(puts))
    sp.put = nil
    local before = T.md_test_screen_hash()
    screen.redraw()
    check(T.md_test_screen_hash() == before, "screen.redraw keeps every cell")

    -- 5. refused; another's layout
    local many = { cols = {} }
    for i = 1, 17 do many.cols[i] = { name = "p" .. i, widgets = { panels.log {} } } end
    refused(many, "17 panes", "too many panes")
    refused({ name = "x", widgets = { 42 } }, "widget 1 is not a widget", "a widget that is not one")
    refused({ widgets = { panels.log {}, panels.gap() } }, "the log is its last", "a widget after a log")
    refused({ name = "x", widget = { panels.gap() } }, "panel x: no option widget", "a panel's field misspelt")
    refused({ name = "x", title = 42 }, "title 42 is not text", "a title that is not one")
    refused({ col = { {}, {} } }, "no option col", "a split's misspelt")
    refused({ cols = { {} }, rows = { {} } }, "cols or rows, not both", "a split both ways")
    check(not pcall(panels.value, "x", 42), "a value with no function refused")
    check(not pcall(panels.vu, "x", function() end, { colours = { { "a" } } }), "a bad colour table refused")
    check(not pcall(panels.value, "x", yes, { colour = 3 }), "an option not known refused")
    check(not pcall(panels.value, "x", yes, { width = "3" }), "an option of the wrong kind refused")
    check(not pcall(panels.indicators, { { "a", yes } }, { width = 9 }), "indicators: width is column_width")
    check(not pcall(panels.indicators, { { "a", yes } }, { char = "ab" })
          and not pcall(panels.indicators, { { "a", yes } }, { char = "" })
          and not pcall(panels.channels, yes, { char = 3 }), "a square's char: one character")
    check(not pcall(panels.picture, { rows = { { "a", "\7" } } }, { colours = {} }),
          "picture: colours is recolour")
    local c = panels.value("x", yes, { width = 0, label_width = -3, every = -1 })
    check(c.width == 1 and c.label_width == 0 and c.every == 0, "numbers out of range clamped")
    check(panels.gap(2.5).rows == 2, "a gap's rows: whole")
    local twice = panels.value("x", yes)
    refused({ cols = { { name = "a", widgets = { twice } }, { name = "b", widgets = { twice } } } },
            "placed twice", "a widget in two panels")
    refused({ name = "a", widgets = { panels.row(twice, panels.gap()), twice } }, "placed twice",
            "a widget in a row and beside it")
    local pic, why = panels.picture("SD:/no/such.lua")
    check(pic == nil and tostring(why):find("such", 1, true), "a picture file not there: nil, why")
    pic, why = panels.picture({ rows = { { 1, 2 } } })
    check(pic == nil and why, "a picture not valid: nil, why")
    check(T.md_test_screen_hash() == before and panels.get("stats") == stats, "the panels kept")
    check(panels.show { cols = { { size = 9, name = "narrow", pad = 9, widgets = { panels.log {} } }, {} } }, "a narrow panel")
    local was = panels.get("narrow").log_pane
    check(was.w == 1 and was.x < 8, "a pad wider than its panel: a column is left")
    check(panels.show { cols = { { size = 9, name = "narrow", widgets = {
      panels.vu("a long label", function() return 1 end),
      panels.bar("a long label", function() return 1 end, { inline = true }) } }, {} } }, "a narrow panel with long labels")
    check(at(7, 1) == " " and at(7, 2) == " ", "a label longer than its panel is cut")
    screen.layout()
    check(panels.get("stats") == nil, "another layout: the panels gone")
    panels.update(10)                             -- (nothing to do, no error)
    h:add(T.md_test_screen_hash())

    -- 6. times in ms; a NaN count; a bar's label; an unnamed panel's reports
    local n, reads = 1, 0
    ok, err = panels.show { cols = { { widgets = {
      panels.indicators({ { "N", function() return n end } }),
      panels.bar("Gain \194\176", function() return 0.5 end),
      panels.value("R", function() reads = reads + 1; return reads end, { every = 100 }),
      panels.value("B", function() error("broken on purpose") end),
      panels.indicators({ { "Heart", yes } }, { char = "\226\153\165" }),       -- (♥)
    } }, { name = "rest" } } }
    check(ok, "a layout of an unnamed panel: " .. tostring(err))
    local up = panels.get("rest") and screen.panes[1]
    if up then
      local heart, ha = up:read(1, 5, 7)
      same(heart, "Heart\3 ", "a heart for the square")
      check(ha[6] == On, "lit as a square is")
      local function lit_n() local _, a2 = up:read(2, 0, 1); return a2[1] == On end
      n = 2
      panels.update(1)
      check(lit_n(), "a count changed: lit")
      n = 0 / 0
      panels.update(10)
      check(not lit_n(), "a NaN count: unlit after the hold")
      same(up:read(1, 1, 6), screen.cells("Gain \194\176"), "a bar's label: its cells, once")
      local r0 = reads
      panels.update(2)
      check(reads == r0, "every 100 ms: not after 67")
      panels.update(1)
      check(reads == r0 + 1, "then after 100")
      check(fault.last and fault.last.where == "panels 1 value", "an unnamed panel's reports: "
            .. tostring(fault.last and fault.last.where))
    end

    -- 7. a widget too slow time after time is stopped; the others go on
    local slow_ms, slow_reads, fast_reads = panels.SlowMs, 0, 0
    panels.SlowMs = 5
    ok, err = panels.show { cols = { { name = "slow", widgets = {
      panels.value("S", function()
        slow_reads = slow_reads + 1
        local t0 = fault.clock()
        while fault.clock() - t0 < 8000 do end          -- (8 ms, over SlowMs)
        return slow_reads
      end, { every = 0 }),
      panels.value("F", function() fast_reads = fast_reads + 1; return fast_reads end,
                   { every = 0 }),
    } } } }
    check(ok, "a layout with a slow widget: " .. tostring(err))
    for _ = 1, fault.SlowTimes + 2 do panels.update(1) end
    local stopped_at = slow_reads
    panels.update(1)
    check(slow_reads == stopped_at and stopped_at <= fault.SlowTimes + 1,
          "a widget too slow SlowTimes times in a row: stopped")
    local f0 = fast_reads
    panels.update(1)
    check(fast_reads > f0, "the widget beside it goes on")
    check(fault.last and tostring(fault.last.error):find("stopped", 1, true) ~= nil,
          "the stop reported")
    -- its panel's title says so; it is tried again, and goes on once it is quick
    local slow_panel = panels.get("slow")
    local function title()
      return (screen.background:read(slow_panel.x, slow_panel.y, slow_panel.w)):find("slow (stopped)", 1, true) ~= nil
    end
    check(title(), "its panel's title says so")
    local reports, retry = fault.problem_count, panels.RetryMs
    panels.update(math.ceil(retry / 33) + 1)
    check(slow_reads == stopped_at + 1 and title(), "tried again, still too slow: stopped")
    check(fault.problem_count == reports, "that is not reported again")
    panels.update(math.ceil(retry / 33) + 1)
    check(slow_reads == stopped_at + 1, "the next try: after twice as long")
    panels.SlowMs = 1000
    panels.update(math.ceil(retry / 33) + 1)
    check(slow_reads == stopped_at + 2 and not title(), "quick enough: the title as it was")
    panels.update(1)
    check(slow_reads == stopped_at + 3, "and it goes on")
    panels.SlowMs = slow_ms

    -- 8. a table: headings, a cell formatted and drawn only when it
    -- changes, its colour by value, rows past the count blank, pages, a
    -- count that fails; tables refused
    local tv = { count = 2, vals = { 5, 6, 7 }, formats = 0, value_formats = 0, fail = false }
    ok, err = panels.show { cols = { { name = "table", widgets = {
      panels.table({
        { heading = "N", fn = function(i) return i end, width = 2, align = "right" },
        { heading = "Name", fn = function(i) return "row" .. i end, width = 6 },
        { heading = "V", fn = function(i) return tv.vals[i] end, width = 3, align = "right",
          format = function(v) tv.formats = tv.formats + 1; return v .. "!" end,
          colours = { { 5, "red" }, { 1e9, "green" } } },
      }, { count = function()
             if tv.fail then error("broken on purpose") end
             return tv.count
           end, lines = 2, page = 100, every = 0 }),
      panels.value("W", function() return tv.vals[3] end, { every = 0,
        format = function(v) tv.value_formats = tv.value_formats + 1; return v .. "?" end }),
    } } } }
    check(ok, "a layout with a table: " .. tostring(err))
    local tp = panels.get("table") and panels.get("table").text_pane
    if tp then
      local function line(r) return (tp:read(1, r, 13)) end
      local function fg(col, r) local _, a = tp:read(col, r, 1); return a[1] % 256 end
      same(line(0), " N Name     V", "a table's headings")
      same(line(1) .. "|" .. line(2), " 1 row1    5!| 2 row2    6!", "its rows")
      check(fg(12, 1) == screen.colour("red") and fg(12, 2) == screen.colour("green"),
            "a cell's colour by its value")
      local f0, v0 = tv.formats, tv.value_formats
      panels.update(1)
      check(tv.formats == f0, "unchanged: nothing formatted")
      check(tv.value_formats == v0 and (tp:read(1, 3, 4)) == "W 7?", "a value unchanged: not formatted")
      tv.vals[3] = 8
      panels.update(1)
      check(tv.value_formats == v0 + 1 and (tp:read(1, 3, 4)) == "W 8?", "a value changed: formatted")
      tv.vals[3] = 7
      tv.vals[1] = 9
      panels.update(1)
      check(tv.formats == f0 + 1 and line(1) == " 1 row1    9!", "a value changed: that cell only")
      tv.count = 3
      panels.update(2)
      same(line(1), " 1 row1    9!", "more rows than fit: the first page for page ms")
      panels.update(1)
      same(line(1) .. "|" .. line(2), " 3 row3    7!|             ", "then the next, a row past "
           .. "the count blank")
      panels.update(3)
      same(line(1), " 1 row1    9!", "then the first again")
      tv.fail = true
      panels.update(1)
      check(line(1) == "er           " and fg(1, 1) == panels.get("table").error,
            "a count that fails: err (cut to the first column), the rest blank")
      tv.fail = false
      panels.update(1)
      same(line(1), " 1 row1    9!", "and back")
    end
    -- paged by hand: at once, held for hold ms, round from either end;
    -- the rows up shown by range
    ok, err = panels.show { cols = { { name = "paged", widgets = {
      panels.table({ { heading = "N", fn = function(i) return i end, width = 2 } },
                   { count = function() return tv.count end, lines = 2, page = 100, hold = 200,
                     range = "%d-%d/%d", every = 0 }),
    } } } }
    check(ok, "a table with a range: " .. tostring(err))
    local pp = panels.get("paged") and panels.get("paged").text_pane
    if pp then
      tv.count = 5
      panels.update(1)
      local function up() return (pp:read(1, 1, 2)) .. (pp:read(1, 2, 2)) end
      local function range() return ((pp:read(0, 0, pp.w)):match("(%S+)%s*$")) end
      same(up() .. " " .. tostring(range()), "1 2  1-2/5", "the first page, its range")
      check(panels.page(1), "paged on")
      panels.update(1)
      same(up() .. " " .. tostring(range()), "3 4  3-4/5", "the next page at once")
      panels.update(4)
      same(up(), "3 4 ", "held: not paged on by itself")
      check(panels.page(-2, "paged"), "paged back two")
      panels.update(1)
      same(up() .. " " .. tostring(range()), "5    5-5/5", "back from the first: the last")
      panels.update(7)                  -- (hold 200 ms: a step of 233)
      panels.update(4)                  -- (then page 100 ms)
      same(up(), "1 2 ", "after hold, paged on by itself again")
      check(actions.run("table_page_down"), "the action table_page_down")
      panels.update(1)
      same(up(), "3 4 ", "the action: paged on")
      pump.press(midi.keys, keycodes.PageUp, 0x01)                -- (left Ctrl)
      panels.update(1)
      same(up(), "1 2 ", "Ctrl+Page Up: paged back")
      local no, why = panels.page(1, "nosuch")
      check(not no and tostring(why):find("no table", 1, true), "no table there: " .. tostring(why))
      check(not panels.page(0.5), "pages not whole: refused")
      tv.count = 2
      panels.update(1)
      same(up() .. tostring(range()), "1 2 N", "all fit: the first rows, no range")
      no, why = panels.page(1)
      check(not no and tostring(why):find("no table to page", 1, true), "all fit: nothing to page")
    end
    local function table_refused(fn, want, what)
      local ok2, e = pcall(fn)
      check(not ok2 and tostring(e):find(want, 1, true), ("%s: %s"):format(what, tostring(e)))
    end
    table_refused(function() return panels.table({}, { count = 1 }) end, "columns", "no columns")
    table_refused(function() return panels.table({ { heading = "x" } }, { count = 1 }) end,
                  "fn", "a column with no fn")
    table_refused(function() return panels.table({ { fn = print } }) end, "count", "no count")
    table_refused(function() return panels.table({ { heading = "x", fn = print } }, { count = 1, range = "%d %d %d %d" }) end,
                  "range", "a range that is not a format of three numbers")
    table_refused(function() return panels.table({ { fn = print } }, { count = 1, range = "%d-%d/%d" }) end,
                  "range", "a range with no headings")
    table_refused(function() return panels.row(panels.table({ { fn = print } }, { count = 1 })) end,
                  "not a widget for a row", "a table of the rows left in a row")
    check(pcall(panels.row, panels.table({ { fn = print } }, { count = 1, lines = 2 })),
          "a table of some lines in a row")
    h:add(T.md_test_screen_hash())
    panels.stop()

    -- 9. the default dashboard (hdmilayout.lua) with its panels not shown
    -- (a screen too small): its load fails, saying why, nothing of it left
    local source = io.open(scripts.LibraryDir .. "/hdmilayout.lua", "rb")
    check(source ~= nil, "hdmilayout.lua in the library")
    if source then
      local show, theme = panels.show, panels.theme()
      panels.show = function() return nil, "panels: too small (a test)" end
      local loaded, why = scripts.load("hdmilayout", source:read("*a"))
      source:close()
      panels.show = show
      check(not loaded and tostring(why):find("too small (a test)", 1, true) ~= nil,
            "a dashboard not shown: its load fails, saying why: " .. tostring(why))
      check(not scripts.is_loaded("hdmilayout") and panels.theme() == theme,
            "a dashboard not shown: nothing of it left")
      scripts.errors.hdmilayout = nil
    end

    -- 10. the frames' garbage, and the warning
    local idle = {}
    for i = 1, 25 do idle[i] = panels.value("v" .. i, function() return i end, { every = 0 }) end
    check(panels.show { name = "idle", widgets = idle }, "25 widgets that do not change")
    local garbage = pump.garbage(function() for _ = 1, 200 do panels.update(1) end end) * 1024 / 200
    check(garbage < 1000, ("a frame's garbage: %d bytes (under 1000)"):format(garbage))

    local step_ms = panels.StepMs
    slow_ms = panels.SlowMs
    panels.StepMs, panels.SlowMs = 1, 1000
    for k = 1, 2 do
      local busy = {}
      for i = 1, 3 do
        busy[i] = panels.value("b", function()
          local t0 = fault.clock()
          while fault.clock() - t0 < 2000 do end
        end, { every = 0 })
      end
      local count = fault.problem_count
      check(panels.show { name = "busy", widgets = busy }, "widgets that take long")
      screentest.until_(function() sched.run() return false end, 400)
      check(fault.problem_count == count + 1,
            ("layout %d: warned of once (%d)"):format(k, fault.problem_count - count))
    end
    panels.StepMs, panels.SlowMs = step_ms, slow_ms

    -- 11. a cover over a layout that no longer fits
    check(panels.show { rows = { { name = "tall", size = 50 }, { name = "low" } } }, "a tall layout")
    config.set("screen.margin_y", 10)
    check(panels.get("tall") ~= nil, "margins it does not fit in: kept")
    local page = panels.overlay()
    check(page:open { name = "cover" }, "a cover")
    local back, whynot = page:close()
    check(back == nil and tostring(whynot):find("cells", 1, true), "uncovered: nil and why: "
          .. tostring(whynot))
    check(not page.is_open and panels.get("cover") == nil and screen.pane("log") ~= nil,
          "the cover gone, the setting's layout shown")
    config.set("screen.margin_y", 0)

    -- 12. a script's drawing on a frame
    local found
    local function drawing()
      found = panels.get("framed")
      screen.text(20, 0, "mine", "yellow")
    end
    hooks.on("screen.layout", drawing, "t_panels")
    ok = panels.show { name = "framed", title = "F" }
    check(ok and found and found == panels.get("framed"), "the handler finds the panels shown")
    same(screen.background:read(19, 0, 6), "\196mine\196", "drawn over the frame when shown")
    local drawn = T.md_test_screen_hash()
    screen.redraw()
    check(T.md_test_screen_hash() == drawn, "the same drawn again")
    hooks.off("screen.layout", drawing)
    same(screen.background:read(19, 0, 6), ("\196"):rep(6), "gone with its handler")

    -- 13. a meter's attack and its peak's fall: 22 cells of 2 dB
    local level = 0
    ok, err = panels.show { cols = { { size = 27, name = "vu", widgets = {
      panels.vu("A", function() return level end,
                { range = 44, attack = 100, hold = 100, peak_release = 80,
                  colours = { { 1, "green" } }, dim = { 22 } }) } }, { name = "rest" } } }
    check(ok, "a meter: " .. tostring(err))
    local mp = panels.get("vu").text_pane
    local function lit(what, want)                -- (the cells lit, 1 on)
      local _, c = mp:read(2, 0, 22)
      local cells = {}
      for i, x in ipairs(c) do if x % 256 == 2 then cells[#cells + 1] = i end end
      local got = ("%d to %d, %d"):format(cells[1] or 0, cells[#cells - 1] or 0, cells[#cells] or 0)
      check(got == want, ("%s: %s (want %s)"):format(what, got, want))
    end
    level = 1
    panels.update(3)                              -- (100 ms: 63% of the way, 28 dB)
    lit("attack 100, after 100 ms: its peak at once", "1 to 14, 22")
    level = 0
    panels.update(3)                              -- (2 dB down; the peak held)
    lit("falling, the peak held", "1 to 13, 22")
    panels.update(3)                              -- (the peak 8 dB down, the level 2)
    lit("the peak falling 80 dB a second", "1 to 12, 18")

    -- 14. a bar with no label, and colours a function gives (fg_fn)
    local st = { v = 0.5, text = "SAVING", fg = 11 }
    ok, err = panels.show { cols = { { size = 30, name = "state", widgets = {
      panels.bar("", function() return st.v end, { inline = true, every = 0,
        format = function() return st.text end, fg_fn = function() return st.fg end }),
      panels.value("", function() return "file" end, { label_width = 0, every = 0,
        fg_fn = function() return st.fg end }) } }, { name = "rest" } } }
    check(ok, "a bar alone: " .. tostring(err))
    panels.update(1)
    local bp = panels.get("state").text_pane
    local function colour(col, row)
      local _, c = bp:read(col, row, 1)
      return c[1] % 256
    end
    local text = bp:read(1, 0, 26)
    check(text:sub(1, 1) == "[" and text:sub(-1) == "]" and text:find("SAVING", 1, true),
          "the bar from edge to edge, its text: " .. bytes(text))
    check(colour(2, 0) == 11 and colour(25, 0) == 237, "in its colour, the rest in the panel's off")
    check(colour(1, 1) == 11, "a value in its colour")
    st.fg = nil
    panels.update(1)
    check(colour(2, 0) == 15 and colour(25, 0) == 15 and colour(1, 1) == 15, "nil: the panel's")
    st.fg = panels.named("t_none", 12)
    panels.update(1)
    check(colour(2, 0) == 12 and colour(1, 1) == 12, "a colour by a theme's name")
    st.text = "ready"
    panels.update(1)
    check(bp:read(1, 0, 26):find("ready", 1, true), "the text changed alone")

    -- 15. squares with two colours: a thing there, and in use
    local there, count, asked = false, 0, 0
    ok, err = panels.show { cols = { { size = 30, name = "use", widgets = {
      panels.indicators({ { "A", function() asked = asked + 1 return there end,
                            function() return count end },
                          { "B", function() return true end } },
                        { on = 214, there_every = 500, hold = 200 }) } }, { name = "rest" } } }
    check(ok, "squares with a busy: " .. tostring(err))
    local up = panels.get("use").text_pane
    local function square(col)
      local _, c = up:read(col, 0, 1)
      return c[1] % 256
    end
    panels.update(30)
    check(square(2) == 237 and square(5) == 214, "not there: unlit; one with no busy: on")
    count = count + 1
    panels.update(1)
    check(square(2) == 237, "in use, not there: unlit")
    there = true
    panels.update(30)
    check(square(2) == 214, "there: on")
    asked = 0
    panels.update(30)                             -- (1 s)
    check(asked >= 1 and asked <= 3, ("there asked every 500 ms: %d times in a second"):format(asked))
    count = count + 1
    panels.update(1)
    check(square(2) == 10 and square(5) == 214, "in use: the active colour")
    panels.update(8)                              -- (267 ms)
    check(square(2) == 214, "then on again")
    there = false
    panels.update(30)
    check(square(2) == 237, "gone: unlit")

    -- 15a. a script's own: in its place, and nothing outside it
    local n, given, drawn = 0, 0, 0
    local mine = panels.widget {
      name = "mine", rows = 2, width = 4, every = 100,
      draw = function(s)
        drawn = drawn + 1
        s:put(-2, 0, "abcdefgh") s:put(0, -1, "no") s:put(0, 2, "no") s:put(4, 0, "no") s:put(1, 1, "xyz", 214)
        check(s.width == 4 and s.rows == 2 and s.on ~= nil, "its place is told")
      end,
      update = function(s, ms) n, given = n + 1, ms s:put(0, 1, tostring(n % 10)) end,
    }
    ok, err = panels.show { cols = { { size = 12, name = "own", widgets = {
      panels.label("over"), panels.row(mine, panels.label("side")), panels.label("under") } }, { name = "rest" } } }
    check(ok and drawn == 1, "a widget of a script's own: " .. tostring(err))
    local own = panels.get("own").text_pane
    same(own:read(1, 0, 8), "over    ", "over it")
    same(own:read(1, 1, 8), "cdefside", "cut at its edges")
    same(own:read(1, 2, 4), "1xyz", "its second row, updated at once")
    same(own:read(1, 3, 8), "under   ", "under it")
    local _, colours = own:read(2, 2, 1)
    check(colours[1] % 256 == 214, "in its colour")
    for _ = 1, 30 do panels.update(1) end
    check(n >= 7 and n <= 11 and given >= 100, ("every 100 ms: %d in a second"):format(n))
    check(not pcall(panels.widget, {}) and not pcall(panels.widget, { draw = 1 }), "a widget that is none: refused")

    -- 16. a picture scrolled: 5 rows (a, bb, c, d, e) through 3
    local letters = {}
    for i, t in ipairs { "a", "bb", "c", "d", "e" } do letters[i] = { t, ("\7"):rep(#t) } end
    local frame = 1000 / 30                       -- (panels.update's: a row a frame at speed 30)
    local function scroller(o)
      o.rows, o.speed = 3, o.speed or 30
      local w2 = panels.scroller({ rows = letters }, o)
      ok, err = panels.show { cols = { { name = "scroll", widgets = { w2, panels.label("under") } },
                                       { name = "rest" } } }
      check(ok, "a scroller laid out: " .. tostring(err))
      local pane = panels.get("scroll").text_pane
      -- what each of n frames shows, its rows side by side ("." a blank one)
      return w2, function(frames)
        local out = {}
        for i = 1, frames do
          if i > 1 then panels.update(1) end
          local t = ""
          for y = 0, 2 do t = t .. (pane:read(1, y, 2):gsub("%s+$", ""):gsub("^$", ".")) end
          out[i] = t
        end
        return table.concat(out, " ")
      end, pane
    end
    local w2, seen, pane = scroller {}
    same(seen(7), "abbc bbcd cde dea eabb abbc bbcd", "a scroller: round and round")
    same(pane:read(1, 3, 5), "under", "the widget under it stays")
    _, seen = scroller { gap = 2 }
    same(seen(8), "abbc bbcd cde de. e.. ..a .abb abbc", "with a gap")
    _, seen = scroller { speed = -30 }
    same(seen(4), "abbc eabb dea cde", "down")
    _, seen = scroller { loop = false }
    same(seen(5), "abbc bbcd cde cde cde", "once")
    _, seen = scroller { loop = false, speed = -30 }
    same(seen(5), "cde bbcd abbc abbc abbc", "once, down")
    _, seen = scroller { loop = "bounce" }
    same(seen(7), "abbc bbcd cde bbcd abbc bbcd cde", "to its end and back")
    _, seen = scroller { loop = "bounce", pause = frame }
    same(seen(7), "abbc abbc bbcd cde cde bbcd abbc", "to and fro with a pause at each end")
    w2, seen = scroller { gap = 1 }
    w2.speed = 6000                               -- (200 rows a frame, of 6)
    same(seen(3), "abbc cde e.a", "far past the end in a frame")
    _, seen = scroller { pause = 2 * frame }
    same(seen(10), "abbc abbc abbc bbcd cde dea eabb abbc abbc abbc", "a pause at the start and each round")
    w2, seen = scroller { speed = 15 }
    same(seen(5), "abbc abbc bbcd bbcd cde", "its speed: a row in two frames")
    w2.speed = 60
    same(seen(3), "cde eabb bbcd", "changed as it runs: two rows a frame")
    check(panels.set_theme(panels.theme()), "the panels laid out again")
    panels.set_theme(nil)
    check(w2.pos > 0, "its place kept through a relayout")
    check(not pcall(panels.scroller, { rows = letters }) and not pcall(panels.scroller,
          { rows = letters }, { rows = 3, loop = "twice" }), "no rows, or a loop not known: refused")
    pic, why = panels.scroller("SD:/no/such.lua", { rows = 3 })
    check(pic == nil and tostring(why):find("such", 1, true), "a scroller's file not there: nil, why")

    -- 17. Large text, an imported colour glyph, and two ways to highlight a badge.
    for _, style in ipairs {
      { "compact", 5, 6 }, { "block", 9, 7 }, { "wide", 11, 5 },
      { "tall", 5, 9 }, { "outline", 10, 9 }, { "shadow", 8, 8 },
      { "round", 7, 7 }, { "slab", 9, 8 }, { "italic", 7, 7 },
      { "meter", 6, 5 }, { "inline", 9, 8 }, { "signal", 8, 7 },
    } do
      local name = style[1]
      local font = assert(screenfont.load(name))
      local rendered = assert(screenfont.render(font, "A", { fg = "bright_cyan" }))
      same(rendered.w .. "x" .. rendered.h, style[2] .. "x" .. style[3], name .. " size")
      local function ink(picture)
        local parts = {}
        for i, row in ipairs(picture.rows) do parts[i] = row[1] end
        return table.concat(parts)
      end
      check(ink(rendered):find("[^ ]") ~= nil, name .. " has ink")
      local lower = assert(screenfont.render(font, "a"))
      check(ink(lower) ~= ink(rendered), name .. " draws lowercase distinctly")
      check(rendered.tiles and table.concat(rendered.tiles):find("[^%z]"),
            name .. " has fine tiles on its diagonal strokes")
      for byte = 33, 126 do
        check(font.glyphs[string.char(byte)] ~= nil, name .. " covers printable ASCII " .. byte)
      end
      local word = assert(screenfont.render(font, "LuaMiniDexed"))
      local wide = assert(screenfont.render(font, "MMMMMMMMMMMM"))
      check(word.w < wide.w and word.w < 168, name .. " spaces each letter by its width")
      local digit_width = assert(screenfont.render(font, "0")).w
      for n = 1, 9 do
        check(screenfont.render(font, n).w == digit_width, name .. " has equal-width numerals")
      end
      T.md_test_screen_run(1, 0)     -- let the watchdog see progress in QEMU
    end
    local shadow = assert(screenfont.load("shadow"))
    local natural = assert(screenfont.render(shadow, "X"))
    local tinted = assert(screenfont.render(shadow, "X", { fg = 2 }))
    local colours = {}
    for i, line in ipairs(natural.rows) do
      for j = 1, #line[2], 2 do
        colours[line[2]:byte(j)] = true
        check(tinted.rows[i][2]:byte(j) == 2, "the shadow font takes a tint")
      end
    end
    check(colours[3] and colours[11] and colours[15], "the shadow font has three default colours")
    local path = "SD:/test/panels-font.lua"
    local f = assert(io.open(path, "wb"))
    f:write([=[return { height = 2, space = 1, gap = 1, glyphs = {
      A = { { "\xDB#", "\x2C\x8F" }, "ab" }, ["?"] = { "+-" },
    } }]=])
    f:close()
    local imported = assert(screenfont.load(path))
    os.remove(path)
    local art = assert(screenfont.render(imported, "az", { bg = 4 }))
    check(not art.tiles, "imported fonts use their original CP437 cells")
    same(art.rows[1][1], "\xDB# +-", "uppercase fallback and missing glyph")
    same(art.rows[1][2], "\12\2\15\4" .. ("\7\4"):rep(3),
         "an imported colour, a black background and an ignored ANSI blink bit")
    art = assert(screenfont.render(imported, "AAA", { width = 4, align = "right" }))
    same(art.rows[2][1], "  ab", "whole glyph clipping and right alignment")
    art = assert(screenfont.render(imported, "AAAA", { width = 9, more = "A" }))
    check(art.cut and art.w == 9, "a text that is cut says so")
    check(not screenfont.render(imported, "AA", { width = 5 }).cut, "one that fits does not")
    check(not panels.big_text("A", { font = "unknown" }), "unknown font refused")
    -- (the card's own, by name, after the bundled ones, each of which there is)
    for _, n in ipairs(screenfont.Bundled) do check(screenfont.load(n), "bundled: " .. n) end
    same(table.concat(screenfont.list(), " "), table.concat(screenfont.Bundled, " "), "no fonts folder")
    local lfs = require "lfs"
    lfs.mkdirs "SD:/fonts"
    for file, text in pairs { ["My Own.lua"] = "return { height = 1, space = 1, gap = 0, glyphs = { A = { 'AB' } } }",
                              ["block.lua"] = "return {}", ["notes.txt"] = "", ["bad.LUA"] = "return { height = 0 }" } do
      local own = assert(io.open("SD:/fonts/" .. file, "wb"))
      own:write(text)
      own:close()
    end
    same(table.concat(screenfont.list(), " ", #screenfont.Bundled + 1), "bad My Own", "those of the card after them")
    check(assert(screenfont.render(assert(screenfont.load("My Own")), "A")).w == 2, "one by its name")
    check(not screenfont.load("bad"), "a damaged one refused")
    check(assert(screenfont.load("block")).height > 1, "a bundled name stays the bundled one")
    check(not panels.big_text("A", { font = "compact", smaller = { "tall" } }), "smaller: a higher font refused")
    local name = ""
    ok, err = panels.show { name = "long", pad = 0, widgets = {
      assert(panels.big_text(function() return name end, { font = "block", smaller = { "compact" }, every = 0 })),
      panels.row(panels.label("A name of many letters", { width = 12 }), panels.label("Short", { width = 4 })) } }
    check(ok, "a long name: " .. tostring(err))
    local function drawn(text, font, o)
      name = text
      panels.update(1)
      local want = assert(screenfont.render(screenfont.load(font), text, o))
      local pane, first = screen.pane("long.widgets"), math.floor((7 - want.h) / 2)
      for k = 1, want.h do
        if (pane:read(0, first + k - 1, want.w)) ~= want.rows[k][1] then return false end
      end
      return true
    end
    local cols = panels.get("long").iw
    check(drawn("SHORT", "block"), "large text that fits: its font")
    local n = 1
    while not screenfont.render(screenfont.load("block"), ("N"):rep(n), { width = cols }).cut do n = n + 1 end
    check(drawn(("N"):rep(n), "compact"), "that does not fit: the smaller font")
    check(drawn(("N"):rep(60), "compact", { width = cols, more = ".." }), "nor in that: cut, with dots")
    local pane = screen.pane("long.widgets")
    same(pane:read(0, 7, 12), "A name of m\175", "a label that is cut: marked")
    local row = (pane:read(0, 7, 30))
    check(row:find("Shor", 1, true) and not row:find("Sho\175", 1, true), "a narrow one: not")

    do
      local ok, opened = hooks.as("tile-probe", screen.layout, {
        { name = "tile-probe", kind = "text", x = 0, y = 0, w = 20, h = 10 },
      })
      check(ok and opened, "show a text pane for fine tiles")
      local region = screen.pane("tile-probe")
      local sample = screenfont.render(screenfont.load("round"), "N", { fg = 15, bg = 4 })
      local function codes()
        local cells = ffi.new("uint16_t[?]", sample.w)
        N.md_pane_read_codes(region.index, 0, 3, cells, nil, sample.w)
        return ffi.string(cells, 2 * sample.w)
      end
      screen.blit(region, 0, 0, { rows = sample.rows, colours = sample.colours })
      local coarse = T.md_test_screen_pixels()
      screen.blit(region, 0, 0, sample)
      local fine = codes()
      local readback = region:read(0, 3, sample.w)
      check(T.md_test_screen_pixels() ~= coarse, "the fine tiles give different pixels")
      same(readback, sample.rows[4][1], "the pane reads back the CP437 approximation")

      local cover = panels.overlay()
      check(cover:open { name = "font_cover" }, "cover the pane containing fine tiles")
      same(region:read(0, 3, sample.w), readback, "fine tiles read back under an overlay")
      check(cover:close(), "reveal the pane containing fine tiles")
      same(codes(), fine, "the overlay restores the exact tiles")
      region:put(0, 3, (" "):rep(sample.w))
      check(codes() ~= fine, "ordinary text replaces fine tiles")
      hooks.release("tile-probe")
    end

    local active, text = false, "AA"
    local function on() return active end
    check(panels.show {
      name = "stage_test", pad = 0, fg = 7, bg = 0, widgets = {
        panels.row(
          assert(panels.big_text(function() return text end, {
            font = imported, width = 5, every = 0, highlight = { when = on, fg = 1, bg = 6 },
          })),
          panels.indicator("RUN", on, {
            width = 5, off_text = "STOP", fg = 0, bg = 2, off_fg = 7, every = 0,
            highlight = { fg = 6, bg = 1, period = 600 },
          })
        ),
        assert(panels.indicator("?", on, {
          font = imported, width = 2, off_text = "A", off_fg = 7, fg = 0, bg = 2, every = 0,
        })),
      },
    }, "show large text and indicator together")
    local function spot(x, y, chars, attr, what)
      local pane = screen.pane("stage_test.widgets")
      local got, colours = pane:read(x, y, #chars)
      same(got, chars, what)
      check(colours[1] == attr, what .. " colour")
    end
    spot(0, 0, "\xDB# \xDB#", 12 + 2 * 256, "imported text on screen")
    spot(5, 0, "STOP ", 7, "stopped badge")
    spot(0, 3, "ab", 7, "large badge draws all rows when off")
    active = true
    panels.update(1)
    spot(0, 0, "\xDB# \xDB#", 1 + 2 * 256, "steady highlight")
    spot(5, 0, " RUN ", 6 + 256, "flash starts highlighted")
    spot(0, 2, "+-", 2 * 256, "large badge switches label and colour")
    spot(0, 3, "  ", 2 * 256, "large badge clears the previous label's bottom row")
    panels.update(10)
    spot(5, 0, " RUN ", 2 * 256, "flash returns to the normal lit colour")
    text = "A"
    panels.update(10)
    spot(0, 1, "ab   ", 1 + 6 * 256, "shorter text clears the old glyph and updates its background")
    spot(5, 0, " RUN ", 6 + 256, "flash repeats")
    active = false
    panels.update(1)
    spot(0, 0, "\xDB#   ", 12 + 2 * 256, "original font colours restored")
    active = true
    panels.update(1)
    spot(5, 0, " RUN ", 6 + 256, "flash restarts on the next cue")

    local example = assert(io.open("SD:/examples/hdmistage.lua", "rb"))
    local stage = example:read("*a")
    example:close()
    check(scripts.load("hdmistage-test", stage), "stage example loads")
    local menu = require "menu"
    menu.go("/Stage Fonts/Name")
    for _ = 1, #screenfont.list() do menu.event("up") end        -- (it stops at the last)
    check(table.concat({ menu.shown_text() }, "|"):find("My Own", 1, true), "a font of the card's chosen")
    panels.update(0)
    check(screen.pane("beat.widgets") ~= nil, "... and the stage is there")
    os.remove "SD:/fonts/bad.LUA" os.remove "SD:/fonts/My Own.lua" os.remove "SD:/fonts/block.lua" os.remove "SD:/fonts/notes.txt"
    lfs.rmdir "SD:/fonts"
    check(screen.pane("beat.widgets") ~= nil, "stage BPM panel present")
    check(scripts.unload("hdmistage-test"), "stage example unloads")
    check(screen.pane("stage_test.widgets") ~= nil, "previous layout restored")
  end)
  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
