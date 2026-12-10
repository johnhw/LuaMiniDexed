-- voices.lua: DX7 voice banks (.syx files).
--
-- A bank is a file of 32 packed voices, found in SD:/sysex/voice and up to
-- three levels of subdirectories under it. The file name starts with the
-- bank number (1-based, up to 16384); the rest after "_" is the bank name:
--
--   SD:/sysex/voice/000001_rom1a.syx          bank 1 (index 0), "rom1a"
--   SD:/sysex/voice/Yamaha/0002_rom1b.SYX     bank 2 (index 1), "rom1b"
--
-- A file is the DX7 32-voice bulk dump: F0 43 0n 09 20 00, 4096 bytes of
-- voice data, checksum, F7 (a wrong checksum is logged, and the bank is
-- loaded all the same). With headerless set, a file of exactly 4096 bytes
-- is taken as bare voice data. Hidden and system files are skipped.
--
-- A port of CSysExFileLoader (src/sysexfileloader.cpp), less the quirks
-- fixed in Step 7. Indices are 0-based here, as in C++; files and the user
-- see them 1-based.

local ffi = require "ffi"
local bit = require "bit"
local lfs = require "lfs"

local band, rshift = bit.band, bit.rshift

local M = {}

M.MaxBank = 16383		-- highest bank index (14 bits: MSB/LSB)
M.PerBank = 32
M.PackedSize = 128
M.VoiceSize = 156		-- unpacked
M.BankSize = 4096		-- voice data of a bank
M.FileSize = 4104		-- with header and footer
M.MaxSubDirs = 3
M.Dir = "SD:/sysex/voice"
M.DefaultName = "NO NAME"
M.DefaultVoiceName = "INIT VOICE"

-- The voice used for banks and voices that do not exist (unpacked)
M.InitVoice = string.char(
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,	-- OP6
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,	-- OP5
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,	-- OP4
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,	-- OP3
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 00, 01, 00, 07,	-- OP2
	99, 99, 99, 99, 99, 99, 99, 00, 00, 00, 00, 00, 00, 00, 00, 00, 99, 00, 01, 00, 07,	-- OP1
	99, 99, 99, 99, 50, 50, 50, 50,		-- pitch EG rates and levels
	00, 00, 01,				-- algorithm, feedback, osc sync
	35, 00, 00, 00, 01, 00,			-- LFO speed, delay, PMD, AMD, sync, wave
	03, 24,					-- pitch mod sensitivity, transpose
	73, 78, 73, 84, 32, 86, 79, 73, 67, 69)	-- "INIT VOICE"

-- Upper limits of the unpacked parameters
local maxes = {}
for op = 0, 5 do
	for i, m in ipairs { 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99,
			     3, 3, 7, 3, 7, 99, 1, 31, 99, 14 } do
		maxes[op * 21 + i - 1] = m
	end
end
for i, m in ipairs { 99, 99, 99, 99, 99, 99, 99, 99,	-- pitch EG
		     31, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48,	-- algorithm etc.
		     126, 126, 126, 126, 126, 126, 126, 126, 126, 126,	-- name
		     127 } do					-- operators on
	maxes[125 + i] = m
end

local voice_buffer = ffi.new("uint8_t[156]")

-- Unpacks the 128-byte voice at offset (0-based) of the string packed into
-- out (uint8_t[156], new if nil). Values are limited to their maximum.
-- See https://github.com/bwhitman/learnfm/blob/master/dx7db.py
function M.unpack(packed, offset, out)
	out = out or ffi.new("uint8_t[156]")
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
		o[i + 15] = rshift(kvs_ams, 2)
		o[i + 16] = p[j + 14]
		local coarse_mode = p[j + 15]
		o[i + 17] = band(coarse_mode, 1)
		o[i + 18] = rshift(coarse_mode, 1)
		o[i + 19] = p[j + 16]
	end
	for k = 0, 8 do o[126 + k] = p[102 + k] end
	o[135] = band(p[111], 7)
	o[136] = rshift(p[111], 3)
	for k = 0, 3 do o[137 + k] = p[112 + k] end
	local lfo = p[116]
	o[141] = band(lfo, 1)
	o[142] = band(rshift(lfo, 1), 7)
	o[143] = rshift(lfo, 4)
	for k = 0, 10 do o[144 + k] = p[117 + k] end
	o[155] = 0x3f
	for k = 0, 155 do
		if o[k] > maxes[k] then o[k] = maxes[k] end
	end
	return out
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

-- The DX7 checksum of voice data: the two's complement of the sum, 7 bits
local function checksum(data)
	local sum = 0
	for i = 1, #data do sum = sum + data:byte(i) end
	return band(-sum, 0x7F)
end

