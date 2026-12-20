-- Test of the keyboard widget (panels.keys, panels.notes) and its source,
-- md_tg_notes (notes/hdmi-menu.md §12.2). Run with the console command
-- "test keys".
--
--   1. The keys laid out: 88 as a piano in 3 rows (the white keys 3 columns
--      each, the black keys over their gaps, a half block after each key);
--      12 in one row, 2 columns a key; 88 in a pane too narrow for the
--      piano: one row, a column a key.
--   2. Their colours from a source the test sets: down, held, sounding
--      after the key came up (by level), on white and black keys; back to
--      not playing; nothing written while nothing changes; a broken source
--      shows the keys as not playing. Bad options refused, numbers out of
--      range clamped. A keys widget whose source is panels.notes: TG 1's
--      key down shown.
--   3. md_tg_notes on TG 1: a key down; held by the sustain pedal; up and
--      sounding or not (as md_tg_voice_info has it); the key, not the note
--      the voice's transpose makes; two TGs merged; no such TG. Leaves the
--      TGs silent.
-- The hash covers each check's name and result, and the cells.

local ffi = require "ffi"
local N = require "native"
local T = N.test
local screen = require "screen"
local panels = require "panels"
local config = require "config"
local midi = require "midi"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do N.md_watchdog_kick() end
end

