-- voices.lua: DX7 voice banks (.syx files).
--
-- A bank is a file of 32 packed voices, found in SD:/sysex/voice and up to
-- three levels of subdirectories under it. The file name starts with the
-- bank number (1-based, up to 16384); the rest after "_" is the bank name:
--
--   SD:/sysex/voice/000001_rom1a.syx          bank 1, "rom1a"
--   SD:/sysex/voice/Yamaha/0002_rom1b.SYX     bank 2, "rom1b"
--
-- A file is the DX7 32-voice bulk dump: F0 43 0n 09 20 00, 4096 bytes of
-- voice data, checksum, F7 (a wrong checksum is logged, and the bank is
-- loaded all the same). Other SysEx messages before it are skipped (a
-- TX802 file has its additional voice data first). With headerless set, a
-- file of exactly 4096 bytes is taken as bare voice data. Hidden and system
-- files are skipped.
--
-- A voice can be stored into a bank (M.store), and a bank received over
-- MIDI saved as a new file (M.add); either is written as a plain bulk dump, but
-- for a file with more in it than its bank, whose other messages stay.
--
-- A bank may have a sidecar, a Lua file of the same name but ".ops.lua"
-- in the same directory, with the operators' extensions (waves, the
-- TX81Z's frequencies; notes/waves.md §6.3) of its voices that
-- have one, which a .syx cannot hold:
--
--   SD:/sysex/voice/000005_mybank.ops.lua
--   return { [3] = { [1] = { wave = "W5" }, [2] = { wave = "odd", amount = 40 } } }
--
-- by voice, then operator, each as a voice table's operator has them
-- (patch.lua). M.get_ext gives a voice's; M.store writes it. What else a bank has no room
-- for is by voice too, in voices: the operators that are on, if not all are (as a performance's
-- ops_on), and an algorithm of a script's (33-128; the .syx has the DX7's nearest):
--
--   return { voices = { [3] = { ops_on = 62, algorithm = 40 } } }
--
-- M.get_voice gives a voice with them. A bank
-- copied without its sidecar plays as a DX7 bank; a sidecar without its
-- bank is logged and ignored.
--
-- Banks are numbered from 1 (1 to M.MaxBank) and the voices of a bank
-- from 1 (1 to M.PerBank), as the files and the user number them.

local ffi = require "ffi"
local bit = require "bit"
local lfs = require "lfs"
local datafile = require "datafile"
local util = require "util"
local log = util.logger("voices")
-- Fault is required where used: the host's tools load this module.
-- Patch, voices_rom and waves are required where used: the boot does not
-- load patch or voices_rom, and waves requires this module where used.
-- (Native too, for the host tools, which load this module with a stub.)

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift

local M = {}

