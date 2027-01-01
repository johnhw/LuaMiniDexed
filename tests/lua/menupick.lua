-- Test of choosing by name, typing names, detents and key repeat on the
-- menus shown on the screen (lua/menukeys.lua, menuview.lua; notes/hdmi.md).
-- Run with the console command "test menupick".
--
--   1. A long choice (Channel): Enter opens its list; typing narrows it,
--      Enter sets the value, Esc closes it.
--   2. Ctrl+F in a list: the items that hold the text, Enter highlights one;
--      no match: "(none)", Enter does nothing. The other menus' items, and the
--      settings that only the file has (menu/find.lua).
--   3. Ctrl+F on a voice: the bank's voices, one chosen, undone as one step;
--      on a bank: the banks.
--   4. A voice name typed: overwritten at the cursor, Backspace, Delete,
--      Home, End; written at once and undone as one step. A new
--      performance's name typed (not saved).
--   5. Detent marks on a bar of a few steps (screen.bar_runs).
--   6. A held arrow repeats (pckeyboard.lua) after a wait, and stops when
--      released; → in a list opens once (it does not repeat).
-- The hash covers each check's name and result.

local screen = require "screen"
local panels = require "panels"
local menu = require "menu"
local view = require "menuview"
local keys = require "menukeys"
local pckeyboard = require "pckeyboard"
local sched = require "sched"
local S = require "synth"
local keycodes = require "keycodes"
local pump = require "tests.pump"
local screentest = require "tests.screentest"

local M = {}

local K = keycodes
local Right, Left, Down = K.Right, K.Left, K.Down
local Enter, Esc, Backspace = K.Enter, K.Escape, K.Backspace
local Home, Delete, End = K.Home, K.Delete, K.End
local F, Z = K.letter "F", K.letter "Z"

-- (an undo of a checkpoint loads it as a performance: done in ticks)
local settle = pump.settle

