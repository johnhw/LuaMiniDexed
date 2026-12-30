-- Test of the operators' extension over SysEx (lua/synth.lua, lua/midi.lua;
-- notes/waves.md §7): F0 7D 4D 44 10-13, through the MIDI input.
-- Run with the console command "test extsysex".
--
-- - a DX7 voice dump, then the extension (10): the TG has the whole voice;
--   the other way round, the DX7 dump resets it;
-- - an operator's byte (11), the request (12) and its reply, a DX7 dump
--   request answered with the extension after the DX7 dump (and without it
--   for a DX7 voice);
-- - the channel; refusals (checksum, length, format 0, an operator or byte
--   out of range) change nothing; a newer format (more bytes an operator)
--   is read for the bytes known; lua.script_sysex off does not stop them;
-- - a DX7 bank dump, then the bank's extension (13): the bank's sidecar;
-- - a DX7 bank request: the bank dump (once, by the first TG), and a 13 if a voice of it has an extension.
-- Leaves the TGs' voices and channels as they were, and cleans up its files.

local ffi = require "ffi"
local bit = require "bit"
local lfs = require "lfs"
local N = require "native"
local events = require "events"
local hooks = require "hooks"
local voices = require "voices"
local synth = require "synth"
local patch = require "patch"
local scripts = require "scripts"

local M = {}