M.MaxBank = 16384               -- the highest bank number (14 bits of bank select, from 1)
M.PerBank = 32
M.PackedSize = 128
M.VoiceSize = 156               -- unpacked
M.Fixed = { VoiceSize = true }          -- (the DX7's: modules may not set it)
-- Where things are in an unpacked voice (the DX7's VCED order): 6
-- operators of OpSize bytes, OP6 first (op k of 1..6 at (6 - k) * OpSize),
-- then the voice's own parameters from Common (the pitch EG, the
-- algorithm, ...), the name, and the operators on (bit 5: OP1 ... bit 0: OP6)
M.OpSize = 21
M.Common = 126                  -- the pitch EG rates and levels: 8 bytes
M.Algorithm = 134
M.Feedback = 135
M.NameOffset, M.NameSize = 145, 10
M.OpsOn = 155
M.AllOps = 0x3F                 -- the operators on: all six
M.BankSize = 4096               -- voice data of a bank
M.FileSize = 4104               -- with header and footer
M.VoiceDumpSize = 163           -- a single voice dump: header, 155 bytes, checksum, F7
M.MaxFileSize = 65536           -- the most read of a file (to find the bank in)
M.MaxSubDirs = 3
M.Dir = "SD:/sysex/voice"
M.SidecarSuffix = ".ops.lua"
M.DefaultName = "NO NAME"
M.BuiltInName = "ROM"           -- bank 1 when it has no file (voices_rom.lua)
M.DefaultVoiceName = "INIT VOICE"
M.EmptyName = "EMPTY     "     -- a place of a bank with no voice in it (the menus pass over it)
M.Favourites = "Favourites"     -- the banks M.keep puts voices in: their name, or its beginning

-- The voice used for banks and voices that do not exist (unpacked)
M.InitVoice = string.char(
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,   -- OP6
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,   -- OP5
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,   -- OP4
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,   -- OP3
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,   -- OP2
  99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 99, 00, 01, 00, 07,   -- OP1
  99, 99, 99, 99, 50, 50, 50, 50,               -- pitch EG rates and levels
  00, 00, 01,                           -- algorithm, feedback, osc sync
  35, 00, 00, 00, 01, 00,                       -- LFO speed, delay, PMD, AMD, sync, wave
  03, 24,                                       -- pitch mod sensitivity, transpose
  73, 78, 73, 84, 32, 86, 79, 73, 67, 69)       -- "INIT VOICE"

-- The largest value of each unpacked byte (0..155): the engine's, which it
-- holds every byte loaded or written to (CToneGenerator::VoiceByteMax)
local maxes = {}
do
  local native = require "native"
  for i = 0, M.VoiceSize - 1 do maxes[i] = native.md_voice_byte_max(i) end
end
M.Max = maxes                   -- [i] = the largest value of unpacked byte i

-- The voice's parameters as bytes, one row each, for patch.lua's tables, dx7store.lua and
-- the menus' formats: { name, offset, kind = , format = , random = }. (Their ranges, defaults
-- and labels: dexed.lua)
--   offset  the byte: an operator's within its OpSize bytes (M.OpEnable:
--           its bit of the operators on), the voice's own in the voice
--   kind    how patch.lua's tables have it: nil a number (0 to M.Max);
--           "bool"; "wave", "curve", "mode": a name; "detune": -7..7
--           (kept 0..14); "plus1": from 1; "transpose": -24..24 (kept
--           0..48); "eg": one of the rates or levels lists; "on": the
--           operator's bit
--   format  how the menus show it (menus.Format); nil: a number
--   random  the menus' Randomize: { lo, hi }, a value, or fn(random)
M.OpEnable = M.OpSize           -- (past an operator's bytes)
M.OpFields = {
  { "rate1", 0, kind = "eg", random = { 20, 99 } },
  { "rate2", 1, kind = "eg", random = { 20, 99 } },
  { "rate3", 2, kind = "eg", random = { 20, 99 } },
  { "rate4", 3, kind = "eg", random = { 20, 99 } },
  { "level1", 4, kind = "eg", random = { 40, 99 } },
  { "level2", 5, kind = "eg", random = { 40, 99 } },
  { "level3", 6, kind = "eg", random = { 40, 99 } },
  { "level4", 7, kind = "eg", random = 0 },
  { "breakpoint", 8, format = "breakpoint", random = { 0, 99 } },
  { "left_depth", 9, random = { 0, 40 } },
  { "right_depth", 10, random = { 0, 40 } },
  { "left_curve", 11, kind = "curve", format = "curve", random = { 0, 3 } },
  { "right_curve", 12, kind = "curve", format = "curve", random = { 0, 3 } },
  { "rate_scaling", 13, random = { 0, 4 } },
  { "amp_mod_sens", 14, random = { 0, 1 } },
  { "velocity_sens", 15, random = { 0, 5 } },
  { "level", 16, random = { 60, 99 } },
  { "mode", 17, kind = "mode", format = "osc_mode",
    random = function(r) return r(1, 10) == 1 and 1 or 0 end },         -- mostly ratio
  { "coarse", 18, format = "op_coarse", random = { 0, 8 } },
  { "fine", 19, format = "op_fine",
    random = function(r) return r(1, 4) == 1 and r(0, 99) or 0 end },
  { "detune", 20, kind = "detune", format = "detune", random = { 4, 10 } },
  { "on", M.OpEnable, kind = "on", format = "on_off", random = 1 },
}
M.VoiceFields = {
  { "pitch_eg.rate1", 126, kind = "eg", random = 99 },   -- (the pitch EG flat)
  { "pitch_eg.rate2", 127, kind = "eg", random = 99 },
  { "pitch_eg.rate3", 128, kind = "eg", random = 99 },
  { "pitch_eg.rate4", 129, kind = "eg", random = 99 },
  { "pitch_eg.level1", 130, kind = "eg", random = 50 },
  { "pitch_eg.level2", 131, kind = "eg", random = 50 },
  { "pitch_eg.level3", 132, kind = "eg", random = 50 },
  { "pitch_eg.level4", 133, kind = "eg", random = 50 },
  { "algorithm", M.Algorithm, kind = "plus1", format = "algorithm",
    random = { 0, 31 } },               -- (the DX7's: those past them are what scripts define)
  { "feedback", M.Feedback },
  { "osc_sync", 136, kind = "bool", format = "on_off", random = 1 },
  { "lfo.speed", 137, random = { 10, 50 } },
  { "lfo.delay", 138, random = { 0, 40 } },
  { "lfo.pitch_depth", 139, random = { 0, 10 } },
  { "lfo.amp_depth", 140, random = { 0, 10 } },
  { "lfo.sync", 141, kind = "bool", format = "on_off", random = 0 },
  { "lfo.wave", 142, kind = "wave", format = "lfo_wave", random = { 0, 5 } },
  { "pitch_mod_sens", 143, random = { 0, 3 } },
  { "transpose", 144, kind = "transpose", format = "transpose", random = 24 },
}
-- An operator's extension (notes/waves.md §5): ExtSize bytes per
-- operator past the DX7's voice, kept by the engine (md_tg_op_ext_set), OP1
-- first, every byte 0 for a DX7 operator. A DX7 voice load sets them all
-- to 0. The rows are as OpFields', the offset in the operator's
-- ExtSize bytes, with max (0 to it: checked against the engine's below)
-- and ext = true; patch.lua's tables name them as name
-- says ("tx81z.coarse": the operator's tx81z = { coarse = }).
M.ExtSize = 13
M.ExtVersion = 2                -- the format (SysEx and files say which): 1 had
                                -- bytes 0-8 (read with the rest 0)
M.ExtSizeV1 = 9
M.ExtFields = {
  { "wave", 0, max = 127, format = "op_wave" },
  { "p1", 1, max = 99 },                       -- the wave's parameters (waves.lua: they
  { "p2", 2, max = 99 },                       -- have names, as voice tables give them)
  { "amount_velocity", 3, max = 7 },
  { "tx81z.mode", 4, max = 2, format = "freq_system" },
  { "tx81z.coarse", 5, max = 63, format = "tx81z_freq" },
  { "tx81z.fine", 6, max = 15, format = "tx81z_freq" },
  { "tx81z.range", 7, max = 7, format = "tx81z_range" },
  { "eg_shift", 8, max = 3, format = "eg_shift" },
  { "key_curve", 9, max = 16, format = "key_curve" },     -- (version 2)
}
-- The voice's own fields in the extension (version 2): in OP1's block (the
-- other operators' bytes there stay 0, unused). Rows as VoiceFields', the
-- offset in OP1's ExtSize bytes, ext = true and voice = true; a voice
-- table has them at its top (patch.lua), an extension's ops table in its
-- [1]
M.VoiceExtFields = {
  { "random_pitch", 10, max = 7 },                     -- (TX802: 0-7)
  { "pitch_eg_range", 11, max = 3, format = "peg_range" },  -- (DX7II)
  { "pitch_eg_velocity", 12, max = 1, format = "on_off" },
}
-- The extension's fields by offset; M.ExtParam[slot]: a wave's parameter
-- slot's (waves.lua: 1 or 2)
M.ExtWave, M.ExtP1, M.ExtP2, M.ExtAmountVelocity = 0, 1, 2, 3
M.ExtFreqSystem, M.ExtCoarse, M.ExtFine, M.ExtRange, M.ExtEgShift = 4, 5, 6, 7, 8
M.ExtKeyCurve, M.ExtRandomPitch, M.ExtPegRange, M.ExtPegVelocity = 9, 10, 11, 12
M.ExtParam = { M.ExtP1, M.ExtP2 }
do
  local native = require "native"
  local function check(f)
    f.ext = true
    local max = native.md_op_ext_max(f[2])      -- (the host tools' stub: 0)
    assert(max == 0 or max == f.max, "voices.lua: " .. f[1] .. ": its max is not the engine's (Dexed::getOpExtMax)")
  end
  for _, f in ipairs(M.ExtFields) do check(f) end
  for _, f in ipairs(M.VoiceExtFields) do check(f) f.voice = true end
end

-- The rows by name, and the voice's by offset: M.OpField[name] (an
-- operator's extension's too), M.VoiceField[name], M.FieldAt[offset]
M.OpField, M.VoiceField, M.FieldAt = {}, {}, {}
for _, f in ipairs(M.OpFields) do M.OpField[f[1]] = f end
for _, f in ipairs(M.ExtFields) do M.OpField[f[1]] = f end
for _, f in ipairs(M.VoiceFields) do M.VoiceField[f[1]] = f; M.FieldAt[f[2]] = f end
for _, f in ipairs(M.VoiceExtFields) do M.VoiceField[f[1]] = f end

-- The DX7 checksum of n bytes of data (a uint8_t pointer, or a string;
-- default: all of the string) from index first (from 0, default 0): the
-- two's complement of the sum, 7 bits
function M.checksum(data, first, n)
  first, n = first or 0, n or #data
  if type(data) == "string" then data = ffi.cast("const uint8_t *", data) end
  local sum = 0
  for i = first, first + n - 1 do sum = sum - data[i] end
  return band(sum, 0x7F)
end
local checksum = M.checksum

-- The headers of a DX7 single voice dump and a 32-voice bank dump, as
-- bytes: F0 43 0n 00 01 1B and F0 43 0n 09 20 00 (n: the channel, 0-15)
function M.voice_header(n) return 0xF0, 0x43, n, 0x00, 0x01, 0x1B end
function M.bank_header(n) return 0xF0, 0x43, n, 0x09, 0x20, 0x00 end

-- Whether msg (a uint8_t pointer, n bytes, from F0 to F7) is a DX7 single
-- voice dump with a right checksum: true, or nil and why not
function M.check_voice_dump(msg, n)
  if n ~= M.VoiceDumpSize or msg[0] ~= 0xF0 or msg[n - 1] ~= 0xF7 then return nil, "not a single voice dump" end
  if msg[1] ~= 0x43 then return nil, "vendor not Yamaha" end
  if band(msg[3], 0x7F) ~= 0 then return nil, "not a voice bulk upload" end
  if bor(lshift(msg[4], 7), msg[5]) ~= 0x9B then return nil, "wrong voice bulk upload length" end
  if checksum(msg, 6, M.OpsOn) ~= msg[n - 2] then return nil, "voice checksum error" end
  return true
end

-- The same for a 32-voice bank dump, but for its F0 (its header, as synth.sysex_kind has it)
function M.check_bank_dump(msg, n)
  if n ~= M.FileSize or msg[1] ~= 0x43 or band(msg[3], 0x7F) ~= 9 then return nil, "not a bank bulk upload" end
  if bor(lshift(msg[4], 7), msg[5]) ~= M.BankSize then return nil, "wrong bank bulk upload length" end
  if checksum(msg, 6, M.BankSize) ~= msg[n - 2] then return nil, "bank checksum error" end
  return true
end

-- An unpacked voice from text, "AB 01 ..." (M.VoiceSize bytes as hex, as a
-- performance's voice_data has them), into out (new if nil); nil if the
-- text is not that
function M.from_hex(text, out)
  local v, i = out or ffi.new("uint8_t[?]", M.VoiceSize), 0
  for byte in text:gmatch("%S+") do
    if i >= M.VoiceSize or not byte:match("^%x%x$") then return nil end
    v[i] = tonumber(byte, 16)
    i = i + 1
  end
  return i == M.VoiceSize and v or nil
end

-- A field's largest value (the operator mask's bit: 1)
function M.field_max(f)
  if f.kind == "on" then return 1 end
  if f.ext then
    if f[2] == M.ExtWave then return require("waves").max_id() end
    return f.max
  end
  return maxes[f[2]]            -- (an operator's: OP6's byte, as every operator's)
end

local voice_buffer = ffi.new("uint8_t[?]", M.VoiceSize)

-- Unpacks the 128-byte voice at offset (0-based) of the string packed into
-- out (M.VoiceSize bytes, new if nil). A packed field is masked to its width
-- (as a DX7 and Dexed read it: some banks have junk in the spare bits),
-- then each value is limited to its maximum.
-- See https://github.com/bwhitman/learnfm/blob/master/dx7db.py
function M.unpack(packed, offset, out)
  out = out or ffi.new("uint8_t[?]", M.VoiceSize)
  local p = ffi.cast("const uint8_t *", packed) + (offset or 0)
  local o = out
  for op = 0, 5 do
    local i, j = op * 21, op * 17
    for k = 0, 10 do o[i + k] = p[j + k] end
    local curves = p[j + 11]
    o[i + 11] = band(curves, 3)
    o[i + 12] = band(rshift(curves, 2), 3)
    local detune_rs = p[j + 12]
    o[i + 13] = band(detune_rs, 7)
    o[i + 20] = rshift(detune_rs, 3)
    local kvs_ams = p[j + 13]
    o[i + 14] = band(kvs_ams, 3)
    o[i + 15] = band(rshift(kvs_ams, 2), 7)
    o[i + 16] = p[j + 14]
    local coarse_mode = p[j + 15]
    o[i + 17] = band(coarse_mode, 1)
    o[i + 18] = band(rshift(coarse_mode, 1), 31)
    o[i + 19] = p[j + 16]
  end
  for k = 0, 7 do o[126 + k] = p[102 + k] end
  o[M.Algorithm] = band(p[110], 31)
  o[135] = band(p[111], 7)
  o[136] = band(rshift(p[111], 3), 1)
  for k = 0, 3 do o[137 + k] = p[112 + k] end
  local lfo = p[116]
  o[141] = band(lfo, 1)
  o[142] = band(rshift(lfo, 1), 7)
  o[143] = rshift(lfo, 4)
  for k = 0, 10 do o[144 + k] = p[117 + k] end
  o[M.OpsOn] = M.AllOps
  for k = 0, M.VoiceSize - 1 do
    if o[k] > maxes[k] then o[k] = maxes[k] end
  end
  return out
end

-- Packs the unpacked voice (M.VoiceSize bytes) into 128 bytes (a string): the
-- inverse of M.unpack (the operators-on byte is not packed)
function M.pack(v)
  local p = {}
  for op = 0, 5 do
    local i, j = op * 21, op * 17
    for k = 0, 10 do p[j + k] = v[i + k] end
    p[j + 11] = bor(band(v[i + 11], 3), lshift(band(v[i + 12], 3), 2))
    p[j + 12] = bor(band(v[i + 13], 7), lshift(band(v[i + 20], 15), 3))
    p[j + 13] = bor(band(v[i + 14], 3), lshift(band(v[i + 15], 7), 2))
    p[j + 14] = v[i + 16]
    p[j + 15] = bor(band(v[i + 17], 1), lshift(band(v[i + 18], 31), 1))
    p[j + 16] = v[i + 19]
  end
  for k = 0, 8 do p[102 + k] = v[126 + k] end
  if v[M.Algorithm] > 31 then           -- a script's (33-128): a bank holds 1-32
    p[110] = require("algorithms").fallback(v[M.Algorithm] + 1) - 1
  end
  p[111] = bor(band(v[135], 7), lshift(band(v[136], 1), 3))
  for k = 0, 3 do p[112 + k] = v[137 + k] end
  p[116] = bor(band(v[141], 1), lshift(band(v[142], 7), 1), lshift(band(v[143], 7), 4))
  for k = 0, 10 do p[117 + k] = v[144 + k] end
  local bytes = {}
  for k = 0, M.PackedSize - 1 do bytes[k + 1] = string.char(band(p[k], 0x7F)) end
  return table.concat(bytes)
end

-- The bank number at the start of a file name, as sscanf "%u" reads it
-- (spaces and a sign before the digits are allowed)
local function scan_number(name)
  local sign, digits = name:match("^%s*([+-]?)(%d+)")
  if not digits then return nil end
  local n = tonumber(digits)
  if sign == "-" then n = -n end
  return n
end

-- The voice data of the first bank bulk dump in data (a string): the
-- 4096 bytes, the checksum byte and where in data they begin (from 1), or nil. A
-- dump starts at the file's start or after another message's F7.
local BankHeader = { M.bank_header(0) }
function M.find_bank(data)
  local at = 1
  while at + M.FileSize - 1 <= #data do
    local b1, b2, b3, b4, b5, b6 = data:byte(at, at + 5)
    if b1 == BankHeader[1] and b2 == BankHeader[2] and b3 < 0x10 and b4 == BankHeader[4]
       and b5 == BankHeader[5] and b6 == BankHeader[6] and data:byte(at + M.FileSize - 1) == 0xF7 then
      return data:sub(at + 6, at + 5 + M.BankSize), data:byte(at + M.FileSize - 2), at + 6
    end
    if b1 ~= 0xF0 then return nil end
    local stop = data:find("\247", at + 1, true)        -- this message's F7
    if not stop then return nil end
    at = stop + 1
  end
  return nil
end

-- Every voice dump in data (a string), in order: { { at = where its voice data begins (from
-- 0), packed = true: a bank's 32 (else one voice's, not packed) }, ... }. headerless: data of a
-- bank's size with no header is one. Anything else between them is passed over.
local VoiceHeader = { M.voice_header(0) }
function M.dumps(data, headerless)
  local list = {}
  if headerless and #data == M.BankSize and data:byte(1) ~= 0xF0 then return { { at = 0, packed = true } } end
  local function is(header, at)
    for i, b in ipairs(header) do
      local x = data:byte(at + i - 1)
      if i == 3 then                    -- (the channel)
        if not x or x > 0x0F then return false end
      elseif x ~= b then return false end
    end
    return true
  end
  local at = data:find("\240", 1, true)
  while at do
    local size = is(BankHeader, at) and M.FileSize or is(VoiceHeader, at) and M.VoiceDumpSize or nil
    -- (its F7 where it should be; at the data's end it may be missing, or its checksum too)
    local rest = #data - at + 1
    if size and (data:byte(at + size - 1) == 0xF7 or rest < size and rest >= size - 2) then
      list[#list + 1] = { at = at + 5, packed = size == M.FileSize }
      at = data:find("\240", at + size, true)
    else
      at = data:find("\240", at + 1, true)
    end
  end
  return list
end

-- Loads one bank file; returns its voice data (4096 bytes), or nil, and why
-- if the file could not be read (else it is not a bank); then the file's text, and
-- where in it they begin, if it is a dump. warn: for a wrong checksum.
local function read_bank(path, headerless, warn)
  local f, err = io.open(path, "rb")
  if not f then return nil, err or "cannot be opened" end
  local data
  data, err = f:read(M.MaxFileSize)
  f:close()
  if not data and err then return nil, err end
  data = data or ""
  local voices, sum, at = M.find_bank(data)
  if voices then
    if checksum(voices) ~= sum then
      warn("%s: checksum error (loaded all the same)", path)
    end
    return voices, nil, data, at
  end
  if headerless and #data == M.BankSize then
    return data
  end
  return nil
end

-- Scans dir (default M.Dir) for banks. Returns a table:
--   data[bank]      the voice data (4096 bytes, packed) of each bank, read
--                   from its file when first asked for (so the boot does
--                   not read every bank)
--   file[bank]      its file name (without the directory)
--   dir[bank]       its directory
--   highest         the highest bank number (0 if none)
--   count           the number of banks
--   log             warnings, in order
-- A file too small to hold a bank is left out here. One that turns out
-- not to hold a bank when it is read is logged then and left out from
-- then on.
function M.load(dir, headerless)
  dir = dir or M.Dir
  -- (taken: every bank number a .syx file on the card has, a bank or not, or a
  -- sidecar: M.add gives none of them)
  local banks = { data = {}, file = {}, dir = {}, highest = 0, count = 0, log = {}, taken = {} }
  local listed = false
  local function warn(fmt, ...)
    local line = fmt:format(...)
    banks.log[#banks.log + 1] = line
    if listed then log.warn("%s", line) end      -- a bank read after the boot's log
  end
  banks.warn = warn                     -- (a sidecar's, read later)
  banks.headerless = headerless         -- (M.store's read)
  local function holds_bank(size)
    return size >= M.FileSize or (headerless and size == M.BankSize)
  end

  local sidecars = {}           -- { path, name, bank }
  local unnumbered, first_unnumbered = 0, nil
  local function load_entry(path, name, attrs, depth)
    if band(attrs.attrib, 6) ~= 0 then return end       -- hidden, system
    -- a bank or sidecar a reset left as its .md-old only (a store cut short
    -- between datafile.replace's renames): put back, and listed
    local base = nil
    if attrs.mode == "file" then
      base = datafile.recover_old(path, name)
      if base == false then return end  -- (a leftover, removed)
    end
    if base then
      warn("%s/%s: put back (a store was cut short)", path, base)
      return load_entry(path, base, attrs, depth)
    end
    local suffix = #M.SidecarSuffix
    if attrs.mode == "file" and #name > suffix and name:sub(-suffix):lower() == M.SidecarSuffix then
      -- (one whose bank is gone would be the next bank's of that name)
      local bank = scan_number(name)
      if bank then banks.taken[bank] = true end
      sidecars[#sidecars + 1] = { path, name, bank }
      return
    end
    local bank = #name >= 5 and name:sub(-4):lower() == ".syx" and scan_number(name)
    if not bank then
      if attrs.mode == "directory" then
        if depth >= M.MaxSubDirs then
          warn("%s: too many nested subdirectories (%d at most)", name, M.MaxSubDirs)
          return
        end
        local ok, err = lfs.each(path .. "/" .. name, function(entry, a)
          load_entry(path .. "/" .. name, entry, a, depth + 1)
        end)            -- (a card error: the banks read before it)
        if not ok then warn("%s", err) end
      elseif name:sub(-4):lower() == ".syx" then        -- (perhaps a thousand: said together)
        unnumbered = unnumbered + 1
        first_unnumbered = first_unnumbered or name
      else
        warn("%s: not a bank's file name (NNN_name.syx)", name)
      end
      return
    end

    if bank < 1 or bank > M.MaxBank then
      warn("bank %d: not a bank number (1-%d)", bank, M.MaxBank)
      return
    end
    banks.taken[bank] = true
    if banks.data[bank] then
      warn("bank %d: already loaded", bank)
      return
    end

    if attrs.mode == "file" and holds_bank(attrs.size) then
      banks.file[bank] = name
      banks.dir[bank] = path
      if bank > banks.highest then banks.highest = bank end
      banks.count = banks.count + 1
    elseif attrs.mode == "file" then
      warn("%s/%s: not a bank (size or format)", path, name)
    end
  end

  -- A bank is read when first asked for; one that is not a bank is
  -- taken out of the list (one that cannot be read now is not: its init
  -- voices are played, and it is read again when next asked for)
  local unread = {}
  setmetatable(banks.data, { __index = function(data, index)
    local name = banks.file[index]
    if not name then return nil end
    local path = banks.dir[index] .. "/" .. name
    local voices, err = read_bank(path, headerless, warn)
    if voices then
      rawset(data, index, voices)
      return voices
    end
    if err then
      if not unread[index] then warn("%s: cannot be read: %s", path, err) end
      unread[index] = true
      return nil
    end
    warn("%s: not a bank (size or format)", path)
    banks.file[index], banks.dir[index] = nil, nil
    banks.count = banks.count - 1
    if index == banks.highest then
      banks.highest = 0
      for i in pairs(banks.file) do
        if i > banks.highest then banks.highest = i end
      end
    end
    return nil
  end })

  if lfs.attributes(dir, "mode") ~= "directory" then
    warn("%s: no such directory", dir)
    return banks
  end
  local ok, err = lfs.each(dir, function(name, attrs) load_entry(dir, name, attrs, 0) end)
  if not ok then warn("%s", err) end
  if unnumbered > 0 then
    require("fault").warn("voices", ("%d file%s in %s with no bank number (NNN_name.syx), %s the first: SD:/sysex/library takes any name")
      :format(unnumbered, unnumbered == 1 and "" or "s", dir, first_unnumbered))
  end
  -- each sidecar beside its bank, by the same name
  banks.sidecar, banks.ops = {}, {}
  for _, s in ipairs(sidecars) do
    local path, name, bank = s[1], s[2], s[3]
    local file = bank and banks.file[bank]
    if file and banks.dir[bank] == path
       and file:sub(1, -5):lower() == name:sub(1, -#M.SidecarSuffix - 1):lower() then
      banks.sidecar[bank] = name
    else
      warn("%s/%s: no bank of that name beside it (ignored)", path, name)
    end
  end
  listed = true
  return banks
end

-- The sidecar's path of a bank's file
local function sidecar_path(dir, file)
  return dir .. "/" .. file:sub(1, -5) .. M.SidecarSuffix
end

-- A sidecar file's table; or nil and why, and true if it cannot be read now
local function run_sidecar(path)
  local f, why = io.open(path, "rb")
  local source
  if f then
    source, why = f:read(M.MaxFileSize)
    f:close()
  end
  if not source and why then return nil, ("%s: cannot be read: %s"):format(path, why), true end
  local t, err = datafile.run(source or "", path, {})
  if not t then return nil, ("%s: %s"):format(path, err) end
  return t
end

local function is_voice(v) return type(v) == "number" and v >= 1 and v <= M.PerBank and v == math.floor(v) end

-- What a sidecar's table has: { [voice] = ops }, { [voice] = { ops_on =, algorithm = } }, and
-- what is not valid, as it is, each said by warn
local function parse_sidecar(t, path, warn)
  local ops, own, refused = {}, {}, {}
  local patch = require "patch"
  for v, o in pairs(t) do
    if v == "voices" and type(o) == "table" then
      for n, x in pairs(o) do
        if is_voice(n) and type(x) == "table" then own[n] = x
        else warn("%s: voices[%s]: not a voice (1-%d) and a table", path, tostring(n), M.PerBank) end
      end
    elseif not is_voice(v) then
      warn("%s: [%s]: not a voice (1-%d)", path, tostring(v), M.PerBank)
      refused[v] = o
    else
      local ext, why = patch.ops_to_ext(o)
      if ext then ops[v] = o
      else
        warn("%s: voice %d: %s", path, v, why)
        refused[v] = o
      end
    end
  end
  return ops, own, refused
end

-- The voice's bytes with what the sidecar has of its own (own's: nil: nothing). An algorithm
-- that no script has defined is left out: the .syx has the DX7's nearest
function M.put_own(bytes, x)
  if not x then return bytes end
  local on, algorithm = x.ops_on, x.algorithm
  if type(on) == "number" and on >= 1 and on <= M.AllOps then bytes[M.OpsOn] = on end
  if type(algorithm) == "number" and algorithm > 32 and algorithm <= 128 and require("algorithms").defined[algorithm] then
    bytes[M.Algorithm] = algorithm - 1
  end
  return bytes
end

-- What the sidecar is to have of a voice's bytes, or nil (ops_on 0 is a dump's, which does not say).
-- unknown: the algorithm that it has in the bank, of a script that is not loaded (M.unknown_algorithm)
local function own_of(bytes, unknown)
  local on, algorithm = bytes[M.OpsOn], bytes[M.Algorithm]
  if on == 0 or on == M.AllOps then on = nil end
  algorithm = algorithm > 31 and algorithm + 1 or unknown
  return (on or algorithm) and { ops_on = on, algorithm = algorithm } or nil
end

-- The sidecar of a bank's file anywhere (the library's: library.lua), its text: { [voice] = ops }
-- and { [voice] = { ops_on =, algorithm = } }, those that are valid
function M.read_sidecar(text, name)
  local t, why = datafile.run(text, name, {})
  if not t then
    log.warn("%s: %s", name, why)
    return {}, {}
  end
  return parse_sidecar(t, name, log.warn)
end

-- A bank's sidecar, read when first asked for: { [voice] = ops }, {} if
-- it has none; {} and why if it cannot be read (it is read again when next
-- asked for) or is not valid. A voice's entry that is not valid is logged and left out.
local function bank_ops(banks, bank)
  banks.ops = banks.ops or {}
  local ops = banks.ops[bank]
  if ops then return ops end
  ops = {}
  banks.ops[bank] = ops
  banks.refused = banks.refused or {}   -- { [bank] = { [voice] = what the sidecar has, not valid } }
  banks.refused[bank] = {}
  banks.own = banks.own or {}           -- { [bank] = { [voice] = { ops_on =, algorithm = } } }
  banks.own[bank] = {}
  local name = banks.sidecar and banks.sidecar[bank]
  if not name then return ops end
  local path = banks.dir[bank] .. "/" .. name
  local warn = banks.warn
  local t, why, unread = run_sidecar(path)
  if not t then
    warn("%s", why)
    if unread then banks.ops[bank] = nil end
    return ops, why
  end
  banks.ops[bank], banks.own[bank], banks.refused[bank] = parse_sidecar(t, path, warn)
  return banks.ops[bank]
end

-- A voice's operators' extension from its bank's sidecar (6 * M.ExtSize
-- bytes, OP1 first, into out or a new buffer), or nil if it has none
function M.get_ext(banks, bank, voice, out)
  if not banks.file[bank] then return nil end
  local o = bank_ops(banks, bank)[voice]
  if not o then return nil end
  local ext = require("patch").ops_to_ext(o)
  if out and ext then ffi.copy(out, ext, 6 * M.ExtSize) return out end
  return ext
end

-- The same as the sidecar has it: { [operator] = { wave = , ... } }, or nil
function M.get_ops(banks, bank, voice)
  return banks.file[bank] and bank_ops(banks, bank)[voice] or nil
end

-- The algorithm a voice has in its bank that no script has defined (put_own left it out), or nil
function M.unknown_algorithm(banks, bank, voice)
  if not banks.file[bank] then return nil end
  bank_ops(banks, bank)
  local own = banks.own[bank][voice]
  local n = own and own.algorithm
  if type(n) == "number" and n > 32 and n <= 128 and n % 1 == 0 and not require("algorithms").defined[n] then return n end
end

-- A sidecar's text: { [voice] = ops }, in order, then what was not valid in the one
-- it replaces (refused: a newer version's, say), as it was, and the voices' own
local function sidecar_text(ops, refused, own)
  local voices = {}
  for v in pairs(ops) do voices[#voices + 1] = v end
  table.sort(voices)
  local out = { "-- The operators' extensions of this bank's voices (MiniDexed: the",
          "-- waves, the TX81Z's frequencies): [voice] = { [operator] = ... }", "return {" }
  for _, v in ipairs(voices) do
    out[#out + 1] = ("  [%d] = {"):format(v)
    for op = 1, 6 do
      if ops[v][op] then
        out[#out + 1] = ("    [%d] = %s,"):format(op, datafile.serialize(ops[v][op], "    "))
      end
    end
    out[#out + 1] = "  },"
  end
  for v, o in pairs(refused or {}) do
    local ok, text = pcall(datafile.serialize, o, "  ")
    if ok and ops[v] == nil then out[#out + 1] = ("  %s = %s,"):format(datafile.key_text(v), text) end
  end
  if next(own) ~= nil then              -- (the operators on, an algorithm of a script's)
    out[#out + 1] = "  voices = {"
    for v = 1, M.PerBank do
      if own[v] then out[#out + 1] = ("    [%d] = %s,"):format(v, datafile.serialize(own[v], "    ")) end
    end
    out[#out + 1] = "  },"
  end
  out[#out + 1] = "}\n"
  return table.concat(out, "\n")
end

-- Reads every bank not read yet (as the boot did before banks were read
-- when first asked for): the warnings go to banks.log
function M.load_all(banks)
  local indices = {}
  for i in pairs(banks.file) do indices[#indices + 1] = i end
  table.sort(indices)
  for _, i in ipairs(indices) do local _ = banks.data[i] end
  return banks
end

-- The name after "NNN_" in the file name, without ".syx", spaces and all
-- (cut to 30 characters); M.BuiltInName for bank 1 without a file
function M.bank_name(banks, index)
  local file = banks.file[index]
  if file and #file > 4 then
    local rest = file:sub(1, -5):match("^%s*[+-]?%d+_%s*(.-)%s*$")
    if rest and rest ~= "" then return rest:sub(1, 30) end
  elseif index == 1 and not file then
    return M.BuiltInName
  end
  return M.DefaultName
end

-- A name's characters as they are shown: up to a NUL, a control character or a byte above 126 as
-- a space (an ESC would reach the display as a command)
local function clean(name) return (name:match("^[^%z]*"):gsub("[\1-\31\127-\255]", " ")) end
M.clean_name = clean

-- The voice's name (M.NameSize characters, up to a NUL), as get_voice
-- gives the voice: bank 1 without a file is the built-in bank's
function M.voice_name(banks, bank, voice)
  if voice < 1 or voice > M.PerBank then return M.DefaultVoiceName end
  local data = banks.data[bank]
  if data then
    local at = voice * M.PackedSize - M.NameSize
    return clean(data:sub(at + 1, at + M.NameSize))
  elseif bank == 1 then
    local hex = require("voices_rom")[voice]
    local at = 2 * M.NameOffset
    return clean(hex:sub(at + 1, at + 2 * M.NameSize):gsub("%x%x",
      function(h) return string.char(tonumber(h, 16)) end))
  end
  return M.DefaultVoiceName
end

local rom
local function rom_voice(voice, out)
  rom = rom or require "voices_rom"
  local hex = rom[voice]
  for k = 0, M.VoiceSize - 1 do
    out[k] = tonumber(hex:sub(2 * k + 1, 2 * k + 2), 16)
  end
  return out
end

-- The unpacked voice (M.VoiceSize bytes, into out or a shared buffer).
-- Bank 1 without a file is the built-in bank; anything else that does
-- not exist is the init voice.
function M.get_voice(banks, bank, voice, out)
  out = out or voice_buffer
  if bank >= 1 and bank <= M.MaxBank and voice >= 1 and voice <= M.PerBank then
    local data = banks.data[bank]
    if data then
      M.unpack(data, (voice - 1) * M.PackedSize, out)
      if banks.file[bank] then
        bank_ops(banks, bank)
        M.put_own(out, banks.own[bank] and banks.own[bank][voice])
      end
      return out
    elseif bank == 1 then
      return rom_voice(voice, out)
    end
  end
  ffi.copy(out, M.InitVoice, M.VoiceSize)
  return out
end

-- A bank's voice data as a DX7 bank dump (M.FileSize bytes, a string), for channel n (0-15)
local function dump_of(data, n)
  return string.char(M.bank_header(n)) .. data .. string.char(checksum(data)) .. "\247"
end

-- Writes a bank's voice data as a bulk dump file; true, or nil and an error. text, at: the file
-- as it is, and where its bank is in it: what else it has (another bank, a DX7II's messages) stays;
-- ready: datafile.write's
local function write_bank(path, data, text, at, ready)
  if text and #text > M.FileSize then
    return datafile.write(path, text:sub(1, at - 1) .. data .. string.char(checksum(data)) .. text:sub(at + M.BankSize + 1), ready)
  end
  return datafile.write(path, dump_of(data, 0), ready)
end

-- The voice data of a bank with no file: the built-in bank's, or init voices
local function made(banks, bank)
  local out, parts = ffi.new("uint8_t[?]", M.VoiceSize), {}
  for v = 1, M.PerBank do
    parts[v] = M.pack(M.get_voice(banks, bank, v, out))
  end
  return table.concat(parts)
end

-- A bank as a DX7 bank dump (a string), as its voices are played
function M.bank_dump(banks, bank, n) return dump_of(banks.data[bank] or made(banks, bank), n) end

-- The voice data of a bank as it is now: its file's (read again: it may
-- have come over FTP since), the built-in bank's (bank 1 without a file) or
-- init voices. Then its file's text, and where the bank is in it (write_bank). Nil and why if
-- its file is not a bank now, or cannot be read, or not whole: a bank written from anything
-- else would lose its other voices.
local function bank_data(banks, bank)
  if banks.file[bank] then
    local path = banks.dir[bank] .. "/" .. banks.file[bank]
    local data, err, text, at = read_bank(path, banks.headerless, banks.warn)
    if not data then return nil, ("%s: %s"):format(path, err and "cannot be read: " .. err or "not a bank") end
    if #(text or "") == M.MaxFileSize and lfs.attributes(path, "size") ~= M.MaxFileSize then
      return nil, ("%s: over %d KB: no voice is stored in it"):format(path, M.MaxFileSize / 1024)
    end
    return data, text, at
  end
  return made(banks, bank)
end

-- Writes a bank's sidecar with ops ({ [voice] = ops }), or removes it if
-- ops is empty (and nothing is refused: sidecar_text). true, or nil and an error ("(path): why"). What the bank
-- keeps (banks.ops, banks.sidecar) changes only when the card does, so
-- it is never ahead of the file.
local function write_sidecar(banks, bank, ops, refused, own)
  local path = sidecar_path(banks.dir[bank], banks.file[bank])
  local name
  if next(ops) ~= nil or next(own) ~= nil or refused and next(refused) ~= nil then
    local ok, err = datafile.write(path, sidecar_text(ops, refused, own))
    if not ok then return nil, ("(%s): %s"):format(path, tostring(err)) end
    name = path:match("[^/]*$")
  else
    local _, err = os.remove(path)
    if not lfs.absent(path) then return nil, ("(%s): %s"):format(path, tostring(err)) end
  end
  banks.ops = banks.ops or {}
  banks.sidecar = banks.sidecar or {}
  banks.own = banks.own or {}
  banks.ops[bank], banks.own[bank], banks.sidecar[bank] = ops, own, name
  return true
end

-- A bank's sidecar as it is on the card now (it may have come over FTP since: as bank_data);
-- nil and why if it cannot be read
local function bank_ops_now(banks, bank)
  local path = sidecar_path(banks.dir[bank], banks.file[bank])
  banks.sidecar = banks.sidecar or {}
  if banks.ops then banks.ops[bank] = nil end
  local mode, why, code = lfs.attributes(path, "mode")
  if mode == "file" then banks.sidecar[bank] = path:match("[^/]*$")
  elseif not mode and code ~= 4 then return nil, why end
  local ops, unread = bank_ops(banks, bank)
  if unread then return nil, unread end
  return ops
end

-- Stores an unpacked voice (M.VoiceSize bytes) as voice n (1-32) of a bank,
-- and writes the bank's file (a bank without a file gets a new one in
-- M.Dir, "NNNNNN_user.syx"), and its sidecar with the voice's operators'
-- extension, ops (as patch.ops_from_ext: nil or {} if none), and what else the
-- .syx has no room for: operators that are off, an algorithm of a script's (algorithm: one the
-- voice came with that no script has defined, if it is still to have it). Returns
-- true, or nil and an error (the .syx may be written even so: the error
-- says).
-- STEPS: 1 the new bank to .md-tmp, 2 the old voice's part out of the sidecar, 3 the bank in place, 4 the new voice's part in; cut after 2: the voice there has no extension; retry: if 3 fails 2 is put back, if 4 does it is said
local numbers_there
-- CRITICAL (transaction): a voice gets another one's operators; held by: two files, in an order whose cut leaves a voice without its own, never with another's
function M.store(banks, bank, n, voice, ops, algorithm)
  if bank < 1 or bank > M.MaxBank or n < 1 or n > M.PerBank then
    return nil, "no such bank or voice"
  end
  local data, text, place = bank_data(banks, bank)
  if not data then return nil, text end
  local at = (n - 1) * M.PackedSize
  data = data:sub(1, at) .. M.pack(voice) .. data:sub(at + M.PackedSize + 1)
  local dir, file = banks.dir[bank], banks.file[bank]
  if not file then
    dir, file = M.Dir, ("%06d_user.syx"):format(bank)
    local free, why = lfs.absent(dir .. "/" .. file)
    if not free then
      return nil, why or dir .. "/" .. file .. ": there already, and not listed (reset to list it)"
    end
    -- (nor beside one of that number that came over FTP: at the next start it would be the bank, not this)
    local there, err = numbers_there()
    if not there then return nil, err end
    if there[bank] then
      return nil, ("%s/%s: bank %d, and not listed (reset to list it)"):format(M.Dir, there[bank], bank)
    end
  end
  local old, leftover = {}, false
  if banks.file[bank] then
    local unread
    old, unread = bank_ops_now(banks, bank)
    if not old then return nil, unread end
  else                                  -- (a sidecar whose bank is gone: not this one's)
    leftover = not lfs.absent(sidecar_path(dir, file))
  end
  -- (what the voice stored there before has beside the bank goes just before the bank is put in
  -- place: a power cut between the two files would leave it to the new voice)
  local all, was, taken = old, banks.own and banks.own[bank] or {}, false
  local ok, err = write_bank(dir .. "/" .. file, data, text, place, function()
    if not (old[n] or was[n]) then return true end
    local others, own = {}, {}
    for v, o in pairs(old) do if v ~= n then others[v] = o end end
    for v, o in pairs(was) do if v ~= n then own[v] = o end end
    old, taken = others, true
    return write_sidecar(banks, bank, others, banks.refused and banks.refused[bank], own)
  end)
  if not ok then
    -- (the old voice is there still: what it has beside the bank goes back)
    if taken then write_sidecar(banks, bank, all, banks.refused and banks.refused[bank], was) end
    return nil, err
  end
  if not banks.file[bank] then banks.count = banks.count + 1 end
  banks.data[bank], banks.file[bank], banks.dir[bank] = data, file, dir
  if bank > banks.highest then banks.highest = bank end

  -- the sidecar: written if any voice has an extension, removed if none
  if ops and next(ops) == nil then ops = nil end
  local refused = {}
  for v, o in pairs(banks.refused and banks.refused[bank] or {}) do if v ~= n then refused[v] = o end end
  local none = banks.refused == nil or banks.refused[bank] == nil or banks.refused[bank][n] == nil
  local own, own_old = {}, banks.own and banks.own[bank] or {}
  for v, x in pairs(own_old) do own[v] = x end
  own[n] = own_of(voice, algorithm)
  if not leftover and old[n] == nil and ops == nil and none and own_old[n] == nil and own[n] == nil then return true end
  local new = {}                                -- (old as it was, if the write fails)
  for v, o in pairs(old) do new[v] = o end
  new[n] = ops
  ok, err = write_sidecar(banks, bank, new, refused, own)
  if not ok then return nil, "the voice is stored, but not its operators' extension " .. err end
  return true
end

-- Sets the operators' extensions of a bank with a file, every voice's at
-- once: ops = { [voice] = ops (as patch.ops_from_ext) }; its sidecar is
-- written, or removed if ops is empty. true, or nil and an error.
function M.set_ops(banks, bank, ops)
  if not banks.file[bank] then return nil, "no such bank" end
  local now, why = bank_ops_now(banks, bank)
  if not now then return nil, why end
  return write_sidecar(banks, bank, ops, nil, banks.own and banks.own[bank] or {})
end

-- The bank files in M.Dir now, those not listed too (and their sidecars: also): [number] = file; or nil and why
function numbers_there(also)
  local there = {}
  if lfs.absent(M.Dir) then return there end
  local ok, err = lfs.each(M.Dir, function(file)
    if file:sub(-4):lower() == ".syx" or also and file:sub(-#M.SidecarSuffix):lower() == M.SidecarSuffix then
      there[scan_number(file) or 0] = file
    end
  end)
  if not ok then return nil, err end
  return there
end

-- A bank whose file is gone is no longer listed
local function forget(banks, bank)
  for _, t in ipairs { "file", "dir", "data", "ops", "own", "refused", "sidecar" } do
    if banks[t] then banks[t][bank] = nil end
  end
  banks.count = banks.count - 1
end

-- Adds a bank (4096 bytes of voice data) as a new file in M.Dir, at the
-- first bank number free after the highest: "NNNNNN_name.syx". Returns its
-- number, or nil and an error.
function M.add(banks, data, name)
  -- the same bank again (a librarian sending it twice, a loop): the bank
  -- that has it (each was a new file, without end). (Lua's strings are
  -- kept once each: comparing them is quick. Only with those written here
  -- before: a bank of the user's own is not this one, whose waves may follow
  -- it (set_ops); and to read all of a big card's held up the notes)
  local ending = "_" .. name .. ".syx"
  for i = 1, banks.highest do
    if (banks.file[i] or ""):sub(-#ending) == ending and banks.data[i] == data then
      if not lfs.absent(banks.dir[i] .. "/" .. banks.file[i]) then return i end
      forget(banks, i)                  -- (deleted since)
    end
  end
  -- after the highest, else the first free; never bank 1, the built-in
  -- one (the first received on a card with no banks hid it)
  -- (nor a number a file on the card has: one that proved not a bank,
  -- listed again at the next boot, hid the bank received; nor one of a
  -- file that came over FTP since they were listed)
  local taken, err = numbers_there(true)
  if not taken then return nil, err end
  for i in pairs(banks.taken or {}) do taken[i] = true end
  local bank = math.max(banks.highest, 1) + 1
  while taken[bank] do bank = bank + 1 end
  if bank > M.MaxBank then
    bank = 2
    while bank <= M.MaxBank and (banks.file[bank] or taken[bank]) do bank = bank + 1 end
  end
  if bank > M.MaxBank then return nil, "no bank number free" end
  local file = ("%06d_%s.syx"):format(bank, name)
  local ok, err = write_bank(M.Dir .. "/" .. file, data)
  if not ok then return nil, err end
  banks.data[bank], banks.file[bank], banks.dir[bank] = data, file, M.Dir
  banks.count = banks.count + 1
  if bank > banks.highest then banks.highest = bank end
  return bank
end

-- Keeps a voice (ops, algorithm: as M.store's) in the first free place of the favourites: the banks whose
-- name begins with M.Favourites; a new one if they are full. One of the same sound and name
-- there already stays the only one. Returns its bank and number, and true if it was there; or nil
-- and why.
function M.keep(banks, voice, ops, algorithm)
  if ops and next(ops) == nil then ops = nil end
  local packed, own = M.pack(voice), own_of(voice, algorithm)
  local want, free = M.Favourites:lower(), nil
  for _, bank in ipairs(M.numbers(banks)) do
    -- (as its file is now: one that was sent since has other voices, in places that were free)
    local data, why = nil, nil
    if banks.file[bank] and M.bank_name(banks, bank):lower():sub(1, #want) == want then
      data, why = bank_data(banks, bank)
      if data then banks.data[bank] = data
      elseif not lfs.absent(banks.dir[bank] .. "/" .. banks.file[bank]) then return nil, why
      else forget(banks, bank) end      -- (deleted over FTP, or renamed: a new one is begun)
    end
    if data then
      for n = 1, M.PerBank do
        local one = data:sub((n - 1) * M.PackedSize + 1, n * M.PackedSize)
        if one == packed and util.same(M.get_ops(banks, bank, n), ops)
           and util.same(banks.own and banks.own[bank] and banks.own[bank][n], own) then return bank, n, true end
        if not free and one:sub(-M.NameSize) == M.EmptyName then free = { bank, n } end
      end
    end
  end
  if not free then
    local empty = ffi.new("uint8_t[?]", M.VoiceSize)
    ffi.copy(empty, M.InitVoice, M.VoiceSize)
    ffi.copy(empty + M.NameOffset, M.EmptyName, M.NameSize)
    local bank, why = M.add(banks, M.pack(empty):rep(M.PerBank), M.Favourites)
    if not bank then return nil, why end
    free = { bank, 1 }
  end
  local ok, why = M.store(banks, free[1], free[2], voice, ops, algorithm)
  if not ok then return nil, why end
  return free[1], free[2]
end

-- Whether a bank can be selected: one with a file that holds a bank, or
-- bank 1 without a file (the built-in bank: get_voice)
local function exists(banks, i)
  return (banks.file[i] and banks.data[i]) and true or (i == 1 and not banks.file[1])
end
M.is_valid = exists

-- The numbers of the banks listed, in order: no file is read (is_valid reads one not read yet:
-- to ask it of every bank of a big card took seconds). One whose file proves no bank when it is
-- read is not in it from then on.
function M.numbers(banks)
  local list = {}
  for i in pairs(banks.file) do list[#list + 1] = i end
  if not banks.file[1] then list[#list + 1] = 1 end             -- (the built-in one)
  table.sort(list)
  return list
end

-- The next bank up or down from bank, wrapping around; bank itself if
-- there is no other
function M.next_up(banks, bank)
  for i = bank + 1, banks.highest do
    if exists(banks, i) then return i end
  end
  for i = 1, bank - 1 do
    if exists(banks, i) then return i end
  end
  return bank
end

function M.next_down(banks, bank)
  for i = bank - 1, 1, -1 do
    if exists(banks, i) then return i end
  end
  for i = banks.highest, bank + 1, -1 do
    if exists(banks, i) then return i end
  end
  return bank
end


---------------------------------------------------------------------------
-- The fields' names and values (the menus', patch tables', Randomize)

-- The LFO waves and the key scaling curves, by their number (from 0)
M.Waves = { [0] = "triangle", "saw_down", "saw_up", "square", "sine", "sample_hold" }
M.Curves = { [0] = "-lin", "-exp", "+exp", "+lin" }

-- The field at byte offset of an unpacked voice: op (1-6; 0 for the
-- voice's own) and its row; nil for a byte with no row (the name, the
-- operators on)
function M.field_at(offset)
  if offset >= M.Common then
    local f = M.FieldAt[offset]
    if f then return 0, f end
    return nil
  end
  local within = offset % M.OpSize
  for _, f in ipairs(M.OpFields) do
    if f[2] == within then return 6 - math.floor(offset / M.OpSize), f end     -- (OP6 first)
  end
end

-- A random voice into out (uint8_t[M.VoiceSize]): each field as its
-- random says (the rows above), kept to its range; named "RANDOM nnn",
-- all operators on. Returns out.
local function random_value(f, r)
  local x = f.random
  if type(x) == "table" then x = r(x[1], x[2])
  elseif type(x) == "function" then x = x(r)
  elseif x == nil then x = r(0, M.field_max(f)) end
  return math.min(x, M.field_max(f))
end
function M.random(out)
  local r = math.random
  for op = 0, 5 do
    for _, f in ipairs(M.OpFields) do
      if f[2] < M.OpSize then out[op * M.OpSize + f[2]] = random_value(f, r) end
    end
  end
  for _, f in ipairs(M.VoiceFields) do out[f[2]] = random_value(f, r) end
  local name = ("RANDOM %03d"):format(r(0, 999))
  for i = 0, M.NameSize - 1 do out[M.NameOffset + i] = name:byte(i + 1) end
  out[M.OpsOn] = M.AllOps
  return out
end

return M
