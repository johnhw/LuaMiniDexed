-- Test of the voice bytes' ranges (the DX7 core's LoadVoice, WriteVoice).
-- Run with the console command "test voicerange".
--
-- The engine checks no voice byte: an algorithm above 127 read past its
-- table of algorithms (and could write past its signal buffers), a
-- feedback above 7 shifted by a negative count. A voice parameter SysEx
-- (F0 43 1n 01 07 63 F7: feedback 99) or a single voice dump with a good
-- checksum put such bytes in. Each byte is now held to its range: here by
-- parameter changes, a whole voice of 127s and a voice dump, each then
-- played; and Lua's copies of the limits (voices.Max, patch tables, the
-- menus) are the engine's. Leaves TG 0's voice as it was, silent.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local synth = require "synth"
local voices = require "voices"
local hooks = require "hooks"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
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

  local saved = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, saved)
  local buf = ffi.new("uint8_t[156]")
  local function byte(offset)
    N.md_tg_voice_get(1, buf)
    return buf[offset]
  end
  local function plays(what)
    N.md_tg_control(1, 3, 0)    -- panic
    N.md_tg_keydown(1, 60, 100)
    wait_ms(30)
    local sounding = false
    for i = 1, N.md_tg_voices(1) do
      local v = synth.voice_info(1, i)
      if v and v.note == 60 and v.sounding then sounding = true end
    end
    N.md_tg_keyup(1, 60)
    N.md_tg_control(1, 3, 0)
    check(sounding, what .. ": a note plays")
  end

  -- voice parameter changes (midi.lua's voice SysEx calls this)
  local edits = {}
  local function on_edit(tg, offset, value) edits[offset] = value end
  hooks.on("voice.edited", on_edit, { owner = false })
  local cases = {
    { 134, 99, 99, "algorithm 100 (a script's)" }, { 135, 99, 7, "feedback 99" },
    { 136, 5, 1, "osc sync 5" }, { 142, 9, 5, "LFO wave 9" },
    { 144, 60, 48, "transpose 60" }, { 143, 9, 7, "pitch mod sens 9" },
    { 5 * 21 + 18, 40, 31, "OP1 coarse 40" }, { 5 * 21 + 20, 20, 14, "OP1 detune 20" },
    { 5 * 21 + 11, 9, 3, "OP1 left curve 9" }, { 5 * 21 + 16, 120, 99, "OP1 level 120" },
    { 145, 122, 122, "name 'z'" }, { 134, 200, 72, "algorithm 200 (a byte over 127: its low 7 bits)" },
    { 134, 4, 4, "algorithm 5" },
  }
  for _, c in ipairs(cases) do
    local offset, value, want, what = c[1], c[2], c[3], c[4]
    edits[offset] = nil
    synth.sysex_voice_data(1, offset, value)
    local got = byte(offset)
    check(got == want, ("%s: kept %d (want %d)"):format(what, got, want))
    check(edits[offset] == want, what .. ": the edit shown")
  end
  hooks.off("voice.edited", on_edit)
  synth.sysex_voice_data(1, 134, 99)
  synth.sysex_voice_data(1, 135, 99)
  plays("algorithm 100, feedback 99")

  -- a whole voice of 127s
  local wild = ffi.new("uint8_t[156]")
  ffi.fill(wild, 156, 127)
  synth.voice_load(1, wild)
  check(byte(134) == 127 and byte(135) == 7, "voice of 127s: algorithm 128, feedback 7")
  check(byte(0) == 99 and byte(18) == 31 and byte(20) == 14 and byte(144) == 48,
    "voice of 127s: rates, coarse, detune, transpose in range")
  check(byte(145) == 32, "voice of 127s: a letter that cannot be shown is a space")
  plays("voice of 127s")

  -- a single voice dump with a good checksum (midi.lua: sysex_kind, then
  -- sysex_voice_load)
  local dump = ffi.new("uint8_t[163]")
  dump[0], dump[1], dump[2], dump[3], dump[4], dump[5] = 0xF0, 0x43, 0x00, 0x00, 0x01, 0x1B
  ffi.copy(dump + 6, saved, 155)
  dump[6 + 134], dump[6 + 135] = 0x7F, 0x7F
  dump[161], dump[162] = voices.checksum(dump, 6, 155), 0xF7
  check(synth.sysex_kind(1, dump, 163) == "voice", "voice dump: checksum good")
  synth.sysex_voice_load(1, dump)
  check(byte(134) == 127 and byte(135) == 7, "voice dump: algorithm 128, feedback 7")
  plays("voice dump of algorithm 128")

  -- Lua's limits are the engine's (voices.Max): patch tables and the menus
  local patch = require "patch"
  local function menu_range(path)        -- (a voice table's numbers: algorithm 1-128)
    local p = require("menu.layout").range_of(require("targets").find(path))
    return p.min .. ".." .. p.max
  end
  local agree = true
  for i = 0, voices.VoiceSize - 1 do
    if voices.Max[i] ~= N.md_voice_byte_max(i) then agree = false end
  end
  check(agree, "voices.Max is the engine's")
  check(N.md_voice_byte_max(voices.VoiceSize) == 0, "no byte past the voice")
  check(patch.from_table({ algorithm = 128 }) ~= nil, "patch: algorithm 128 accepted (33-128: a script's)")
  check(patch.from_table({ algorithm = 129 }) == nil, "patch: algorithm 129 refused")
  check(patch.from_table({ ops = { { coarse = 32 } } }) == nil, "patch: coarse 32 refused")
  check(menu_range "tg1.voice.algorithm" == "1..128" and menu_range "tg1.voice.feedback" == "0..7"
        and menu_range "tg1.op1.detune" == "-7..7" and menu_range "tg1.op1.rate1" == "0..99",
        "menus: the engine's ranges")

  -- a packed voice (a bank's) with junk in the spare bits: each field is
  -- masked to its width, as a DX7 and Dexed read it, not clamped
  local packed = { voices.pack(saved):byte(1, voices.PackedSize) }
  packed[111] = 0x40 + 5                -- algorithm 6, and bit 6
  packed[112] = 0x70 + 0x08 + 3 -- osc sync on, feedback 3, bits 4-6
  packed[1 + 13] = 0x60 + 0x08  -- OP6: KVS 2, AMS 0, bits 5-6
  packed[1 + 15] = 0x40 + 2 * 4 -- OP6: coarse 4, ratio, bit 6
  local v = voices.unpack(string.char(unpack(packed)))
  check(v[voices.Algorithm] == 5 and v[voices.Feedback] == 3 and v[136] == 1,
    "bank voice: algorithm 6, feedback 3, osc sync despite the spare bits")
  check(v[15] == 2 and v[18] == 4, "bank voice: OP6 KVS 2, coarse 4 despite the spare bits")

  synth.voice_load(1, saved)
  local same = true
  N.md_tg_voice_get(1, buf)
  for i = 0, 154 do if buf[i] ~= saved[i] then same = false end end
  check(same, "the voice restored")

  log("hash " .. h:hex())
  return failed == 0
end

return M
