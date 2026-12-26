-- Test of microtuning (lua/tuning.lua, CSynthEngine::SetTuning). Run with
-- the console command "test tuning". Each check logs a line only if it
-- fails; the hash covers every check's name and result. Leaves every TG in
-- equal temperament, with no offset.

local ffi = require "ffi"
local native = require "native"
local tuning = require "tuning"
local hash = require "tests.hash"

local M = {}

local Equal12 = [[
! 12tet.scl
12-tone equal temperament
 12
!
 100.0
 200.
 300.
 400.
 500.
 600.
 700.
 800.
 900.
 1000.
 1100.
 2/1
]]

local Just = [[
! just.scl
5-limit just intonation
12
16/15
9/8
6/5
5/4
4/3
45/32
3/2
8/5
5/3
9/5
15/8
2
]]

-- White keys only: C D E F G A B, the black keys left out
local Major = [[
! major.scl
Just major
7
9/8
5/4
4/3
3/2
5/3
15/8
2/1
]]
local WhiteKeys = [[
! white.kbm
12
0
127
60
69
440.0
7
0
x
1
x
2
3
x
4
x
5
x
6
]]

local function logfreq(hz)
  return math.floor(math.log(hz) / math.log(2) * 16777216 + 0.5)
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
  local function near(a, b, eps) return math.abs(a - b) <= eps end

  -- Equal temperament
  local eq = tuning.equal()
  check("equal A4", eq[69], 440)
  check("equal C4", near(eq[60], 261.6255653, 1e-6), true)

  -- A 12-tone equal scale (cents) is equal temperament
  local t, err = tuning.scala(Equal12)
  check("12tet loads", t ~= nil, true)
  local same = true
  for n = 0, 127 do
    if not near(t[n], eq[n], eq[n] * 1e-12) then same = false end
  end
  check("12tet is equal", same, true)

  -- Just intonation (ratios): A4 stays 440, so C4 = 440 / (5/3) = 264
  t = tuning.scala(Just)
  check("just A4", near(t[69], 440, 1e-9), true)
  check("just C4", near(t[60], 264, 1e-9), true)
  check("just G4", near(t[67], 396, 1e-9), true)
  check("just C5", near(t[72], 528, 1e-9), true)

  -- A mapping: the white keys play the major scale, the black keys the
  -- key below; the reference A4 = 440 is degree 5 (5/3), so C4 = 264
  t, err = tuning.scala(Major, WhiteKeys)
  check("white loads", t ~= nil and true or err, true)
  check("white C4", near(t[60], 264, 1e-9), true)
  check("white C#4 (not mapped)", near(t[61], 264, 1e-9), true)
  check("white D4", near(t[62], 297, 1e-9), true)
  check("white A4", near(t[69], 440, 1e-9), true)
  check("white C5", near(t[72], 528, 1e-9), true)

  -- Errors
  check("no count", select(2, tuning.scala("! x\nname\n")), "scale: no number of notes")
  check("bad pitch", select(2, tuning.scala("name\n2\n100.0\nabc\n")),
        "scale: pitch 2 is not cents or a ratio")
  check("descending", select(2, tuning.scala("name\n2\n-100.0\n2/1\n")),
        "the pitches do not ascend")
  check("bad mapping", select(2, tuning.scala(Major, "12\n0\n")),
        "mapping: line 3 of the mapping is not a number")

  -- Played: TG 1 just, TG 2 still equal
  tuning.set(1, tuning.scala(Just))
  check("tg1 C4", native.test.md_test_tg_note_logfreq(1, 60), logfreq(264))
  check("tg2 C4", native.test.md_test_tg_note_logfreq(2, 60), 50857777 + 1398101 * 60)
  check("get", near(tuning.get(1)[67], 396, 1e-3), true)

  -- The offset moves every TG: +100 cents is a semitone
  tuning.set_offset(100)
  check("offset tg2", native.test.md_test_tg_note_logfreq(2, 60), 50857777 + 1398101 * 60 + 1398101)
  check("offset tg1", native.test.md_test_tg_note_logfreq(1, 60), logfreq(264) + 1398101)
  tuning.set_offset(5000)
  check("offset clamped", tuning.offset(), 2400)
  check("offset not a number", select(2, tuning.set_offset("up")), "the tune offset is a number of cents")
  check("set: not a tuning", select(2, tuning.set(1, { 1, 2 })), "tuning: [0] is not a frequency")
  check("set: not a TG", select(2, tuning.set(99, nil)), "TG99: not a TG")
  tuning.set_offset(0)
  check("no offset", native.test.md_test_tg_note_logfreq(2, 60), 50857777 + 1398101 * 60)

  -- Notes in the tuning, with portamento and glissando (the engine's
  -- tuned paths: no check but that it does not fail)
  local S = require "synth"
  S.param(1, "portamento.mode", 1); S.param(1, "portamento.glissando", 1); S.param(1, "portamento.time", 50)
  native.md_tg_keydown(1, 60, 100); native.md_tg_keydown(1, 67, 100)
  native.md_tg_keyup(1, 60); native.md_tg_keyup(1, 67)
  S.param(1, "portamento.mode", 0); S.param(1, "portamento.glissando", 0); S.param(1, "portamento.time", 0)
  tuning.set("all", nil)

  -- MIDI Tuning Standard: single note change, A4 (69) to 69.5 semitones
  local msg = ffi.new("uint8_t[12]", { 0xF0, 0x7F, 0x7F, 0x08, 0x02, 0x00, 0x01,
             69, 69, 0x40, 0x00, 0xF7 })
  check("mts single", tuning.mts(msg, 12), true)
  check("mts single A4", native.test.md_test_tg_note_logfreq(1, 69), logfreq(440 * 2 ^ (0.5 / 12)))
  check("mts single kept", near(tuning.get(2)[60], eq[60], 1e-3), true)
  -- bulk dump: every note a semitone up, note 0 unchanged
  local bulk = ffi.new("uint8_t[408]")
  bulk[0], bulk[1], bulk[2], bulk[3], bulk[4], bulk[407] = 0xF0, 0x7E, 0x7F, 0x08, 0x01, 0xF7
  for n = 0, 127 do
    local o = 22 + n * 3
    if n == 0 then
      bulk[o], bulk[o + 1], bulk[o + 2] = 0x7F, 0x7F, 0x7F
    else
      bulk[o] = math.min(n + 1, 127)
    end
  end
  check("mts bulk", tuning.mts(bulk, 408), true)
  check("mts bulk C4", native.test.md_test_tg_note_logfreq(3, 60), logfreq(440 * 2 ^ ((61 - 69) / 12)))
  check("mts bulk 0", near(tuning.get(3)[0], eq[0], 1e-3), true)
  check("not mts", tuning.mts(ffi.new("uint8_t[8]", { 0xF0, 0x7F, 0x7F, 0x04, 0x01, 0, 0, 0xF7 }), 8), false)
  tuning.set("all", nil)
  check("equal again", native.test.md_test_tg_note_logfreq(3, 60), 50857777 + 1398101 * 60)

  -- the offset's setting changed: a TG's tuning stays
  local config = require "config"
  local stretched = tuning.equal()
  stretched[60] = 270
  tuning.set(3, stretched)
  local offset = config.get("tuning.offset")
  config.set("tuning.offset", offset + 5)
  check("offset changed: applied", tuning.offset(), offset + 5)
  check("offset changed: the tuning stays", tuning.get(3)[60], 270)
  config.set("tuning.offset", offset)

  -- System Reset: the settings' tuning and offset again
  tuning.set_offset(offset + 9)
  tuning.mts(bulk, 408)
  check("before a System Reset", tuning.offset() == offset + 9 and tuning.custom(3) ~= nil, true)
  require("midi").input("virtual", 0xFF)
  check("System Reset: the settings' offset", tuning.offset(), offset)
  check("System Reset: the settings' scale", tuning.custom(3) == nil and tuning.custom(1) == nil, true)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