-- Loads one bank file; returns its voice data (4096 bytes), or nil. warn:
-- for a wrong checksum.
local function read_bank(path, headerless, warn)
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read(M.FileSize) or ""
	f:close()
	local b = { data:byte(1, 6) }
	if #data == M.FileSize and b[1] == 0xF0 and b[2] == 0x43 and b[3] < 0x10
	   and b[4] == 0x09 and b[5] == 0x20 and b[6] == 0x00
	   and data:byte(M.FileSize) == 0xF7 then
		local voices = data:sub(7, 6 + M.BankSize)
		if checksum(voices) ~= data:byte(M.FileSize - 1) then
			warn("%s: checksum error (loaded all the same)", path)
		end
		return voices
	end
	if headerless and #data == M.BankSize then
		return data
	end
	return nil
end

-- Scans dir (default M.Dir) for banks. Returns a table:
--   data[index]     the voice data (4096 bytes, packed) of each bank
--   file[index]     its file name (without the directory)
--   highest         the highest bank index (0 if none)
--   count           the number of banks loaded
--   log             warnings, in order
function M.load(dir, headerless)
	dir = dir or M.Dir
	local banks = { data = {}, file = {}, highest = 0, count = 0, log = {} }
	local function warn(fmt, ...)
		banks.log[#banks.log + 1] = fmt:format(...)
	end

	local function load_entry(path, name, attrs, depth)
		if band(attrs.attrib, 6) ~= 0 then return end	-- hidden, system
		local bank = #name >= 5 and name:sub(-4):lower() == ".syx" and scan_number(name)
		if not bank then
			if attrs.mode == "directory" then
				if depth >= M.MaxSubDirs then
					warn("Too many nested subdirectories: %s", name)
					return
				end
				for entry, a in lfs.entries(path .. "/" .. name) do
					load_entry(path .. "/" .. name, entry, a, depth + 1)
				end
			else
				warn("%s: Invalid filename format", name)
			end
			return
		end

		local index = bank - 1
		if index < 0 or index > M.MaxBank then
			warn("Bank #%d is not supported", bank)
			return
		end
		if banks.data[index] then
			warn("Bank #%d already loaded", bank)
			return
		end

		local data = read_bank(path .. "/" .. name, headerless, warn)
		if data then
			banks.data[index] = data
			banks.file[index] = name
			if index > banks.highest then banks.highest = index end
			banks.count = banks.count + 1
		elseif attrs.mode == "file" then
			warn("%s/%s: Invalid size or format", path, name)
		end
	end

	if lfs.attributes(dir, "mode") ~= "directory" then
		warn("Directory %s not found", dir)
		return banks
	end
	for name, attrs in lfs.entries(dir) do
		load_entry(dir, name, attrs, 0)
	end
	return banks
end

function M.is_valid(banks, index)
	return banks.data[index] ~= nil
end

-- The name after "NNN_" in the file name, without ".syx", spaces and all
-- (cut to 30 characters)
function M.bank_name(banks, index)
	local file = banks.file[index]
	if file and #file > 4 then
		local rest = file:sub(1, -5):match("^%s*[+-]?%d+_%s*(.-)%s*$")
		if rest and rest ~= "" then return rest:sub(1, 30) end
	end
	return M.DefaultName
end

-- The 10 characters of the name in the packed voice data (up to a NUL)
function M.voice_name(banks, index, voice)
	local data = banks.data[index]
	if not data or voice < 0 or voice >= M.PerBank then
		return M.DefaultVoiceName
	end
	local at = voice * M.PackedSize + M.PackedSize - 10
	return (data:sub(at + 1, at + 10):match("^[^%z]*"))
end

local rom
local function rom_voice(voice, out)
	rom = rom or require "voices_rom"
	local hex = rom[voice + 1]
	for k = 0, M.VoiceSize - 1 do
		out[k] = tonumber(hex:sub(2 * k + 1, 2 * k + 2), 16)
	end
	return out
end

-- The unpacked voice (uint8_t[156], into out or a shared buffer).
-- Bank index 0 without a file is the built-in bank; anything else that does
-- not exist is the init voice.
function M.get_voice(banks, index, voice, out)
	out = out or voice_buffer
	if index >= 0 and index <= M.MaxBank and voice >= 0 and voice < M.PerBank then
		local data = banks.data[index]
		if data then
			return M.unpack(data, voice * M.PackedSize, out)
		elseif index == 0 then
			return rom_voice(voice, out)
		end
	end
	ffi.copy(out, M.InitVoice, M.VoiceSize)
	return out
end

-- The next bank up or down from index, wrapping around; index itself if
-- there is no other
function M.next_up(banks, index)
	for i = index + 1, banks.highest do
		if banks.data[i] then return i end
	end
	for i = 0, index - 1 do
		if banks.data[i] then return i end
	end
	return index
end

function M.next_down(banks, index)
	for i = index - 1, 0, -1 do
		if banks.data[i] then return i end
	end
	for i = banks.highest, index + 1, -1 do
		if banks.data[i] then return i end
	end
	return index
end

return M
