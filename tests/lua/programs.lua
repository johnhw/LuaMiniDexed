-- Test of the program changes that come in over MIDI (lua/menu.lua's midi.program, lua/performance.lua's
-- edited). Run with the console command "test programs". Each check logs a line only if it fails.
--
--   1. One for the TGs of a layer: said on the display, and one step of undo, that puts the edited voice of each
--      back; redone; none for the voice that plays; no more than menu.ProgramSteps kept.
--   2. One for the performance that plays: loaded again if nothing was changed, else left as it is, until saved.
--      Every performance of the card is, as loaded, one with no changes.

local native = require "native"
local display = require "display"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local S = require "synth"

local M = {}

local function settle()
  local limit = native.md_clock_us() + 5000000
  while performance.busy() and native.md_clock_us() < limit do
    native.md_watchdog_kick()
    performance.tick()
  end
end

function M.run(log)
  local check = require("tests.check").new(log)
  local run = menu.UndoRun
  local start = performance.capture()
  local where, select_channel = performance.where(), performance.state.select_channel
  performance.state.select_channel = 0
  local function program(ch, n) midi.input("test", 0xBF + ch, n) menu.tick() end

  -- 1. voices
  for tg = 1, native.md_tg_count() do
    S.set(tg, "channel", tg <= 2 and 5 or 6)
    S.set(tg, "bank", 1)
  end
  S.voice_select(1, 1)
  if S.is_tg(2) then S.voice_select(2, 2) end
  S.voice_set(1, "op1.level", 41)
  local before, second = S.sound(1), S.is_tg(2) and S.voice_name(2)
  menu.undo_clear()
  menu.UndoRun = 0
  display.dismiss()
  program(5, 3)
  local title, what, name = display.message_text()
  check("said", ("%s %s %s"):format(title, what, name), (second and "2 TGs" or "TG1") .. " Program " .. S.voice_name(1))
  check("one step", (menu.undo_count()), 1)
  local after = S.voice_name(1)
  program(5, 3)
  check("the voice that plays: no step", (menu.undo_count()), 1)
  menu.undo()
  check("undone: with its edit", S.voice_get(1, "op1.level"), 41)
  check("undone: its number", S.get(1, "voice"), before.voice)
  if second then check("undone: the other TG", S.voice_name(2), second) end
  menu.redo()
  check("redone", S.voice_name(1), after)
  for i = 1, menu.ProgramSteps + 5 do program(5, i % 2) end
  check("so many kept", (menu.undo_count()), menu.ProgramSteps)
  menu.UndoRun = 100000
  menu.undo_clear()
  program(5, 4)
  if second then program(6, 4) end
  check("sent together: one step", (menu.undo_count()), 1)
  menu.UndoRun = run

  -- 2. the performance that plays
  local bank, applied = where.bank, 0
  local hooks = require "hooks"
  hooks.on("performance.applied", function() applied = applied + 1 end, { name = "test", owner = "test" })
  performance.state.select_channel = 16
  local function again() applied = 0 program(16, performance.current() - 1) settle() return applied end
  for b = 1, performance.last_bank() do
    if performance.bank_valid(b) then
      performance.bank_select(b)
      settle()
      for id = 1, math.min(performance.last(), 128) do
        if performance.valid(id) then
          performance.select(id)
          settle()
          local now = performance.current() == id and performance.where().bank == b
          if now and again() ~= 1 then check("no changes: " .. b .. "/" .. performance.name(id), "changed", "as loaded") end
        end
      end
    end
  end
  check("loaded again", again(), 1)
  local volume = S.get(1, "volume")
  S.set(1, "volume", volume == 50 and 60 or 50)
  check("changed: not loaded", again(), 0)
  check("changed: as it was", S.get(1, "volume") ~= volume, true)
  check("changed: said", (select(2, display.message_text())), "Edits kept")
  S.set(1, "volume", volume)
  check("changed back: loaded", again(), 1)
  hooks.release("test")

  performance.state.select_channel = select_channel
  performance.bank_select(bank)
  settle()
  performance.apply_table(start, where)
  settle()
  menu.undo_clear()
  display.dismiss()
  menu.event("home")
  return check.done()
end

return M
