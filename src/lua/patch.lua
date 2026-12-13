-- patch.lua: DX7 voices as Lua tables, and back to the DX7's own formats.
--
--   patch.to_table(voice)         a voice (156 bytes: uint8_t[156] or a
--                                 string, as the engine and voices.lua
--                                 have it) as a table (below)
--   patch.from_table(t)           the 156 bytes (uint8_t[156]) of a table;
--                                 what it leaves out is INIT VOICE's. nil,
--                                 err if a value is not valid
--   patch.to_sysex(voice, ch)     a single voice dump (163 bytes, a string:
--                                 F0 43 0n 00 01 1B ... F7), ch 1-16
--   patch.from_sysex(data)        the 156 bytes of a single voice dump (a
--                                 string), or nil, err
--   patch.bank(data)              the 32 voices of a bank (a .syx file's
--                                 text: a 32-voice dump, or 4096 bare bytes)
--                                 as tables, or nil, err
--   patch.to_bank(list, ch)       a 32-voice dump (4104 bytes, a string) of
--                                 up to 32 tables or voices (INIT VOICE for
--                                 the rest)
--   patch.get(tg), patch.set(tg, t)   a TG's voice as a table; load one
--                                 (a table, or 156 bytes)
--
-- A voice as a table. Operators are ops[1] (OP1) to ops[6]; every field is
-- optional for from_table:
--
--   { name = "E.PIANO 1", algorithm = 5 (1-32), feedback = 6 (0-7),
--     osc_sync = true, transpose = 0 (semitones, -24 to 24: 0 is C3),
--     pitch_mod_sens = 3 (0-7),
--     lfo = { speed = 34, delay = 33, pitch_depth = 0, amp_depth = 0 (0-99),
--             sync = false, wave = "sine" (triangle, saw_down, saw_up,
--             square, sine, sample_hold) },
--     pitch_eg = { rates = { 99, 99, 99, 99 }, levels = { 50, 50, 50, 50 } },
--     ops = { { rates = { 96, 25, 25, 67 }, levels = { 99, 75, 0, 0 },
--               level = 99, mode = "ratio" (or "fixed"), coarse = 1 (0-31),
--               fine = 0 (0-99), detune = 0 (-7 to 7),
--               breakpoint = 39 (0-99: 39 is C3), left_depth = 0,
--               right_depth = 0 (0-99), left_curve = "-lin", right_curve =
--               "-lin" (-lin, -exp, +exp, +lin), rate_scaling = 0 (0-7),
--               amp_mod_sens = 0 (0-3), velocity_sens = 0 (0-7), on = true },
--             ... } }

local ffi = require "ffi"
local bit = require "bit"
local voices = require "voices"

local band, bor, lshift = bit.band, bit.bor, bit.lshift

local M = {}

M.Curves = { [0] = "-lin", "-exp", "+exp", "+lin" }
M.Waves = { [0] = "triangle", "saw_down", "saw_up", "square", "sine", "sample_hold" }

-- The bytes are 0 up to the engine's limit for each (voices.Max).
-- An operator's fields: { name, offset in its OpSize bytes, kind } (kind:
-- nil a number; "curve"; "mode"; "detune": -7..7 kept as 0..14)
local OpFields = {
	{ "breakpoint", 8 }, { "left_depth", 9 }, { "right_depth", 10 },
	{ "left_curve", 11, "curve" }, { "right_curve", 12, "curve" },
	{ "rate_scaling", 13 }, { "amp_mod_sens", 14 }, { "velocity_sens", 15 },
	{ "level", 16 }, { "mode", 17, "mode" }, { "coarse", 18 },
	{ "fine", 19 }, { "detune", 20, "detune" },
}
-- The voice's fields: { path, offset, kind } (kind: "bool"; "wave";
-- "plus1": 1-based in the table; "transpose": -24..24 kept 0..48)
local VoiceFields = {
	{ "algorithm", voices.Algorithm, "plus1" }, { "feedback", voices.Feedback },
	{ "osc_sync", 136, "bool" },
	{ "lfo.speed", 137 }, { "lfo.delay", 138 },
	{ "lfo.pitch_depth", 139 }, { "lfo.amp_depth", 140 },
	{ "lfo.sync", 141, "bool" }, { "lfo.wave", 142, "wave" },
	{ "pitch_mod_sens", 143 }, { "transpose", 144, "transpose" },
}
local OpSize, Common, OpsOn = voices.OpSize, voices.Common, voices.OpsOn
local NameOffset, NameSize = voices.NameOffset, voices.NameSize

