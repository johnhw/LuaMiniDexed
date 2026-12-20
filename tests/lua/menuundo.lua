-- Test of undo and redo of the changes made through the menus (lua/menu.lua:
-- menu.undo, menu.redo; notes/hdmi-menu.md §4). Run with the console command
-- "test menuundo".
--
--   1. A value's steps: undone and redone one at a time (each its own
--      step: menu.UndoRun 0), the item shown again; a new change drops
--      what could be redone; a step that changed nothing is not kept.
--   2. Steps close together are one (a sweep of the encoder); set_value.
--   3. A whole voice (Randomize): back as it was, from a checkpoint; no
--      undo or redo while that loads. All TGs' value: each TG's back.
--   4. Ctrl+Z and Ctrl+Y on the PC keyboard; the actions; a device list
--      not one of the menu's names, back.
--   5. A performance loaded otherwise than by the menus clears it all.
-- The hash covers each check's name and result.

local N = require "native"
local ffi = require "ffi"
local menu = require "menu"
local midi = require "midi"
local actions = require "actions"
local performance = require "performance"
local pckeyboard = require "pckeyboard"
local S = require "synth"
local hash = require "tests.hash"

local M = {}

local function settle()
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
  return not performance.busy()
end

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end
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

  -- 3. a whole voice
  menu.undo_clear()
  local name = S.voice_name(1)
  menu.go("/TG1/Edit Voice/Randomize")
  menu.event("select")
  local random = S.voice_name(1)
  check("randomized", random ~= name, true)
  check("one step", counts(), "1/0")
  menu.undo()
  check("no redo while it loads", select(2, menu.redo()), "menu: a performance is loading")
  check("undo: applied", settle(), true)
  check("undo: the voice as it was", S.voice_name(1), name)
  menu.redo()
  settle()
  check("redo: the random voice", S.voice_name(1), random)
  menu.undo()
  settle()
  if menu.go("/All TGs/Cutoff") then
    local c2 = S.get(2, "cutoff")
    S.set(1, "cutoff", 40)
    S.set(2, "cutoff", 70)
    menu.undo_clear()
    menu.event("up")
    check("all TGs: set", S.get(2, "cutoff"), 41)
    menu.undo()
    settle()
    check("all TGs: each TG's own back", S.get(2, "cutoff"), 70)
    S.set(2, "cutoff", c2)
  end

  -- 4. the keys, the actions
  menu.undo_clear()
  S.set(1, "cutoff", 30)
  menu.go("/TG1/Cutoff")
  menu.event("up")
  local played = 0
  local kbd = pckeyboard.new(function() played = played + 1 end)
  local report = ffi.new("uint8_t[8]")
  local function press(mods, code)
    report[0], report[1] = mods, code
    kbd(report, 8)
    report[0], report[1] = 0, 0
    kbd(report, 8)
  end
  press(0x01, 0x1D)                             -- Ctrl+Z
  check("ctrl+z", S.get(1, "cutoff"), 30)
  press(0x01, 0x1C)                             -- Ctrl+Y
  check("ctrl+y", S.get(1, "cutoff"), 31)
  press(0x01, 0x1D)
  press(0x03, 0x1D)                             -- Ctrl+Shift+Z
  check("ctrl+shift+z", S.get(1, "cutoff"), 31)
  check("no notes", played, 0)
  actions.run("undo")
  check("the undo action", S.get(1, "cutoff"), 30)
  actions.run("redo")
  check("the redo action", S.get(1, "cutoff"), 31)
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
  check("a load from elsewhere: cleared", counts(), "0/0")

  menu.UndoRun = run
  menu.undo_clear()
  for k, v in pairs(saved) do S.set(1, k, v) end
  menu.event("home")
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
