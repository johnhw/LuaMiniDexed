-- Test of voices as tables (lua/patch.lua). Run with the console command
-- "test patch".
--
-- Round trips of the first bank's 32 voices: bytes, table, bytes; single
-- voice dumps (and synth.voice_dump's); a 32-voice dump. A voice written
-- as a table, loaded into TG 0 and read back; errors; a performance with a
-- voice table. Leaves TG 0 with its voice as it was.

local ffi = require "ffi"
local N = require "native"
local patch = require "patch"
local synth = require "synth"
local perf = require "perffile"
local hash = require "tests.hash"

local M = {}

local function same(a, b, n)
  for i = 0, (n or 156) - 1 do
    if a[i] ~= b[i] then return false, i end
  end
  return true
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  -- the first bank, through TG 1
  local saved = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, saved)
  local bank1, voice1 = synth.tg_state(1).bank, synth.tg_state(1).voice
  local bank_voices, names = {}, {}
  local buf = ffi.new("uint8_t[156]")
  local round, dumps = 0, 0
  for i = 0, 31 do
    synth.bank_select(1, 1)
    synth.program_change(1, i)
    N.md_tg_voice_get(1, buf)
    local v = ffi.new("uint8_t[156]")
    ffi.copy(v, buf, 156)
    bank_voices[i + 1] = v
    local t = patch.to_table(v)
    names[#names + 1] = t.name
    local back = patch.from_table(t)
    if back and same(v, back, 155) and back[155] == 0x3F then round = round + 1 end      -- (0 says nothing: all on)
    local d = patch.from_sysex(patch.to_sysex(v, 3))
    if d and same(v, d, 155) then dumps = dumps + 1 end
  end
  h:add(table.concat(names, ","))
  check(round == 32, "32 voices: bytes, table, bytes")
  check(dumps == 32, "32 voices: single voice dumps")

  local dump = ffi.new("uint8_t[163]")
  synth.voice_dump(1, dump)
  check(patch.to_sysex(bank_voices[32]):sub(4) == ffi.string(dump + 3, 160),
        "as synth.voice_dump sends it")
  local bad = patch.to_sysex(bank_voices[1]):sub(1, 161) .. "\0\xF7"
  check(select(2, patch.from_sysex(bad)) == "voice checksum error", "a checksum error")

  local tables = {}
  for i = 1, 32 do tables[i] = patch.to_table(bank_voices[i]) end
  local syx = patch.to_bank(tables, 1)
  check(#syx == 4104, "a 32-voice dump")
  local list = patch.bank(syx)
  local banked = 0
  for i = 1, 32 do
    local v = patch.from_table(list[i])
    if v and same(v, bank_voices[i], 155) then banked = banked + 1 end
  end
  check(banked == 32, "the bank back as tables")
  check(#patch.bank(syx:sub(7, 4102)) == 32, "a bare 4096-byte bank")

  -- written as a table
  local v = {
    name = "TEST BELL", algorithm = 5, feedback = 6, transpose = 12,
    lfo = { speed = 30, wave = "sine" },
    ops = {
      { level = 99, coarse = 1, rates = { 95, 29, 20, 50 }, levels = { 99, 95, 0, 0 } },
      { level = 80, coarse = 3, fine = 50, detune = -3, left_curve = "+exp", on = false },
    },
  }
  local bytes, err = patch.from_table(v)
  check(bytes ~= nil, "a table: " .. tostring(err))
  check(bytes[134] == 4 and bytes[135] == 6 and bytes[144] == 36 and bytes[142] == 4,
        "algorithm, feedback, transpose, wave")
  check(bytes[5 * 21 + 16] == 99 and bytes[5 * 21] == 95 and bytes[4 * 21 + 18] == 3
        and bytes[4 * 21 + 19] == 50 and bytes[4 * 21 + 20] == 4 and bytes[4 * 21 + 11] == 2,
        "OP1 and OP2 (OP6 first in the bytes)")
  check(bytes[155] == 0x3F - 16, "OP2 off")
  check(patch.set(1, v), "set")
  local got = patch.get(1)
  check(got.name == "TEST BELL" and got.algorithm == 5 and got.ops[2].detune == -3
        and got.ops[2].left_curve == "+exp" and got.lfo.wave == "sine" and got.transpose == 12,
        "get: as set")
  check(synth.get(1, "ops_on") == 0x3F - 16, "set: OP2 off in the TG")

  -- bytes as synth.voice_bytes gives them (0: the operators on are not said)
  check(patch.set(1, synth.voice_bytes(1)) and synth.get(1, "ops_on") == 0x3F, "voice_bytes set: every operator on")
  check(patch.to_table(synth.voice_bytes(1)).ops[1].on == true, "and as a table")
  synth.op_mask(1, 0)
  check(patch.get(1).ops[6].on == false and patch.set(1, patch.get(1)) and synth.get(1, "ops_on") == 0, "all off: said by get and set")
  patch.set(1, v)

  for _, case in ipairs {
    { { algorithm = 129 }, "algorithm" }, { { ops = { { level = 100 } } }, "ops[1].level" },
    { { lfo = { wave = "noise" } }, "lfo.wave" }, { { ops = { nil, { rates = { 1, 2, 100 } } } }, "ops[2].rates[3]" },
    { { name = 7 }, "name" }, { { osc_sync = 1 }, "osc_sync" },
  } do
    local r, e = patch.from_table(case[1])
    check(r == nil and e and e:find(case[2], 1, true) == 1, "error: " .. case[2])
  end

  -- a performance with a voice table
  local p, _, warnings = perf.parse({ tg = { { voice_data = v }, { voice_data = { algorithm = 129 } } } }, 2)
  local hex = {}
  for i = 0, 155 do hex[#hex + 1] = ("%02X"):format(bytes[i]) end
  check(p.tg[1].voice_data == table.concat(hex, " "), "performance: a voice table as hex")
  check(p.tg[2].voice_data == "" and #warnings == 1, "performance: a bad one warned")

  -- the extension's version 2: an operator's key curve; the voice's own
  -- (random pitch, the pitch EG's range and velocity) at the table's top,
  -- kept in OP1's bytes
  local t2 = { name = "DX7II", random_pitch = 3, pitch_eg_range = 0.5, pitch_eg_velocity = true,
               ops = { [2] = { key_curve = 4 } } }
  local v2, e2 = patch.from_table(t2)
  local voices = require "voices"
  local S = voices.ExtSize
  check(v2 and e2 and e2[voices.ExtRandomPitch] == 3 and e2[voices.ExtPegRange] == 3
        and e2[voices.ExtPegVelocity] == 1 and e2[S + voices.ExtKeyCurve] == 4, "version 2: the bytes")
  local back2 = patch.to_table(v2, e2)
  check(back2.random_pitch == 3 and back2.pitch_eg_range == 0.5 and back2.pitch_eg_velocity == true
        and back2.ops[2].key_curve == 4 and back2.ops[1].random_pitch == nil, "version 2: back as the table")
  local text2 = patch.text(v2, e2)
  check(text2 and text2:find("random_pitch = 3", 1, true) and text2:find("key_curve = 4", 1, true),
        "version 2: as text, read back the same")
  for _, bad in ipairs { { random_pitch = 8 }, { pitch_eg_range = 4 }, { pitch_eg_velocity = 1 },
                         { ops = { { key_curve = 17 } } } } do
    local r, e = patch.from_table(bad)
    check(r == nil and e, "version 2: refused: " .. tostring(e))
  end
  check(patch.set(1, t2), "version 2: set on TG 1")
  check(synth.voice_get(1, "random_pitch") == 3 and synth.voice_get(1, "pitch_eg_range") == 3
        and synth.voice_get(1, "op2.key_curve") == 4, "version 2: synth.voice_get")
  check(synth.voice_set(1, "pitch_eg_velocity", 0) and synth.voice_get(1, "pitch_eg_velocity") == 0
        and synth.voice_get(1, "random_pitch") == 3, "version 2: synth.voice_set, the rest kept")
  local g = patch.get(1)
  check(g.random_pitch == 3 and g.pitch_eg_velocity == nil and g.ops[2].key_curve == 4, "version 2: patch.get")

  -- key curves
  check(synth.key_curve(1, function(n) return -n / 2 end) and synth.key_curves[1][128] == -63
        and synth.key_curves[1][1] == 0, "key curve: a function")
  check(synth.key_curve(2, { { 60, 0 }, { 36, -20 }, { 84, 10 } }) and synth.key_curves[2][1] == -20
        and synth.key_curves[2][49] == -10 and synth.key_curves[2][61] == 0 and synth.key_curves[2][128] == 10,
        "key curve: points, straight between, the ends held")
  local flat = {}
  for i = 1, 128 do flat[i] = 300 end
  check(synth.key_curve(3, flat) and synth.key_curves[3][5] == 127, "key curve: 128 numbers, held to 127")
  check(synth.key_curve(3, nil) and synth.key_curves[3] == nil, "key curve: none")
  check(not synth.key_curve(17, flat) and not synth.key_curve(1, { 1, 2 })
        and not synth.key_curve(1, function() error("x") end)
        and not synth.key_curve(1, function() return 0 / 0 end), "key curve: refused")
  N.md_tg_keydown(1, 60, 100)
  N.md_tg_keyup(1, 60)
  N.md_tg_control(1, 3, 0)
  for n = 1, 2 do synth.key_curve(n, nil) end

  synth.bank_select(1, bank1)
  synth.voice_select(1, voice1)
  synth.voice_load(1, saved)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