function M.run(log)
  if not screentest.available(log) then return false end
  local check = require("tests.check").new(log)
  local saved = {}
  for _, k in ipairs { "channel", "bank", "voice" } do saved[k] = S.get(1, k) end
  local saved_name = S.voice_name(1)
  local function key(code, mods) return keys.key(code, mods or 0) end
  local function typed(text) screentest.typed(key, text) end
  local function drawn(text)
    panels.update(1)
    local pane = panels.get("menu").text_pane
    local _, rows = screen.size()
    for r = 0, rows - 3 do
      if (pane:read(1, r, 38)):find(text, 1, true) then return true end
    end
    return false
  end

  -- (a loaded host's QEMU can take over panels.SlowMs a draw: not stopped)
  local slow_ms = panels.SlowMs
  panels.SlowMs = 1000
  screentest.held(function()
    local ok, err = panels.show { cols = {
      { size = 40, name = "menu", widgets = { panels.menu() } }, { name = "rest" } } }
    check("shown", ok, true)
    if not ok then log(tostring(err)) end
    menu.event("home")

    -- 1. a long choice
    S.set(1, "channel", 1)
    menu.go("/TG1/Channel")
    local e = menu.value()
    check("channel: a long choice", e and e.kind == "names" and #e.names, 18)
    key(Enter)
    local pk = view.picker
    check("enter: its list", pk ~= nil and not pk.search, true)
    check("the names", pk and #pk.names, 18)
    check("the one now", pk and pk.names[pk.current], "1")
    check("drawn", drawn("\26" .. "1"), true)
    typed("om")
    check("narrowed", pk and #pk.matches, 1)
    key(Enter)
    check("enter: set", menu.value() and menu.value().text, "Omni")
    check("and closed", view.picker, nil)
    key(Enter); key(Esc)
    check("esc: closed", view.picker, nil)
    check("esc: the value kept", menu.value() and menu.value().text, "Omni")
    key(Esc)

    -- 2. search in a list
    menu.go("/TG1/Cutoff")
    menu.event("back")
    check("ctrl+f: used", key(F, K.Ctrl), true)
    pk = view.picker
    check("ctrl+f: a search", pk and pk.search, true)
    check("the items", pk and pk.names[pk.current], "Cutoff")
    typed("reso")
    check("this list's first", pk and pk.names[pk.matches[1]]:match("^%w+"), "Resonance")
    check("drawn: find", drawn("Find"), true)
    key(Enter)
    check("enter: highlighted", menu.current().name, "Resonance")
    check("still the list", menu.path(), "/TG1")
    key(F, K.Ctrl)
    typed("zzz")
    check("no match", #view.picker.matches, 0)
    check("drawn: none", drawn("(none)"), true)
    key(Enter)
    check("enter: nothing", view.picker ~= nil, true)
    key(Backspace); key(Backspace); key(Backspace)
    check("backspace: all again", #view.picker.matches, #view.picker.names)
    key(Down); key(Esc)
    check("esc: the highlight kept", menu.current().name, "Resonance")
    -- (every other menu, by words in any order: highlighted there, and nothing opened or set off)
    local all = 0
    for _, want in ipairs { { "reverb level", "Level" }, { "perf overwr", "Overwrite" }, { "blank", "Blank After" },
                            { "cutoff", "Cutoff" } } do
      key(F, K.Ctrl) typed(want[1])
      all = #view.picker.names
      check(want[1] .. ": found", all > 0, true)
      key(Enter)
      local it, open = menu.current()
      check(want[1], it.name, want[2])
      check(want[1] .. ": not opened", open, false)
    end
    -- (an operator's menus are one table: the item of the one that is open)
    menu.go("/TG1/Edit Voice/OP3")
    key(F, K.Ctrl) typed("coarse") key(Enter)
    check("the operator that is open", menu.path(), "/TG1/Edit Voice/OP3")
    -- (a setting that no menu has: its value and where it is; a password, not)
    menu.event("home")
    for _, want in ipairs { { "engine.oversampling", false }, { "ftp_password", "(not shown)" } } do
      key(F, K.Ctrl) typed(want[1]) key(Enter)
      local path, value, where = menu.message_text()
      check("of the file: " .. want[1], path and path:find(want[1], 1, true) ~= nil and where, "(minidexed.lua)")
      check("its value", value, want[2] or tostring(require("config").get(want[1])))
      menu.dismiss()
    end
    menu.go("/TG1/Resonance") menu.event("back")

    -- 3. a voice, a bank
    S.set(1, "voice", 1)
    menu.go("/TG1/Voice")
    key(F, K.Ctrl)
    pk = view.picker
    check("voices: the bank's", pk and #pk.names, 32)
    typed("005")
    check("voice 5 found", pk and pk.matches[pk.at], 5)
    local undos = menu.undo_count()
    key(Enter)
    check("chosen", S.get(1, "voice"), 5)
    check("one step to undo", menu.undo_count(), undos + 1)
    menu.undo()
    check("undo: applied", settle(), true)
    check("undone", S.get(1, "voice"), 1)
    key(Esc)
    menu.go("/TG1/Bank")
    key(F, K.Ctrl)
    pk = view.picker
    check("banks: some", pk ~= nil and #pk.names > 0, true)
    check("banks: the one now", pk and pk.current > 0, true)
    key(Esc); key(Esc)

    -- 4. names
    S.set_voice_name(1, "ABCDEFGHIJ")
    menu.go("/TG1/Edit Voice/Name")
    local t = menu.text()
    check("a name typed", t and t.text, "ABCDEFGHIJ")
    undos = menu.undo_count()
    typed("Zq")
    check("typed over", S.voice_name(1), "ZqCDEFGHIJ")
    check("the cursor", menu.text().position, 2)
    check("drawn", drawn("ZqCDEFGHIJ"), true)
    key(Backspace)
    check("backspace", S.voice_name(1), "ZCDEFGHIJ ")
    check("backspace: the cursor", menu.text().position, 1)
    key(Delete)
    check("delete", S.voice_name(1), "ZDEFGHIJ  ")
    key(End)
    check("end", menu.text().position, 8)
    key(Home)
    check("home", menu.text().position, 0)
    key(Left)
    check("left: held at 0", menu.text().position, 0)
    check("one step to undo", menu.undo_count(), undos + 1)
    menu.undo()
    check("undone", S.voice_name(1), "ABCDEFGHIJ")
    menu.redo()
    check("redone", S.voice_name(1), "ZDEFGHIJ  ")
    menu.go("/TG1/Edit Voice/Name")
    check("a note key types", key(Z), true)
    key(Esc)
    S.set_voice_name(1, saved_name)
    menu.go("/Performance/Save/New")
    t = menu.text()
    check("a performance's name", t ~= nil, true)
    typed("x")
    check("typed", menu.text() and menu.text().text:sub(1, 1), "x")
    key(Esc)
    check("esc: back", menu.text(), nil)

    -- 5. detents
    local function bar(width, steps)
      local out = {}
      local runs = screen.bar_runs(width, 0, "", 1, 2, 0, 3, steps)
      for i = 1, #runs, 2 do out[#out + 1] = screen.cells(runs[i]) end
      local _, n = table.concat(out):gsub("\250", "")
      return n
    end
    check("5 steps: 3 marks", bar(20, 5), 3)
    check("no room: none", bar(6, 5), 0)
    check("no steps: none", bar(20, nil), 0)

    -- 6. repeat
    check("arrows repeat", keys.repeats(Down), true)
    check("letters do not", keys.repeats(Z), false)
    check("in a list, right does not", keys.repeats(Right), false)
    menu.go("/TG1/Cutoff")
    check("on a value, right does", keys.repeats(Right), true)
    menu.event("back")
    local notes = 0
    local kbd = pckeyboard.new(function() notes = notes + 1 end)
    -- the task a key held made last: the wait before it repeats, then the
    -- repeats (sched.lua's tasks)
    local function newest()
      local last
      for _, x in ipairs(sched.list()) do
        if not last or x.seq > last.seq then last = x end
      end
      return last
    end
    local before = newest()
    pump.report(kbd, Down)
    check("down", menu.current().name, "Resonance")
    local wait, every = newest(), nil
    check("a wait", wait ~= nil and wait ~= before and wait.period == nil, true)
    if wait and wait ~= before then
      check("as long as RepeatDelay", wait.due - sched.now() > (pckeyboard.RepeatDelay - 100) * 1000, true)
      wait.fn()
      check("repeated", menu.current().name, "Filter")
      every = newest()
      check("then every RepeatEvery", every and every.period, pckeyboard.RepeatEvery * 1000)
      pump.report(kbd, 0)
      check("released: stopped", every and every.cancelled, true)
    end
    -- Ctrl let go while → is held: the steps after it are plain ones
    S.set(1, "cutoff", 50)
    menu.go("/TG1/Cutoff")
    pump.report(kbd, Right, K.Ctrl)
    check("ctrl and right: 10 steps", S.get(1, "cutoff"), 60)
    wait = newest()
    pump.report(kbd, Right)
    wait.fn()
    check("ctrl let go: repeated by 1", S.get(1, "cutoff"), 61)
    pump.report(kbd, 0)
    menu.go("/TG1/Filter")
    menu.event("back")
    local last = newest()
    pump.report(kbd, Right)                       -- (opens Filter: no repeat)
    check("right: opened, no repeat", newest() == last, true)
    pump.report(kbd, 0)
    check("no notes", notes, 0)

  end)
  for k, v in pairs(saved) do S.set(1, k, v) end
  panels.SlowMs = slow_ms
  menu.event("home")
  return check.done()
end

return M