local function index_of(list, name)
	for i = 0, #list do if list[i] == name then return i end end
end

-- A table value to its byte (0..hi), or nil
local function to_byte(v, hi, kind)
	if kind == "bool" then
		if type(v) == "boolean" then return v and 1 or 0 end
		return nil
	elseif kind == "curve" then
		if type(v) == "string" then return index_of(M.Curves, v) end
	elseif kind == "wave" then
		if type(v) == "string" then return index_of(M.Waves, v) end
	elseif kind == "mode" then
		if v == "ratio" then return 0 elseif v == "fixed" then return 1 end
		return nil
	end
	if type(v) ~= "number" or v ~= math.floor(v) then return nil end
	if kind == "plus1" then v = v - 1
	elseif kind == "detune" then v = v + 7
	elseif kind == "transpose" then v = v + 24 end
	if v < 0 or v > hi then return nil end
	return v
end

local function from_byte(b, kind)
	if kind == "bool" then return b ~= 0
	elseif kind == "curve" then return M.Curves[b]
	elseif kind == "wave" then return M.Waves[b]
	elseif kind == "mode" then return b == 0 and "ratio" or "fixed"
	elseif kind == "plus1" then return b + 1
	elseif kind == "detune" then return b - 7
	elseif kind == "transpose" then return b - 24 end
	return b
end

local function bytes_of(voice)
	if type(voice) == "string" then
		if #voice ~= voices.VoiceSize then return nil end
		return ffi.cast("const uint8_t *", voice)
	end
	return voice
end

