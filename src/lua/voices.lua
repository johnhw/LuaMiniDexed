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
-- loaded all the same). Other SysEx messages before it are skipped (a
-- TX802 file has its additional voice data first). With headerless set, a
-- file of exactly 4096 bytes is taken as bare voice data. Hidden and system
-- files are skipped.
--
-- A voice can be stored into a bank (M.store), and a bank received over
-- MIDI saved as a new file (M.add); either is written as a plain bulk dump.
--
-- Indices are 0-based here, as in C++; files and the user
-- see them 1-based.

local ffi = require "ffi"
local bit = require "bit"
local lfs = require "lfs"

local band, bor, rshift, lshift = bit.band, bit.bor, bit.rshift, bit.lshift

local M = {}

M.MaxBank = 16383		-- highest bank index (14 bits: MSB/LSB)
M.PerBank = 32
M.PackedSize = 128
M.VoiceSize = 156		-- unpacked
-- Where things are in an unpacked voice (the DX7's VCED order): 6
-- operators of OpSize bytes, OP6 first (op k of 1..6 at (6 - k) * OpSize),
-- then the voice's own parameters from Common (the pitch EG, the
-- algorithm, ...), the name, and the operators on (bit 0: OP1)
M.OpSize = 21
M.Common = 126			-- the pitch EG rates and levels: 8 bytes
M.Algorithm = 134
M.Feedback = 135
M.NameOffset, M.NameSize = 145, 10
M.OpsOn = 155
M.BankSize = 4096		-- voice data of a bank
M.FileSize = 4104		-- with header and footer
M.MaxFileSize = 65536		-- the most read of a file (to find the bank in)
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

-- The largest value of each unpacked byte (0..155): the engine's, which it
-- holds every byte loaded or written to (CMiniDexed::VoiceByteMax)
local maxes = {}
do
	local N = require "native"
	for i = 0, M.VoiceSize - 1 do maxes[i] = N.md_voice_byte_max(i) end
end
M.Max = maxes			-- [i] = the largest value of unpacked byte i

local voice_buffer = ffi.new("uint8_t[156]")

-- Unpacks the 128-byte voice at offset (0-based) of the string packed into
-- out (uint8_t[156], new if nil). A packed field is masked to its width
-- (as a DX7 and Dexed read it: some banks have junk in the spare bits),
-- then each value is limited to its maximum.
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
	o[155] = 0x3f
	for k = 0, 155 do
		if o[k] > maxes[k] then o[k] = maxes[k] end
	end
	return out
end

-- Packs the unpacked voice (uint8_t[156]) into 128 bytes (a string): the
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

-- The DX7 checksum of voice data: the two's complement of the sum, 7 bits
local function checksum(data)
	local sum = 0
	for i = 1, #data do sum = sum + data:byte(i) end
	return band(-sum, 0x7F)
end

-- The voice data of the first bank bulk dump in data (a string): the
-- 4096 bytes and the checksum byte, or nil. A dump starts at the file's
-- start or after another message's F7.
local function find_bank(data)
	local at = 1
	while at + M.FileSize - 1 <= #data do
		local b1, b2, b3, b4, b5, b6 = data:byte(at, at + 5)
		if b1 == 0xF0 and b2 == 0x43 and b3 < 0x10 and b4 == 0x09 and b5 == 0x20
		   and b6 == 0x00 and data:byte(at + M.FileSize - 1) == 0xF7 then
			return data:sub(at + 6, at + 5 + M.BankSize), data:byte(at + M.FileSize - 2)
		end
		if b1 ~= 0xF0 then return nil end
		local stop = data:find("\247", at + 1, true)	-- this message's F7
		if not stop then return nil end
		at = stop + 1
	end
	return nil
end

-- Loads one bank file; returns its voice data (4096 bytes), or nil. warn:
-- for a wrong checksum.
local function read_bank(path, headerless, warn)
	local f = io.open(path, "rb")
	if not f then return nil end
	local data = f:read(M.MaxFileSize) or ""
	f:close()
	local voices, sum = find_bank(data)
	if voices then
		if checksum(voices) ~= sum then
			warn("%s: checksum error (loaded all the same)", path)
		end
		return voices
	end
	if headerless and #data == M.BankSize then
		return data
	end
	return nil
end
M.find_bank = find_bank

