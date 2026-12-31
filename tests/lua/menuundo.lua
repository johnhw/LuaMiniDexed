-- Test of undo and redo of the changes made through the menus (lua/menu.lua:
-- menu.undo, menu.redo; notes/hdmi.md). Run with the console command
-- "test menuundo".
--
--   1. A value's steps: undone and redone one at a time (each its own
--      step: menu.UndoRun 0), the item shown again; a new change drops
--      what could be redone; a step that changed nothing is not kept.
--   2. Steps close together are one (a sweep of the encoder); set_value.
--   3. A whole voice (Randomize, Init Voice): back as it was, at once. A program
--      change: the voice before, edits and all, and its number; a bank.
--      All TGs' value: each TG's back. A performance loaded: no undo or
--      redo while it loads, then the edits before it back. The time each
--      takes is printed.
--      perf_up, perf_down: the name shown, undone, one that is broken passed over.
--      Several loads in one pass: each step counted from the one asked for;
--      undone and redone, the current performance and its file too. A save,
--      a delete refused: said once done, not before.
--   3b. Unison: the TGs it took back as they were; its Detune leaves the
--      other TGs' voices (and a note held on one) alone. A note limit set by
--      a key, and Split's: a step each, asked for on the item shown only.
--   4. Ctrl+Z and Ctrl+Y on the PC keyboard; the actions; a device list
--      not one of the menu's names, back.
--   5. A performance loaded otherwise than by the menus clears it all.
-- The hash covers each check's name and result.

local N = require "native"
local menu = require "menu"
local midi = require "midi"
local actions = require "actions"
local config = require "config"
local performance = require "performance"
local pckeyboard = require "pckeyboard"
local S = require "synth"
local waves = require "waves"
local fault = require "fault"
local hooks = require "hooks"
local keycodes = require "keycodes"

local M = {}

local pump = require "tests.pump"
local settle = pump.settle

