-- Test of a TG's drone (the setting drone; CSynthEngine::KeyDown). Run with the console command "test drone".
--
-- A key played goes on with the key up, and ends as it is played again; several at once, each by itself; a key outside the TG's limits is
-- none of it; in mono the last alone. All Notes Off leaves it, a panic ends it, and so does the setting off and another
-- performance, which is loaded with it on and silent. Another TG on the channel plays as ever.

local N = require "native"
local S = require "synth"
local midi = require "midi"
local performance = require "performance"
local pump = require "tests.pump"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks
  local tgs = N.md_tg_count()
  local state = performance.tg_states(tgs > 1 and { 1, 2 } or { 1 })
  for tg = 1, math.min(tgs, 2) do
    S.set(tg, "channel", 3)
    S.set(tg, "device", "")
    S.voice_init(tg)                    -- (held as long as its key)
    S.set(tg, "note_low", 0) S.set(tg, "note_high", 127)
    S.set(tg, "mono", false)
  end
  S.silence(1)
  S.set(1, "drone", true)
  local function down(tg)
    pump.wait(30)
    return select(2, S.voice_count(tg or 1))
  end
  local function play(key) midi.input("test", string.char(0x92, key, 100)) midi.input("test", string.char(0x82, key, 0)) end

  play(60)
  check("one key, up again: it goes on", down(), 1)
  if tgs > 1 then check("another TG there: over", down(2), 0) end
  play(64) play(67)
  check("two more", down(), 3)
  play(64)
  check("one of them again: over", down(), 2)
  play(64)
  check("and again: there", down(), 3)
  midi.input("test", string.char(0xB2, 123, 0))
  check("All Notes Off: as it was", down(), 3)
  midi.input("test", string.char(0xB2, 120, 0))
  check("All Sound Off: over", down(), 0)
  play(60)
  check("and it can begin again at once", down(), 1)
  S.set(1, "drone", false)
  check("off: over", down(), 0)
  midi.input("test", string.char(0x92, 62, 100))        -- (a key held as Drone is turned on, whose key up never comes)
  S.set(1, "drone", true)
  play(65)
  check("a key held before it, and a drone", down(), 2)
  midi.input("test", string.char(0xB2, 123, 0))
  check("All Notes Off: the key goes, the drone stays", down(), 1)
  S.set(1, "drone", false)
  check("off again: over", down(), 0)
  play(60)
  check("and keys are keys", down(), 0)

  S.set(1, "drone", true)
  S.set(1, "note_low", 50)
  play(40)
  check("a key that is not the TG's", down(), 0)
  S.set(1, "note_low", 0)
  S.set(1, "mono", true)
  play(60) play(55) play(62)
  check("in mono: one", down(), 1)
  play(62)
  check("that one again: over", down(), 0)
  S.set(1, "mono", false)
  play(48) play(55)
  check("kept by a performance", performance.tg_states({ 1 })[1].drone, true)
  local root = { tg = { { channel = 3, drone = true } } }
  performance.apply_table(root)
  pump.settle()
  check("loaded with it on: silent", down() + (S.get(1, "drone") and 0 or 100), 0)

  performance.put_tgs(state)
  pump.settle()
  return checks.done()
end

return M