function M.to_table(voice)
	local v = assert(bytes_of(voice), "a voice is 156 bytes")
	local t = { lfo = {}, pitch_eg = { rates = {}, levels = {} }, ops = {} }
	for op = 1, 6 do
		local base = (6 - op) * OpSize	-- OP6 first
		local o = { rates = {}, levels = {} }
		for k = 1, 4 do
			o.rates[k] = v[base + k - 1]
			o.levels[k] = v[base + 3 + k]
		end
		for _, f in ipairs(OpFields) do o[f[1]] = from_byte(v[base + f[2]], f[3]) end
		o.on = band(v[OpsOn], lshift(1, 6 - op)) ~= 0
		t.ops[op] = o
	end
	for k = 1, 4 do
		t.pitch_eg.rates[k] = v[Common + k - 1]
		t.pitch_eg.levels[k] = v[Common + 3 + k]
	end
	for _, f in ipairs(VoiceFields) do
		local group, key = f[1]:match("^(%w+)%.([%w_]+)$")
		if group then t[group][key] = from_byte(v[f[2]], f[3])
		else t[f[1]] = from_byte(v[f[2]], f[3]) end
	end
	local name = {}
	for k = NameOffset, NameOffset + NameSize - 1 do name[#name + 1] = string.char(v[k] >= 32 and v[k] < 127 and v[k] or 32) end
	t.name = table.concat(name):match("^(.-) *$")
	return t
end

function M.from_table(t)
	if type(t) ~= "table" then return nil, "a voice table" end
	local v = ffi.new("uint8_t[156]")
	ffi.copy(v, voices.InitVoice, OpsOn)
	v[OpsOn] = 0x3F
	local function set(at, value, kind, what)
		if value == nil then return true end
		local b = to_byte(value, voices.Max[at], kind)
		if b == nil then return nil, ("%s: %s is not valid"):format(what, tostring(value)) end
		v[at] = b
		return true
	end
	local function list4(at, l, what)
		if l == nil then return true end
		if type(l) ~= "table" then return nil, what .. ": 4 numbers" end
		for k = 1, 4 do
			local ok, err = set(at + k - 1, l[k], nil, ("%s[%d]"):format(what, k))
			if not ok then return nil, err end
		end
		return true
	end
	local ops = t.ops
	if ops ~= nil and type(ops) ~= "table" then return nil, "ops: a table of operators" end
	for op = 1, 6 do
		local o = ops and ops[op]
		if o ~= nil then
			if type(o) ~= "table" then return nil, ("ops[%d]: a table"):format(op) end
			local base, what = (6 - op) * OpSize, ("ops[%d]."):format(op)
			local ok, err = list4(base, o.rates, what .. "rates")
			if not ok then return nil, err end
			ok, err = list4(base + 4, o.levels, what .. "levels")
			if not ok then return nil, err end
			for _, f in ipairs(OpFields) do
				ok, err = set(base + f[2], o[f[1]], f[3], what .. f[1])
				if not ok then return nil, err end
			end
			if o.on == false then v[OpsOn] = band(v[OpsOn], bit.bnot(lshift(1, 6 - op))) end
		end
	end
	local peg = t.pitch_eg
	if peg ~= nil then
		if type(peg) ~= "table" then return nil, "pitch_eg: a table" end
		local ok, err = list4(Common, peg.rates, "pitch_eg.rates")
		if not ok then return nil, err end
		ok, err = list4(Common + 4, peg.levels, "pitch_eg.levels")
		if not ok then return nil, err end
	end
	for _, f in ipairs(VoiceFields) do
		local group, key = f[1]:match("^(%w+)%.([%w_]+)$")
		local value
		if not group then
			value = t[f[1]]
		elseif type(t[group]) == "table" then
			value = t[group][key]
		end
		local ok, err = set(f[2], value, f[3], f[1])
		if not ok then return nil, err end
	end
	if t.name ~= nil then
		if type(t.name) ~= "string" then return nil, "name: text" end
		local name = (t.name .. (" "):rep(NameSize)):sub(1, NameSize)
		for k = 1, NameSize do
			local c = name:byte(k)
			v[NameOffset + k - 1] = (c >= 32 and c < 127) and c or 32
		end
	end
	return v
end

local function checksum(s, from, n)
	local sum = 0
	for i = from, from + n - 1 do sum = sum + s:byte(i) end
	return band(-sum, 0x7F)
end

function M.to_sysex(voice, ch)
	local v = assert(bytes_of(voice), "a voice is 156 bytes")
	local data = ffi.string(v, OpsOn)
	return string.char(0xF0, 0x43, band((ch or 1) - 1, 15), 0x00, 0x01, 0x1B) .. data
	       .. string.char(checksum(data, 1, OpsOn), 0xF7)
end

function M.from_sysex(data)
	if type(data) ~= "string" or #data ~= 163 then return nil, "not 163 bytes" end
	local b1, b2, b3, b4, b5, b6 = data:byte(1, 6)
	if b1 ~= 0xF0 or b2 ~= 0x43 or b3 > 15 or b4 ~= 0 or b5 ~= 1 or b6 ~= 0x1B then
		return nil, "not a DX7 single voice dump"
	end
	if data:byte(162) ~= checksum(data, 7, OpsOn) then return nil, "checksum error" end
	local v = ffi.new("uint8_t[156]")
	ffi.copy(v, data:sub(7, 161), OpsOn)
	v[OpsOn] = 0x3F
	for k = 0, OpsOn - 1 do
		if v[k] > voices.Max[k] then return nil, ("byte %d is out of range"):format(k) end
	end
	return v
end

function M.bank(data)
	if type(data) ~= "string" then return nil, "not a bank" end
	local offset
	if #data == voices.BankSize then
		offset = 0
	else
		offset = data:find("\xF0\x43[%z\1-\15]\x09\x20\x00")
		if not offset or #data < offset + 6 + voices.BankSize then return nil, "not a 32-voice dump" end
		offset = offset + 5
	end
	local list = {}
	for i = 0, voices.PerBank - 1 do
		local v = voices.unpack(data, offset + i * voices.PackedSize)
		list[i + 1] = M.to_table(v)
	end
	return list
end

function M.to_bank(list, ch)
	local packed = {}
	for i = 1, voices.PerBank do
		local item = list[i]
		local v
		if item == nil then
			v = ffi.cast("const uint8_t *", voices.InitVoice .. "\x3F")
		elseif type(item) == "table" then
			local err
			v, err = M.from_table(item)
			if not v then return nil, ("voice %d: %s"):format(i, err) end
		else
			v = assert(bytes_of(item), "a voice is 156 bytes")
		end
		packed[i] = voices.pack(v)
	end
	local data = table.concat(packed)
	return string.char(0xF0, 0x43, band((ch or 1) - 1, 15), 0x09, 0x20, 0x00) .. data
	       .. string.char(checksum(data, 1, #data), 0xF7)
end

local buf = ffi.new("uint8_t[156]")
function M.get(tg)
	require("native").md_tg_voice(tg, buf)
	return M.to_table(buf)
end

function M.set(tg, t)
	local S = require "synth"
	local v, err = t, nil
	if type(t) == "table" then
		v, err = M.from_table(t)
		if not v then return nil, err end
	else
		v = bytes_of(t)
		if not v then return nil, "a voice is 156 bytes" end
	end
	S.md_voice_load(tg, v)
	if v[OpsOn] ~= 0x3F then S.md_op_mask(tg, v[OpsOn]) end
	return true
end

return M