function M.run(log)
  local check = require("tests.check").new(log)
  local function counts() return ("%d/%d"):format(menu.undo_count()) end
  local saved = { volume = S.get(1, "volume"), cutoff = S.get(1, "cutoff") }
  local run = menu.UndoRun

  -- 1. a value's steps, each its own
  menu.UndoRun = 0
  menu.undo_clear()
  S.set(1, "cutoff", 50)
  menu.event("home")
  menu.go("/TG1/Cutoff")
  menu.event("up")
  menu.event("up")
  check("two steps", counts(), "2/0")
  check("the value", S.get(1, "cutoff"), 52)
  menu.go("/TG1/Volume")
  check("undo", menu.undo(), true)
  check("undo: the value", S.get(1, "cutoff"), 51)
  check("undo: the item shown", menu.path(), "/TG1/Cutoff")
  menu.undo()
  check("undo again", S.get(1, "cutoff"), 50)
  check("nothing more", (menu.undo()), nil)
  check("both to redo", counts(), "0/2")
  menu.redo()
  check("redo", S.get(1, "cutoff"), 51)
  menu.event("down")
  check("a new change", S.get(1, "cutoff"), 50)
  check("drops the redo", counts(), "2/0")
  S.set(1, "cutoff", 99)
  menu.event("up")                              -- (at the most: no change)
  check("no change: no step", counts(), "2/0")

  -- 2. a run; set_value
  menu.UndoRun = 10000000
  menu.undo_clear()
  S.set(1, "cutoff", 20)
  for _ = 1, 5 do menu.event("up") end
  check("a run: one step", counts(), "1/0")
  menu.undo()
  check("a run undone at once", S.get(1, "cutoff"), 20)
  menu.redo()
  check("and redone", S.get(1, "cutoff"), 25)
  menu.UndoRun = 0
  menu.go("/TG1/Volume")
  local v0 = S.get(1, "volume")
  menu.set_value(17)
  check("set_value", S.get(1, "volume"), 17)
  menu.go("/TG1/Cutoff")
  menu.undo()
  check("set_value undone", S.get(1, "volume"), v0)
  check("its item shown", menu.path(), "/TG1/Volume")

  -- 3. a whole voice, at once
  menu.undo_clear()
  local name = S.voice_name(1)
  menu.go("/TG1/Edit Voice/Randomize")
  local t0 = fault.clock()
  menu.event("select")
  log(("randomize TG1, with its undo step: %d us"):format(fault.clock() - t0))
  local random = S.voice_name(1)
  check("randomized", random ~= name, true)
  check("one step", counts(), "1/0")
  check("undo", menu.undo(), true)
  check("undo: the voice as it was", S.voice_name(1), name)
  check("redo", menu.redo(), true)
  check("redo: the random voice", S.voice_name(1), random)
  menu.undo()
  -- a new voice of the DX7 (Init Voice): one plain sine, and the voice before is one undo away
  check("Init Voice is there", menu.go("/TG1/Edit Voice/Init Voice") ~= nil, true)
  if menu.go("/TG1/Edit Voice/Init Voice") then
    local was, level = S.voice_name(1), S.voice_get(1, "op1.level")
    menu.event("select")
    settle()
    check("a new voice", S.voice_name(1), "INIT VOICE")
    check("one sine", S.voice_get(1, "op1.level") .. " " .. S.voice_get(1, "op2.level"), "99 0")
    menu.undo()
    settle()
    check("the voice before", S.voice_name(1) .. S.voice_get(1, "op1.level"), was .. level)
  end

  if menu.go("/Performance/Randomize") then
    menu.undo_clear()
    t0 = fault.clock()
    menu.event("select")
    log(("randomize every TG (%d), with its undo step: %d us"):format(N.md_tg_count(),
        fault.clock() - t0))
    menu.undo()
    check("every TG: undone", S.voice_name(1), name)
  end

  -- a program change: the voice before it, edited, back
  menu.undo_clear()
  S.set(1, "voice", 3)
  local algorithm = S.voice_get(1, "algorithm")
  S.voice_set(1, "algorithm", (algorithm + 5) % 32)
  menu.go("/TG1/Voice")
  t0 = fault.clock()
  menu.event("up")
  log(("a program change, with its undo step: %d us"):format(fault.clock() - t0))
  local after, after_algorithm = S.get(1, "voice"), S.voice_get(1, "algorithm")
  check("program: changed", after ~= 3, true)
  check("program: one step", counts(), "1/0")
  menu.undo()
  check("program undone: its number", S.get(1, "voice"), 3)
  check("program undone: the voice edited", S.voice_get(1, "algorithm"), (algorithm + 5) % 32)
  menu.redo()
  check("program redone", S.get(1, "voice"), after)
  check("program redone: the bank's voice", S.voice_get(1, "algorithm"), after_algorithm)
  menu.undo()
  check("undone again", S.voice_get(1, "algorithm"), (algorithm + 5) % 32)
  actions.run("program_up")
  check("the program_up action: a step", counts(), "1/0")
  menu.undo()
  check("and undone", S.get(1, "voice"), 3)
  local bank = S.get(1, "bank")
  menu.go("/TG1/Bank")
  menu.event("up")
  menu.undo()
  check("bank undone", S.get(1, "bank"), bank)
  check("bank undone: the voice", S.voice_get(1, "algorithm"), (algorithm + 5) % 32)
  S.set(1, "voice", 1)

  -- an operator's extension: what it sets of the operator, back too
  do
    local voice, ext = S.voice_bytes(1), (S.voice_ext(1))
    local function op(...)
      local t = {}
      for i, name in ipairs { ... } do t[i] = S.voice_get(1, "op1." .. name) end
      return table.concat(t, " ")
    end
    S.voice_set(1, "op1.tx81z.mode", 0)
    S.voice_set(1, "op1.coarse", 9)
    S.voice_set(1, "op1.fine", 33)
    menu.undo_clear()
    menu.go("/TG1/Edit Voice/OP1/Freq System")
    menu.event("up")
    check("freq system: sets coarse and fine", op("coarse", "fine") ~= "9 33", true)
    menu.undo()
    check("freq system undone: all of it", op("tx81z.mode", "coarse", "fine"), "0 9 33")
    S.voice_set(1, "op1.wave", waves.find("even").id)
    S.voice_set(1, "op1.p1", 21)
    menu.go("/TG1/Edit Voice/OP1/Wave")
    menu.event("up")
    S.voice_set(1, "op2.coarse", 7)
    menu.undo()
    check("wave undone: its amount too", op("wave", "p1"), waves.find("even").id .. " 21")
    check("wave undone: another operator as it is", S.voice_get(1, "op2.coarse"), 7)
    S.voice_load(1, voice, ext)
  end

  if menu.go("/All TGs/Cutoff") then
    local c2 = S.get(2, "cutoff")
    S.set(1, "cutoff", 40)
    S.set(2, "cutoff", 70)
    menu.undo_clear()
    menu.event("up")
    check("all TGs: set", S.get(2, "cutoff"), 41)
    menu.undo()
    check("all TGs: each TG's own back", S.get(2, "cutoff"), 70)
    S.set(2, "cutoff", c2)
  end

  -- a performance loaded: the edits before it back
  menu.undo_clear()
  settle()
  S.set(1, "cutoff", 33)
  menu.go("/Performance/Load")
  require "checkpoint"                          -- (its first load not timed)
  t0 = fault.clock()
  menu.event("up")
  log(("a performance load asked for, with its undo step: %d us"):format(fault.clock() - t0))
  check("no undo while it loads", select(2, menu.undo()), "menu: a performance is loading")
  check("load: applied", settle(), true)
  check("load: one step", counts(), "1/0")
  local loaded = S.get(1, "cutoff")
  menu.undo()
  check("load undone: applied", settle(), true)
  check("load undone: the edit back", S.get(1, "cutoff"), 33)
  menu.redo()
  settle()
  check("load redone", S.get(1, "cutoff"), loaded)
  t0 = fault.clock()
  performance.capture()
  log(("a performance's capture (in the load job): %d us"):format(fault.clock() - t0))

  -- a press on the one that plays: asked, if it was changed; and Undo and Panic, to be found
  menu.go("/Performance/Load")
  menu.event("select")
  settle()
  check("Load pressed: as it is on the card", (select(2, menu.message_text())), "Loaded: play")
  menu.dismiss()
  local as_loaded = S.get(1, "cutoff")
  S.set(1, "cutoff", 34)
  menu.event("select")
  settle()
  check("Load pressed: changed", (select(2, menu.shown_text())), "Reload it?")
  menu.event("up")
  menu.event("select")
  settle()
  check("Load pressed: loaded again", S.get(1, "cutoff"), as_loaded)
  menu.go("/Undo")
  settle()
  check("Undo in the menu", S.get(1, "cutoff"), 34)
  menu.undo_clear()

  -- several steps before the first is loaded; where Save goes, undone
  if performance.last() >= 4 then
    menu.undo_clear()
    menu.go("/Performance/Load")
    local from = performance.where()
    local want = performance.current()
    for _ = 1, 3 do
      repeat want = want % performance.last() + 1 until performance.valid(want)
      menu.event("up")
    end
    check("steps in one pass: each counted", performance.wanted(), want)
    settle()
    menu.tick()
    check("steps in one pass: the last loaded", performance.current(), want)
    check("steps in one pass: shown", (select(2, menu.shown_text())):match("%d+$"), ("%03d"):format(want))
    local to = performance.where()
    -- (what was set since, and is not the load's: the volume, a setting. And what a script is told in the hook)
    local volume, across = S.master_volume(), config.get("midi.expand_pc_across_banks")
    S.set_master_volume(volume > 20 and volume - 20 or volume + 20)
    local turned = S.master_volume()
    config.set("midi.expand_pc_across_banks", not across)
    local told
    local hook = hooks.on("performance.applied", function() told = performance.where().path end)
    check("a load done: undo at once", menu.undo(), true)
    settle()
    hooks.off("performance.applied", hook)
    check("load undone: the volume stays", S.master_volume(), turned)
    check("load undone: a setting stays", config.get("midi.expand_pc_across_banks"), not across)
    check("load undone: a script is told which", told == from.path, true)
    S.set_master_volume(volume)
    config.set("midi.expand_pc_across_banks", across)
    check("load undone: its file", performance.where().path == from.path
          and performance.current() == from.id, true)
    menu.redo()
    settle()
    check("load redone: its file", performance.where().path == to.path
          and performance.current() == to.id, true)
    menu.undo()
    settle()
    -- the program buttons on performances (a select channel set), as fast
    config.set("performance.select_channel", 16)
    want = performance.current()
    for _ = 1, 3 do
      repeat want = want % performance.last() + 1 until performance.valid(want)
      menu.event("program_up")
    end
    settle()
    check("program_up, three in one pass: each counted", performance.current(), want)
    config.set("performance.select_channel", nil)
    -- perf_up and perf_down (a game pad's RB and LB), wherever one is: the name on the display, and a step to undo
    menu.go("/TG1/Cutoff")
    S.set(1, "cutoff", 33)
    want = performance.current()
    repeat want = want % performance.last() + 1 until performance.valid(want)
    menu.undo_clear()
    menu.event("perf_up")
    check("perf_up: its name", table.concat({ menu.message_text() }, "|", 1, 3),
          ("Performance|%03d|%s"):format(want, performance.name(want)))
    settle()
    check("perf_up: loaded", performance.current() .. " " .. counts(), want .. " 1/0")
    menu.event("home")
    menu.event("perf_down")                     -- (from Home)
    settle()
    menu.dismiss()
    menu.event("press_down")                    -- (a pad's Y with down)
    check("undone from Home: what", table.concat({ menu.message_text() }, "|", 1, 3), "Undone||Performance")
    settle()
    actions.run("undo")
    settle()
    check("perf_up undone: the edit back", S.get(1, "cutoff"), 33)
    -- one that cannot be loaded is passed over, from both sides
    local before = performance.current()
    performance.save_new("Broken")
    settle()
    local broken, path = performance.current(), performance.where().path
    os.remove(path)                             -- (listed still)
    performance.select(before)
    settle()
    local function step(event, n)
      for _ = 1, n do menu.event(event) settle() end
      return performance.current()
    end
    local first, last = nil, nil
    for id = 1, performance.last() do
      if performance.valid(id) and id ~= broken then first, last = first or id, id end
    end
    performance.select(last)
    settle()
    check("a broken one: not loaded", step("perf_up", 1), last)
    check("and said", (select(2, menu.message_text())), "Not loaded")
    check("the next step goes on", step("perf_up", 1), first)
    check("and back over it", step("perf_down", 2), last)
    performance.bank_select(performance.bank())         -- (listed again)
    performance.select(before)
    settle()
    -- a request refused as it runs: said then, not "Completed" before
    menu.go("/Performance/Delete")
    if performance.bank() == 1 and performance.valid(1) then
      while performance.current() ~= 1 do performance.select(1) settle() end
      menu.event("home")
      menu.go("/Performance/Delete")
      menu.event("select")
      menu.event("up")
      menu.event("select")
      check("delete: refused, and why", (select(3, menu.shown_text())),
            "Start-up sound")
      menu.event("back")
    end
  end

  -- 3b. unison, note limits
  if N.md_tg_count() >= 3 then
    local was = {}
    for t = 1, 3 do
      was[t] = { channel = S.get(t, "channel"), detune = S.get(t, "detune"), pan = S.get(t, "pan"),
                 voice = S.get(t, "voice"), low = S.get(t, "note_low"), high = S.get(t, "note_high") }
    end
    S.set(2, "channel", 5)
    S.set(2, "pan", 10)
    S.set(2, "voice", 7)
    S.voice_set(2, "feedback", 3)
    S.set(1, "detune", -7)
    menu.undo_clear()
    menu.go("/TG1/Unison/Voices")
    menu.event("up")
    menu.event("up")
    check("unison: TG2 taken", S.get(2, "channel") == S.get(1, "channel")
          and S.voice_name(2) == S.voice_name(1), true)
    S.set(2, "channel", 5)                              -- (a channel of its own: its note alone)
    local function down() return select(2, S.voice_count(2)) end
    local function wait_down(n)
      local limit = N.md_clock_us() + 3000000
      while down() ~= n and N.md_clock_us() < limit do N.md_watchdog_kick() end
      return down()
    end
    S.note_on(2, 60, 100)
    wait_down(1)
    menu.go("/TG1/Unison/Detune")
    menu.event("up")
    check("unison: detuned", S.get(1, "detune") .. " " .. S.get(3, "detune"), "-1 1")
    check("unison: the note held plays on", down(), 1)
    S.note_off(2, 60)
    wait_down(0)
    menu.undo()
    check("unison: the detune undone", S.get(1, "detune"), 0)
    menu.undo()
    menu.undo()
    check("unison undone: TG2 as it was", S.get(2, "channel") .. " " .. S.get(2, "pan") .. " "
          .. S.get(2, "voice") .. " " .. S.voice_get(2, "feedback"), "5 10 7 3")
    check("unison undone: TG1's detune", S.get(1, "detune"), -7)
    check("unison undone: one voice", (select(3, menu.shown_text())), "1")

    local hooks = require "hooks"
    menu.undo_clear()
    menu.go("/TG1/Note Limits/Low")
    menu.event("select")
    menu.go("/TG2/Note Limits/Split")
    check("split: not Low's wait", (select(3, menu.shown_text())) ~= "Play a key", true)
    menu.event("select")
    check("split: waits", (select(3, menu.shown_text())), "Play a key")
    S.set(1, "channel", 5)
    S.set(1, "note_low", 0)
    S.set(1, "note_high", 127)
    S.set(2, "note_low", 0)
    hooks.run("midi.note_on", 5, 60, 100, 0)
    check("split at 60", S.get(1, "note_high") .. " " .. S.get(2, "note_low"), "59 60")
    check("split: a step", counts(), "1/0")
    -- (a layer: another TG split at the same key plays from there to the top too, not that one key)
    S.set(3, "channel", 5)
    S.set(3, "note_low", 0)
    S.set(3, "note_high", 59)           -- (as the split above leaves it)
    menu.go("/TG3/Note Limits/Split")
    menu.event("select")
    hooks.run("midi.note_on", 5, 60, 100, 0)
    check("split again at 60", ("%d %d %d %d"):format(S.get(1, "note_high"), S.get(2, "note_low"), S.get(3, "note_low"), S.get(3, "note_high")),
          "59 60 60 127")
    menu.undo()
    menu.undo()
    check("split undone", S.get(1, "note_high") .. " " .. S.get(2, "note_low"), "127 0")
    for t, w in ipairs(was) do
      S.set(t, "voice", w.voice)
      for _, k in ipairs { "channel", "detune", "pan" } do S.set(t, k, w[k]) end
      S.set(t, "note_low", w.low)
      S.set(t, "note_high", w.high)
    end
  end

  -- 4. the keys, the actions
  menu.undo_clear()
  S.set(1, "cutoff", 30)
  menu.go("/TG1/Cutoff")
  menu.event("up")
  local played = 0
  local kbd = pckeyboard.new(function() played = played + 1 end)
  local function press(code, mods) pump.press(kbd, code, mods) end
  local Ctrl, Z, Y = keycodes.Ctrl, keycodes.letter "Z", keycodes.letter "Y"
  press(Z, Ctrl)
  check("ctrl+z", S.get(1, "cutoff"), 30)
  press(Y, Ctrl)
  check("ctrl+y", S.get(1, "cutoff"), 31)
  press(Z, Ctrl)
  press(Z, Ctrl + keycodes.Shift)
  check("ctrl+shift+z", S.get(1, "cutoff"), 31)
  check("no notes", played, 0)
  actions.run("undo")
  check("the undo action", S.get(1, "cutoff"), 30)
  actions.run("redo")
  check("the redo action", S.get(1, "cutoff"), 31)
  menu.undo_clear()
  actions.run("undo")
  check("the undo action: says why not", table.concat({ menu.shown_text() }, "|"),
        "Undo||nothing to undo")
  menu.event("back")
  local devices = midi.tg_device_text(1)
  midi.tg_device(1, "umidi1,umidi2")
  menu.go("/TG1/Device")
  menu.event("up")
  check("a device list stepped off", midi.tg_device_text(1), "")
  menu.undo()
  check("and back", midi.tg_device_text(1), "umidi1,umidi2")
  midi.tg_device(1, devices)
  menu.undo_clear()
  menu.go("/TG1/Cutoff")
  menu.event("up")

  -- 5. a performance loaded from elsewhere
  check("before a load", counts(), "1/0")
  performance.select(performance.current())     -- (as a MIDI program change)
  settle()
  check("a load from elsewhere: a step", counts(), "2/0")
  performance.apply_table(performance.capture())        -- (as the patch editor's)
  settle()
  check("a performance sent: cleared", counts(), "0/0")

  menu.UndoRun = run
  menu.undo_clear()
  for k, v in pairs(saved) do S.set(1, k, v) end
  menu.event("home")
  return check.done()
end

return M