local IsBlack = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
local function whites_before(n)
  local c = 0
  for k = 21, n - 1 do if not IsBlack[k % 12] then c = c + 1 end end
  return c
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(ok, what)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log("FAILED: " .. what)
    end
  end
  local function same(got, want, what)
    check(got == want, ("%s: %s (want %s)"):format(what, tostring(got), tostring(want)))
  end

  -- 1. laid out
  local s = screen.stats()
  if s.available == 0 then
    log("no screen (screen.enabled false, or no framebuffer)")
    return false
  end
  T.md_test_screen_hold(1)
  T.md_test_screen_clear()
  config.set("screen.margin_x", 0)
  config.set("screen.margin_y", 0)
  local cols, rows = screen.size()
  same(("%dx%d"):format(cols, rows), "192x60", "the screen")
  local state, level, broken = {}, {}, false
  local function src(st, lv)
    if broken then error("broken on purpose") end
    for n, v in pairs(state) do st[n] = v end
    for n, v in pairs(level) do lv[n] = v end
  end
  local ok, err = panels.show { rows = {
    { size = 5, name = "kb", widgets = { panels.keys { rows = 3, source = src } } },
    { size = 4, cols = {
      { size = 30, name = "one", widgets = { panels.keys { rows = 1, first = 60, last = 71, source = src } } },
      { size = 106, name = "narrow", widgets = { panels.keys { source = src } } },
      { name = "rest" } } },
    { name = "below" } } }
  check(ok, "shown: " .. tostring(err))
  local kb = panels.get("kb").text_pane
  local Full, Half = "\219", "\221"
  -- 188 columns inside the padding: 52 white keys of 3, from pane column 17
  local x0 = 1 + 16
  same(kb:read(x0, 2, 156), (Full .. Full .. Half):rep(52), "the white keys, the lowest row")
  same(kb:read(x0 - 1, 2, 1) .. kb:read(x0 + 156, 2, 1), "  ", "nothing either side")
  local top = Full:rep(5) .. Half .. Full:rep(6)       -- A0 A#0 B0| C1 C#1 D1 D#1
  same(kb:read(x0, 0, 12), top, "the upper rows: the black keys over the gaps")
  same(kb:read(x0, 1, 12), top, "both of them")
  same(kb:read(x0 + 141, 0, 15), Full:rep(11) .. Half .. Full:rep(2) .. Half, "the top's end: ... B7| C8|")
  local function fg(pane, col, row)
    local _, a = pane:read(col, row, 1)
    return a[1] % 256, math.floor(a[1] / 256)
  end
  local function white_at(n) return x0 + whites_before(n) * 3 end
  local function black_at(n) return x0 + whites_before(n) * 3 - 1 end
  same(fg(kb, x0, 0), 251, "A0: white")
  same(fg(kb, x0 + 2, 0), 238, "A#0: black")
  same(select(2, fg(kb, x0 + 2, 2)), 234, "the gap: the panel's background")
  local one = panels.get("one").text_pane
  same(one:read(2, 0, 24), (Full .. Half):rep(12), "12 keys in one row, 2 columns each")
  same(fg(one, 2, 0) .. "," .. fg(one, 4, 0), "251,238", "C4 white, C#4 black")
  local narrow = panels.get("narrow").text_pane
  same(narrow:read(8, 0, 88), Full:rep(88), "88 keys in 102 columns: one row, a column each")
  same(narrow:read(8, 1, 88), (" "):rep(88), "the second row not used")
  h:add(T.md_test_screen_hash())

  -- 2. colours
  state = { [60] = 3, [61] = 3, [62] = 2, [66] = 2, [64] = 1, [65] = 1, [108] = 3 }
  level = { [64] = 200, [65] = 30 }
  panels.update(1)
  same(fg(kb, white_at(60), 2), 10, "C4 down: bright green")
  same(fg(kb, white_at(60) + 2, 2), 10, "all its cells")
  same(fg(kb, white_at(60), 0), 10, "and above")
  same(fg(kb, black_at(61), 0), 34, "C#4 down: a darker green")
  same(fg(kb, black_at(61) + 1, 1), 34, "all its cells")
  same(fg(kb, white_at(62), 2), 39, "D4 held")
  same(fg(kb, black_at(66), 0), 25, "F#4 held: a darker blue")
  same(fg(kb, white_at(64), 2), 214, "E4 sounding, loud")
  same(fg(kb, white_at(65), 2), 94, "F4 sounding, quiet")
  same(fg(kb, white_at(108), 2), 10, "C8 down")
  same(fg(one, 2, 0) .. "," .. fg(one, 4, 0), "10,34", "one row: C4, C#4 down")
  same(fg(narrow, 8 + 60 - 21, 0), 10, "a column each: C4 down")
  same(fg(kb, white_at(59), 2), 251, "B3 as it was")
  h:add(T.md_test_screen_hash())
  local puts = 0
  local real = kb.put
  kb.put = function(...) puts = puts + 1; return real(...) end
  panels.update(10)
  same(puts, 0, "nothing changed: nothing written")
  state[60] = nil
  panels.update(1)
  same(puts, 3, "C4 let go: its cells written (a run in each row)")
  kb.put = nil
  state, level = {}, {}
  panels.update(1)
  local _, a = kb:read(x0, 2, 156)
  local all = true
  for i = 1, 156 do if a[i] ~= 251 + 256 * 234 then all = false end end
  check(all, "nothing playing: every white key white")
  same(fg(kb, black_at(61), 0), 238, "C#4 black again")
  state[60] = 3
  broken = true
  panels.update(1)
  same(fg(kb, white_at(60), 2), 251, "a broken source: not playing")
  broken = false
  panels.update(1)
  same(fg(kb, white_at(60), 2), 10, "mended: down")
  check(not pcall(panels.keys, { first = 50, last = 40 }), "first above last refused")
  same(panels.keys({ rows = 0 }).rows, 1, "rows 0: 1")
  same(panels.keys({ rows = 9, first = -5 }).first, 0, "first -5: 0")
  check(not pcall(panels.keys, { source = 42 }), "a source that is not a function refused")
  check(not pcall(panels.keys, { down = "nosuch" }), "a colour that is not one refused")
  local off, on
  for _ = 1, 15 do
    T.md_test_screen_run(200, 0)
    off, on = T.md_test_screen_verify(0), T.md_test_screen_verify(1)
    if off == 0 and on == 0 then break end
  end
  check(off == 0 and on == 0, ("the pixels match the cells (%d, %d wrong)"):format(off, on))
  h:add(T.md_test_screen_hash())

  -- panels.notes as a source: its arrays as md_tg_notes takes them
  ok, err = panels.show { cols = {
    { size = 30, name = "tg1", widgets = { panels.keys { rows = 1, first = 60, last = 71,
                                                         source = panels.notes { tgs = { 1 } } } } },
    { name = "rest" } } }
  check(ok, "panels.notes as a source: shown: " .. tostring(err))
  N.md_tg_keydown(1, 60, 100)
  wait_ms(50)
  panels.update(1)
  local tg1 = panels.get("tg1").text_pane
  same(fg(tg1, 2, 0) .. "," .. fg(tg1, 4, 0), "10,238", "panels.notes as a source: TG 1's C4 down")
  N.md_tg_keyup(1, 60)
  panels.stop()
  config.set("screen.margin_x", nil)
  config.set("screen.margin_y", nil)
  T.md_test_screen_clear()
  screen.reset()
  T.md_test_screen_hold(0)

  -- 3. md_tg_notes
  local st, lv = ffi.new("uint8_t[128]"), ffi.new("uint8_t[128]")
  local function read(tgs)
    ffi.fill(st, 128)
    ffi.fill(lv, 128)
    panels.notes { tgs = tgs } (st, lv)
    local t = {}
    for n = 0, 127 do if st[n] ~= 0 then t[#t + 1] = n .. ":" .. st[n] end end
    return table.concat(t, " ")
  end
  local function quiet(tg)
    N.md_tg_control(tg, midi.Control.sustain, 0)
    N.md_tg_control(tg, midi.Control.panic, 0)
    local limit = N.md_clock_us() + 3000000
    while read { tg } ~= "" and N.md_clock_us() < limit do wait_ms(10) end
  end
  quiet(1)
  quiet(2)
  same(read { 1, 2 }, "", "TGs 1 and 2 silent")
  N.md_tg_keydown(1, 60, 100)
  wait_ms(50)
  same(read { 1 }, "60:3", "a key down")
  check(lv[60] > 0, "its level: " .. lv[60])
  N.md_tg_control(1, midi.Control.sustain, 127)
  N.md_tg_keydown(1, 64, 100)
  wait_ms(30)
  N.md_tg_keyup(1, 64)
  wait_ms(30)
  same(read { 1 }, "60:3 64:2", "a key up, the pedal down: held")
  N.md_tg_control(1, midi.Control.sustain, 0)
  N.md_tg_keyup(1, 60)
  wait_ms(30)
  local list = read { 1 }
  local info, want = ffi.new("md_voice"), {}
  for i = 1, N.md_tg_voices(1) do
    if N.md_tg_voice_info(1, i, info) ~= 0 and info.note >= 0 and info.sounding ~= 0 then
      want[#want + 1] = info.note .. ":1"
    end
  end
  table.sort(want)
  same(list, table.concat(want, " "), "keys up, the pedal up: sounding (as md_tg_voice_info) or nothing")
  quiet(1)
  local voice = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, voice)
  local was = voice[144]
  local t = ffi.new("uint8_t[1]", was + 12)
  N.md_tg_voice_write(1, 144, t, 1)
  wait_ms(10)
  N.md_tg_keydown(1, 67, 100)
  wait_ms(50)
  same(read { 1 }, "67:3", "transposed an octave: the key, not the note")
  N.md_tg_keydown(2, 62, 100)
  wait_ms(50)
  same(read { 1, 2 }, "62:3 67:3", "two TGs merged")
  same(read { 2 }, "62:3", "TG 2 alone")
  same(N.md_tg_notes(0, st, nil) .. "," .. N.md_tg_notes(999, st, nil), "0,0", "no such TG: none")
  check(N.md_tg_notes(1, st, nil) == 1, "no levels (NULL): the notes still read")
  N.md_tg_keyup(1, 67)
  N.md_tg_keyup(2, 62)
  t[0] = was
  N.md_tg_voice_write(1, 144, t, 1)
  quiet(1)
  quiet(2)
  same(read { 1, 2 }, "", "silent again")

  log(("%d checks failed"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