local S, V = voices.ExtSize, voices.ExtVersion    -- (an operator's bytes, the format)
local E6 = 6 * S

local Dir = "SD:/test/extsysex"
local Ch = 5                            -- TG 1's channel (TG 2: Ch + 1)

-- Injects a message (a table of bytes) on umidi1 and handles it at once
local function inject(bytes)
  local buf = ffi.new("uint8_t[?]", #bytes, bytes)
  assert(N.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
  events.drain()
end

local function cat(...)
  local t = {}
  for _, part in ipairs { ... } do
    for _, b in ipairs(part) do t[#t + 1] = b end
  end
  return t
end

local function bytes_of(p, n)
  local t = {}
  for i = 0, n - 1 do t[#t + 1] = p[i] end
  return t
end

local function sum(t)
  local s = 0
  for _, b in ipairs(t) do s = s - b end
  return bit.band(s, 0x7F)
end

-- An extension message: cmd, channel (1-16), format, data (a table)
local function ext_msg(cmd, ch, version, data, cs)
  return cat({ 0xF0, 0x7D, 0x4D, 0x44, cmd, ch - 1, version }, data, { cs or sum(data), 0xF7 })
end

-- A DX7 voice dump of a voice (uint8_t[156])
local function dx7_dump(ch, voice)
  local data = bytes_of(voice, 155)
  return cat({ 0xF0, 0x43, ch - 1, 0x00, 0x01, 0x1B }, data, { sum(data), 0xF7 })
end

-- The files of a directory, sorted
local function list(dir)
  local t = {}
  for name in lfs.entries(dir) do
    if name ~= "." and name ~= ".." then t[#t + 1] = name end
  end
  table.sort(t)
  return t
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function ext_of(tg) return ffi.string((synth.voice_ext(tg)), E6) end

  -- every TG off but TG 1 and 2, on channels of their own
  local count = N.md_tg_count()
  local channels, saved = {}, {}
  for tg = 1, count do
    channels[tg] = synth.get(tg, "channel")
    saved[tg] = ffi.new("uint8_t[156]")
    N.md_tg_voice_get(tg, saved[tg])
    synth.set(tg, "channel", tg == 1 and Ch or tg == 2 and Ch + 1 or "off")
  end

  -- the messages sent back to umidi1
  local sent = {}
  hooks.on("midi.out", function(dev, data, n)
    if dev ~= "umidi1" then return end
    sent[#sent + 1] = ffi.string(data, n)
    return true
  end, { owner = "t_extsysex" })

  local voice = ffi.new("uint8_t[156]")
  ffi.copy(voice, voices.InitVoice, 156)
  voice[134] = 4                                -- (algorithm 5)
  local ops = { [1] = { wave = "W5", eg_shift = 24 }, [3] = { wave = "odd", amount = 40, amount_velocity = 5 },
          [6] = { tx81z = { mode = "ratio", coarse = 9, fine = 3 } } }
  local ext = bytes_of(patch.ops_to_ext(ops), E6)
  local ext_s = ffi.string(patch.ops_to_ext(ops), E6)

  -- 1. The DX7 dump, then the extension; and the other way round
  inject(dx7_dump(Ch, voice))
  inject(ext_msg(0x10, Ch, V, ext))
  check(ext_of(1) == ext_s, "DX7 dump, then 10: the extension")
  check(synth.wave(1, 1) == "W5" and synth.wave(1, 3) == "odd", "its waves")
  local v = ffi.new("uint8_t[156]")
  N.md_tg_voice_get(1, v)
  check(v[134] == 4, "and the DX7 voice")
  check(not select(2, synth.voice_ext(2)), "TG 2, on another channel: nothing")
  inject(ext_msg(0x10, Ch, V, ext))
  inject(dx7_dump(Ch, voice))
  check(not select(2, synth.voice_ext(1)), "10, then a DX7 dump: reset")

  -- 2. An operator's byte (11)
  inject(ext_msg(0x10, Ch, V, ext))
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x11, Ch - 1, 1, 0, 7, 0xF7 }        -- OP2's wave: W8
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x11, Ch - 1, 2, 1, 70, 0xF7 }       -- OP3's amount
  check(synth.wave(1, 2) == "W8", "11: OP2's wave")
  local p = synth.voice_ext(1)
  check(p[2 * S + 1] == 70 and p[2 * S + 3] == 5, "11: OP3's amount, the rest kept")
  local before = ext_of(1)
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x11, Ch - 1, 6, 0, 1, 0xF7 }        -- no OP7
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x11, Ch - 1, 0, S, 1, 0xF7 }        -- no byte S
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x11, Ch, 0, 0, 1, 0xF7 }            -- (TG 2's channel)
  check(ext_of(1) == before, "11 out of range, or for another channel: nothing")
  check(synth.wave(2, 1) == "W2", "11 on TG 2's channel: TG 2")

  -- 3. The request (12), and the DX7 dump request
  sent = {}
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x12, Ch - 1, 0xF7 }
  local want = ffi.new("uint8_t[?]", synth.ExtDumpSize)
  synth.ext_dump(1, want)
  check(#sent == 1 and sent[1] == ffi.string(want, synth.ExtDumpSize), "12: answered with a 10")
  check(#sent == 1 and sent[1]:sub(1, 7) == string.char(0xF0, 0x7D, 0x4D, 0x44, 0x10, Ch - 1, V)
        and sent[1]:sub(8, 7 + E6) == ext_of(1), "the 10: header, format, the extension")
  sent = {}
  inject { 0xF0, 0x43, 0x20 + Ch - 1, 0x00, 0xF7 }
  check(#sent == 2 and #sent[1] == 163 and sent[2] == ffi.string(want, synth.ExtDumpSize), "a DX7 dump request: the DX7 dump, then a 10")
  inject(dx7_dump(Ch, voice))
  sent = {}
  inject { 0xF0, 0x43, 0x20 + Ch - 1, 0x00, 0xF7 }
  check(#sent == 1 and #sent[1] == 163, "a DX7 voice: the DX7 dump alone")
  sent = {}
  inject { 0xF0, 0x7D, 0x4D, 0x44, 0x12, Ch - 1, 0xF7 }
  check(#sent == 1 and sent[1]:sub(8, 7 + E6) == string.rep("\0", E6), "12 for a DX7 voice: a 10 of zeros")

  -- 4. Refusals change nothing; a newer format; script SysEx off
  inject(ext_msg(0x10, Ch, V, ext, (sum(ext) + 1) % 128))
  inject(ext_msg(0x10, Ch, 0, ext))
  local short = { unpack(ext, 1, E6 - 1) }
  inject(ext_msg(0x10, Ch, V, short))
  check(not select(2, synth.voice_ext(1)), "10 refused: checksum, format 0, length")
  local wide = {}
  for op = 0, 5 do
    for i = 1, S do wide[#wide + 1] = ext[op * S + i] end
    wide[#wide + 1] = 99                        -- (a byte this format has not)
  end
  inject(ext_msg(0x10, Ch, V + 1, wide))
  check(ext_of(1) == ext_s, "a newer format: the bytes known")
  inject(dx7_dump(Ch, voice))
  local wider = {}
  for i = 1, 6 * (S + 1) do wider[i] = 0 end
  inject(ext_msg(0x10, Ch, V, wider))
  check(not select(2, synth.voice_ext(1)), "this format, but a byte more an operator: refused")
  -- format 1: 9 bytes an operator, the rest 0 (a voice's own, in OP1's, too)
  local v1ops = { [1] = { wave = "W5", eg_shift = 24, key_curve = 3, random_pitch = 2 }, [3] = ops[3] }
  local v1full = bytes_of(patch.ops_to_ext(v1ops), E6)
  local v1 = {}
  for op = 0, 5 do
    for i = 1, voices.ExtSizeV1 do v1[#v1 + 1] = v1full[op * S + i] end
  end
  inject(ext_msg(0x10, Ch, 1, v1))
  local want1 = patch.ops_to_ext { [1] = { wave = "W5", eg_shift = 24 }, [3] = ops[3] }
  check(ext_of(1) == ffi.string(want1, E6), "format 1: its 9 bytes an operator, the rest 0")
  inject(dx7_dump(Ch, voice))
  inject(ext_msg(0x10, Ch, 1, ext))
  check(not select(2, synth.voice_ext(1)), "format 1, but this format's length: refused")
  local enabled = scripts.sysex_enabled
  scripts.sysex_enabled = false
  inject(ext_msg(0x10, Ch, V, ext))
  scripts.sysex_enabled = enabled
  check(ext_of(1) == ext_s, "lua.script_sysex off: still taken")

  -- 5. A DX7 bank dump, then its extension (13): the bank's sidecar
  lfs.mkdir(Dir)
  for name in lfs.entries(Dir) do os.remove(Dir .. "/" .. name) end
  local saved_dir = voices.Dir
  voices.Dir = Dir
  local bank_ops = { [2] = ops, [32] = { [4] = { wave = "res", centre = 3, width = 15 } } }
  local bank_ext = {}
  for vn = 1, 32 do
    local e = bank_ops[vn] and bytes_of(patch.ops_to_ext(bank_ops[vn]), E6) or {}
    for i = 1, E6 do bank_ext[#bank_ext + 1] = e[i] or 0 end
  end
  inject(ext_msg(0x13, Ch, V, bank_ext))
  check(#list(Dir) == 0, "13 before any bank: nothing written")
  local packed = {}
  for i = 1, 32 do packed[i] = voices.pack(voice) end
  local data = { (table.concat(packed)):byte(1, -1) }
  inject(cat({ 0xF0, 0x43, Ch - 1, 0x09, 0x20, 0x00 }, data, { sum(data), 0xF7 }))
  inject(ext_msg(0x13, Ch, V, bank_ext))
  local files = list(Dir)
  check(#files == 2 and files[1]:match("_received%.ops%.lua$") and files[2]:match("_received%.syx$"),
        "a bank, then 13: the bank and its sidecar")
  local banks = voices.load(Dir)
  local bank = next(banks.file)
  local e2, e32 = voices.get_ext(banks, bank, 2), voices.get_ext(banks, bank, 32)
  check(e2 and ffi.string(e2, E6) == ext_s and e32 and e32[3 * S] == 19 and voices.get_ext(banks, bank, 1) == nil,
        "the sidecar: voices 2 and 32, the others none")

  -- 6. The bank asked for: what was received comes back, to the byte. (Asked of the bank just received: the last there is)
  local was, was2 = { synth.get(1, "bank"), synth.get(1, "voice") }, synth.get(2, "channel")
  synth.set(2, "channel", Ch)           -- (two TGs on the channel: one answers)
  local request = { 0xF0, 0x43, 0x20 + Ch - 1, 0x09, 0xF7 }
  synth.set(1, "bank", bank)
  sent = {}
  inject(request)
  check(synth.get(1, "bank") == bank and #sent == 2, "a bank request: two messages")
  local whole = string.char(unpack(cat({ 0xF0, 0x43, Ch - 1, 0x09, 0x20, 0x00 }, data, { sum(data), 0xF7 })))
  check(sent[1] == whole, "the bank dump as it was received")
  check(sent[2] == string.char(unpack(ext_msg(0x13, Ch, V, bank_ext))), "then its 13 as it was received")
  synth.set(1, "bank", 1)               -- (the test card's bank 1: a DX7's)
  sent = {}
  inject(request)
  check(#sent == 1 and #sent[1] == 4104, "a bank with no extension: the dump alone")
  local buf = ffi.new("uint8_t[?]", 4105, sent[1] or "")    -- (a string brings its 0)
  check(voices.check_bank_dump(buf, #(sent[1] or "")) == true, "a right header, length and checksum")
  check(sent[1] and voices.clean_name(sent[1]:sub(6 + 119, 6 + 128)) == synth.bank_voice_name(1, 1), "its first voice's name")
  synth.set(2, "channel", was2)
  synth.set(1, "bank", was[1])
  synth.set(1, "voice", was[2])
  for _, name in ipairs(files) do os.remove(Dir .. "/" .. name) end
  voices.Dir = saved_dir

  hooks.remove_owner("t_extsysex")
  for tg = 1, count do
    synth.voice_load(tg, saved[tg])
    synth.set(tg, "channel", channels[tg])
  end

  return checks.done()
end

return M