-- Scans dir (default M.Dir) for banks. Returns a table:
--   data[index]     the voice data (4096 bytes, packed) of each bank, read
--                   from its file when first asked for (so the boot does
--                   not read every bank)
--   file[index]     its file name (without the directory)
--   dir[index]      its directory
--   highest         the highest bank index (0 if none)
--   count           the number of banks
--   log             warnings, in order
-- A file too small to hold a bank is left out here. One that turns out
-- not to hold a bank when it is read is logged then and left out from
-- then on.
function M.load(dir, headerless)
	dir = dir or M.Dir
	local banks = { data = {}, file = {}, dir = {}, highest = 0, count = 0, log = {} }
	local listed = false
	local function warn(fmt, ...)
		local line = fmt:format(...)
		banks.log[#banks.log + 1] = line
		if listed then print(line) end	-- a bank read after the boot's log
	end
	local function holds_bank(size)
		return size >= M.FileSize or (headerless and size == M.BankSize)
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

		if attrs.mode == "file" and holds_bank(attrs.size) then
			banks.file[index] = name
			banks.dir[index] = path
			if index > banks.highest then banks.highest = index end
			banks.count = banks.count + 1
		elseif attrs.mode == "file" then
			warn("%s/%s: Invalid size or format", path, name)
		end
	end

	-- A bank is read when first asked for; one that is not a bank is
	-- taken out of the list
	setmetatable(banks.data, { __index = function(data, index)
		local name = banks.file[index]
		if not name then return nil end
		local path = banks.dir[index] .. "/" .. name
		local voices = read_bank(path, headerless, warn)
		if voices then
			rawset(data, index, voices)
			return voices
		end
		warn("%s: Invalid size or format", path)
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
		warn("Directory %s not found", dir)
		return banks
	end
	for name, attrs in lfs.entries(dir) do
		load_entry(dir, name, attrs, 0)
	end
	listed = true
	return banks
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

-- Writes a bank's voice data as a bulk dump file; true, or nil and an error
local function write_bank(path, data)
	local f, err = io.open(path, "wb")
	if not f then return nil, err end
	local ok
	ok, err = f:write("\240\67\0\9\32\0", data, string.char(checksum(data)), "\247")
	f:close()
	if not ok then return nil, err end
	return true
end

-- The voice data of a bank as it is now: its file's, the built-in bank's
-- (index 0 without a file) or init voices
local function bank_data(banks, index)
	if banks.data[index] then return banks.data[index] end
	local out, parts = ffi.new("uint8_t[156]"), {}
	for v = 0, M.PerBank - 1 do
		parts[v + 1] = M.pack(M.get_voice(banks, index, v, out))
	end
	return table.concat(parts)
end

-- Stores an unpacked voice (uint8_t[156]) into slot (0-31) of bank index,
-- and writes the bank's file (a bank without a file gets a new one in
-- M.Dir, "NNNNNN_user.syx"). Returns true, or nil and an error.
function M.store(banks, index, slot, voice)
	if index < 0 or index > M.MaxBank or slot < 0 or slot >= M.PerBank then
		return nil, "no such bank or voice"
	end
	local data = bank_data(banks, index)
	local at = slot * M.PackedSize
	data = data:sub(1, at) .. M.pack(voice) .. data:sub(at + M.PackedSize + 1)
	local dir, file = banks.dir[index], banks.file[index]
	if not file then
		dir, file = M.Dir, ("%06d_user.syx"):format(index + 1)
	end
	local ok, err = write_bank(dir .. "/" .. file, data)
	if not ok then return nil, err end
	banks.data[index], banks.file[index], banks.dir[index] = data, file, dir
	if index > banks.highest then banks.highest = index end
	return true
end

-- Adds a bank (4096 bytes of voice data) as a new file in M.Dir, at the
-- first bank number free after the highest: "NNNNNN_name.syx". Returns its
-- index, or nil and an error.
function M.add(banks, data, name)
	-- after the highest, else the first free (bank 1 is the built-in one)
	local index = banks.highest + 1
	if index > M.MaxBank then
		index = 1
		while index <= M.MaxBank and banks.file[index] do index = index + 1 end
	end
	if index > M.MaxBank then return nil, "no bank number free" end
	local file = ("%06d_%s.syx"):format(index + 1, name)
	local ok, err = write_bank(M.Dir .. "/" .. file, data)
	if not ok then return nil, err end
	banks.data[index], banks.file[index], banks.dir[index] = data, file, M.Dir
	banks.count = banks.count + 1
	if index > banks.highest then banks.highest = index end
	return index
end

-- The next bank up or down from index, wrapping around; index itself if
-- there is no other
function M.next_up(banks, index)
	for i = index + 1, banks.highest do
		if banks.file[i] and banks.data[i] then return i end
	end
	for i = 0, index - 1 do
		if banks.file[i] and banks.data[i] then return i end
	end
	return index
end

function M.next_down(banks, index)
	for i = index - 1, 0, -1 do
		if banks.file[i] and banks.data[i] then return i end
	end
	for i = banks.highest, index + 1, -1 do
		if banks.file[i] and banks.data[i] then return i end
	end
	return index
end

return M
