-- perf.lua: performance files and performance banks.
--
-- A performance is a Lua file (datafile.lua) with settings for each tone
-- generator (TG) and the effects:
--
--   return {
--   	tg = {
--   		{ bank = 0, voice = 1, channel = 1, volume = 100, ... },	-- TG 1
--   		{ bank = 0, voice = 5, channel = "omni", ... },		-- TG 2
--   	},
--   	effects = { reverb = { size = 0.8 }, delay = { level = 0.3 } },
--   }
--
-- A TG setting left out has its default (M.tg_schema), as does a TG left
-- out. effects lists only what differs from the settings (their reverb,
-- delay, chorus and eq sections, in the same units: fx.lua); the rest is
-- as the settings have it. Files of earlier versions had compressor = and
-- reverb = { enabled, size, ... } in 0-99: they are read as each TG's
-- compressor and effects.reverb (M.parse). scripts = { ... } holds what scripts save with a
-- performance (the performance.save hook). Banks are directories on the
-- SD card:
--
--   SD:/performance.lua                       bank 1, performance 1 ("Default")
--   SD:/performance/001_Bank Name/            bank 1 (index 0)
--   SD:/performance/002_Other/000002_Pad.lua  bank 2, performance 2 (index 1)
--
-- Until Step 11 these were .ini files; tools/ini2lua.py converts them.
-- Indices are 0-based here, as in C++; files and the user see them 1-based.

local datafile = require "datafile"
local lfs = require "lfs"
local bit = require "bit"

local M = {}

M.Banks = 128			-- NUM_PERFORMANCE_BANKS
M.PerBank = 128			-- NUM_PERFORMANCES
M.Dir = "SD:/performance"
M.DefaultFile = "SD:/performance.lua"
M.DefaultName = "Default"
M.Extension = ".lua"

-- MIDI channel values (CMIDIDevice::TChannel): 0..15, omni, disabled
M.Omni = require("channels").Omni
M.Disabled = require("channels").Disabled

-- The settings: { path, kind, default, comment, optional }
--   path: where it is in the file (in a TG's table for M.tg_schema); a
--         performance in memory has the same form (M.parse)
--   kind: "number" (whole, 0 to 4294967295), "signed" (whole, -2147483648
--         to 2147483647), "real" (0 or more, decimals allowed), "bool", "string", "channel" (1-16, "omni" or
--         "off") or "voice" (a number, 1-based in the file, 0-based in
--         memory)
--   default: as the file has it
--   optional: if true, written only when it is not the default (settings
--         newer than the C++ files: tools/ini2lua.py writes none of them)
M.tg_schema = {
	{ "bank",		"number",  0,	"voice bank, 0-127" },
	{ "voice",		"voice",   1,	"1-32" },
	{ "channel",		"channel", "off", "1-16, \"omni\" or \"off\"" },
	{ "device",		"string",  "",	"the MIDI inputs the TG plays from, e.g. \"umidi1\" or \"umidi1,ttyS1\"; empty: any", true },
	{ "volume",		"number",  100,	"0-127" },
	{ "pan",			"number",  64,	"0-127" },
	{ "detune",		"signed",  0,	"-99 to 99" },
	{ "cutoff",		"number",  99,	"0-99" },
	{ "resonance",		"number",  0,	"0-99" },
	{ "note_low",		"number",  0,	"0-127 (C-2 to G8)" },
	{ "note_high",	"number",  127,	"0-127" },
	{ "note_shift",		"signed",  0,	"-24 to 24" },
	{ "reverb_send",		"number",  50,	"0-99" },
	{ "mono",		"bool",    false },
	{ "pitch_bend.range",	"number",  2,	"0-12" },
	{ "pitch_bend.step",	"number",  0,	"0-12" },
	{ "portamento.mode",	"number",  0,	"0-1" },
	{ "portamento.glissando",	"number",  0,	"0-1" },
	{ "portamento.time",	"number",  0,	"0-99" },
	{ "mod_wheel.range",	"number",  99,	"0-99" },
	{ "mod_wheel.target", "number", 1,	"0-7: bits for pitch, amplitude, EG bias" },
	{ "foot_control.range",	"number",  99,	"0-99" },
	{ "foot_control.target",	"number",  0,	"0-7" },
	{ "breath_control.range",	"number",  99,	"0-99" },
	{ "breath_control.target",	"number",  0,	"0-7" },
	{ "aftertouch.range",	"number",  99,	"0-99" },
	{ "aftertouch.target",	"number",  0,	"0-7" },
	{ "voice_data",		"string",  "",	"156 hex bytes (\"5F 1D 14 ...\"), a voice table (lua/patch.lua), or empty: the bank's voice" },
	{ "note_filter.every",	"number",  1,	"1-12: the TG plays every Nth note number (1: all)", true },
	{ "note_filter.offset",	"number",  0,	"0 to every - 1: those whose number mod every is this", true },
	{ "delay_ms",		"real",    0,	"0-200, decimals allowed: the TG sounds this many ms late (to layer it behind another, or as a slapback)", true },
	{ "delay_send",		"number",  50,	"0-99: the TG's level into the delay (as reverb_send into the reverb)", true },
	{ "compressor",		"bool",    true,	"the TG's compressor", true },
	{ "response.velocity",	"string",  "linear", "linear, soft, hard, s-curve, \"power G\" or \"points X Y ...\" (lua/response.lua)", true },
	{ "response.mod_wheel",	"string",  "linear", "the same, for the mod wheel", true },
	{ "response.foot_control",		"string",  "linear", "foot control", true },
	{ "response.breath_control",	"string",  "linear", "breath control", true },
	{ "response.aftertouch",	"string",  "linear", "aftertouch", true },
}

-- The settings' names in the .ini files of older versions (tools/ini2lua.py
-- and the tests of old files read them)
M.IniNames = {
	["bank"] = "BankNumber",
	["voice"] = "VoiceNumber",
	["channel"] = "MIDIChannel",
	["volume"] = "Volume",
	["pan"] = "Pan",
	["detune"] = "Detune",
	["cutoff"] = "Cutoff",
	["resonance"] = "Resonance",
	["note_low"] = "NoteLimitLow",
	["note_high"] = "NoteLimitHigh",
	["note_shift"] = "NoteShift",
	["reverb_send"] = "ReverbSend",
	["mono"] = "MonoMode",
	["pitch_bend.range"] = "PitchBendRange",
	["pitch_bend.step"] = "PitchBendStep",
	["portamento.mode"] = "PortamentoMode",
	["portamento.glissando"] = "PortamentoGlissando",
	["portamento.time"] = "PortamentoTime",
	["mod_wheel.range"] = "ModulationWheelRange",
	["mod_wheel.target"] = "ModulationWheelTarget",
	["foot_control.range"] = "FootControlRange",
	["foot_control.target"] = "FootControlTarget",
	["breath_control.range"] = "BreathControlRange",
	["breath_control.target"] = "BreathControlTarget",
	["aftertouch.range"] = "AftertouchRange",
	["aftertouch.target"] = "AftertouchTarget",
	["voice_data"] = "VoiceData",
	["midi_thru.from"] = "MIDIThruIn",
	["midi_thru.to"] = "MIDIThruOut",
}

-- Earlier versions' reverb settings, 0-99: [name] = their default. A
-- value at its default is left to the settings (those files wrote every
-- one); another becomes 0..1, to 4 places.
local LegacyReverb = {
	size = 70, high_damp = 50, low_damp = 50, low_pass = 30, diffusion = 65, level = 99,
}

-- The performance's own settings that are not the synthesizer's globals
M.extra_schema = {
	{ "midi_thru.from",		"string",  "",	"MIDI thru route 1 for this performance, e.g. \"umidi1\"; empty: as the settings have it", true },
	{ "midi_thru.to",		"string",  "",	"e.g. \"ttyS1\"", true },
}

local function whole(v, lo, hi)
	return type(v) == "number" and v == math.floor(v) and v >= lo and v <= hi
end

-- A file value as the synthesizer has it, or nil if it is not valid
local to_memory = {
	number = function (v) if whole(v, 0, 4294967295) then return v end end,
	voice = function (v) if whole(v, 0, 4294967295) then return v > 0 and v - 1 or v end end,
	signed = function (v) if whole(v, -2147483648, 2147483647) then return v end end,
	real = function (v) if type(v) == "number" and v >= 0 and v < math.huge then return v end end,
	bool = function (v)
		if type(v) == "boolean" then return v end
		if type(v) == "number" then return v ~= 0 end
	end,
	string = function (v) if type(v) == "string" then return v end end,
	channel = function (v)
		if v == "off" or v == 0 then return M.Disabled end
		if v == "omni" then return M.Omni end
		if whole(v, 1, 4294967295) then return v <= 16 and v - 1 or M.Omni end
	end,
}

-- unsigned (32-bit) arithmetic
local function u32(n)
	return n % 4294967296
end

-- A value as the synthesizer has it, as the file has it
local function to_file(kind, v)
	if kind == "channel" then
		if v == M.Omni then return "omni" end
		if v < 16 then return v + 1 end
		return "off"
	elseif kind == "number" then
		return u32(v)
	elseif kind == "voice" then
		return u32(v + 1)
	end
	return v
end

-- M.memory(kind, v): a file value as the synthesizer has it (nil if not
-- valid); M.file(kind, v): back
function M.memory(kind, v) return to_memory[kind](v) end
M.file = to_file

-- The settings by path
M.by_path = {}
for _, s in ipairs(M.tg_schema) do M.by_path[s[1]] = s end
for _, s in ipairs(M.extra_schema) do M.by_path[s[1]] = s end

-- The value at path ("pitch_bend.range") in t, or nil
function M.lookup(t, path)
	local v = t
	for part in path:gmatch("[%w_]+") do
		if type(v) ~= "table" then return nil end
		v = v[part]
	end
	return v
end
local lookup = M.lookup

-- Sets the value at path in t, making the groups it needs
function M.put(t, path, v)
	local group, key = path:match("^([%w_]+)%.([%w_]+)$")
	if group then
		t[group] = t[group] or {}
		t[group][key] = v
	else
		t[path] = v
	end
end
local put = M.put

-- One setting from a file's table, as the file has it (one form for each
-- value: channel 1-16, "omni" or "off"), or the default's (and a warning)
local function get(t, s, warnings)
	local v = lookup(t, s[1])
	if v ~= nil then
		local m = to_memory[s[2]](v)
		if m ~= nil then return to_file(s[2], m) end
		warnings[#warnings + 1] = s[1]
	end
	return to_file(s[2], to_memory[s[2]](s[3]))
end

-- Reads the settings from a performance file's table. Returns perf,
-- has_channels, warnings. perf has the file's form, every setting there
-- and valid: { tg = { [0] = { bank = 0, voice = 1, channel = 1, ...,
-- pitch_bend = { range = 2, step = 0 }, ... }, ... }, effects = the
-- effects table or nil, midi_thru = { from, to }, scripts = the file's
-- scripts table or nil }. TGs 0..tg_count-1 are read (tg[0] is the file's
-- first). has_channels is true if any TG has a MIDI channel. step, if
-- given, is called after each TG (to yield).
function M.parse(root, tg_count, step)
	local perf = { tg = {} }
	local has_channels = false
	local warnings = {}
	local tgs = type(root.tg) == "table" and root.tg or {}
	for t = 0, tg_count - 1 do
		local tg = {}
		local file = type(tgs[t + 1]) == "table" and tgs[t + 1] or {}
		if type(file.voice_data) == "table" then	-- a voice table: as hex
			local v, err = require("patch").from_table(file.voice_data)
			local copy = {}
			for k, x in pairs(file) do copy[k] = x end
			copy.voice_data = nil
			if v then
				local hex = {}
				for i = 0, 155 do hex[#hex + 1] = ("%02X"):format(v[i]) end
				copy.voice_data = table.concat(hex, " ")
			else
				warnings[#warnings + 1] = ("tg[%d].voice_data: %s"):format(t + 1, err)
			end
			file = copy
		end
		for _, s in ipairs(M.tg_schema) do
			put(tg, s[1], get(file, s, warnings))
		end
		if tg.channel ~= "off" then
			has_channels = true
		end
		perf.tg[t] = tg
		if step then step() end
	end
	-- the effects (fx.apply checks them); earlier versions' reverb
	local effects = type(root.effects) == "table" and root.effects or nil
	if type(root.reverb) == "table" and not (effects and effects.reverb ~= nil) then
		local r = {}
		for k, v in pairs(root.reverb) do
			if k == "enabled" and to_memory.bool(v) ~= nil then
				if not to_memory.bool(v) then r.enabled = false end
			elseif LegacyReverb[k] and whole(v, 0, 99) then
				if v ~= LegacyReverb[k] then r[k] = math.floor(v / 99 * 10000 + 0.5) / 10000 end
			else
				warnings[#warnings + 1] = "reverb." .. tostring(k)
			end
		end
		if next(r) ~= nil then
			effects = effects or {}
			effects.reverb = r
		end
	end
	perf.effects = effects
	-- earlier versions' compressor: each TG's, unless the TG has its own
	if root.compressor ~= nil then
		local c = to_memory.bool(root.compressor)
		if c == nil then
			warnings[#warnings + 1] = "compressor"
		else
			for t = 0, tg_count - 1 do
				local file = type(tgs[t + 1]) == "table" and tgs[t + 1] or {}
				if file.compressor == nil then perf.tg[t].compressor = c end
			end
		end
	end
	for _, s in ipairs(M.extra_schema) do
		put(perf, s[1], get(root, s, warnings))
	end
	if type(root.scripts) == "table" then perf.scripts = root.scripts end
	return perf, has_channels, warnings
end

-- Runs a performance file's text. Returns its table, or nil and an error.
function M.run(text, name)
	return datafile.run(text, name or "performance", {})
end

-- Loads a performance file: perf, has_channels; or nil and an error (the
-- settings of the previous performance then stay, as in C++).
function M.load(path, tg_count)
	local text, err = datafile.read(path)
	if not text then return nil, err end
	local root
	root, err = M.run(text, path)
	if not root then return nil, err end
	local p, has_channels = M.parse(root, tg_count)
	return p, has_channels
end

-- [(key, value or { (key, value) })] in schema order, a group's settings
-- joined (pitch_bend = { range = 2, step = 0 }); optional settings at
-- their default left out
local function items(schema, values)
	local out, groups = {}, {}
	for _, s in ipairs(schema) do
		local group, key = s[1]:match("^([%w_]+)%.([%w_]+)$")
		local v = lookup(values, s[1])
		if s[5] and (v == nil or v == to_file(s[2], to_memory[s[2]](s[3]))) then
			-- optional, and the default: left out
		elseif not group then
			out[#out + 1] = { s[1], v }
		else
			if not groups[group] then
				groups[group] = {}
				out[#out + 1] = { group, groups[group] }
			end
			local g = groups[group]
			g[#g + 1] = { key, v }
		end
	end
	return out
end

local function item_text(item)
	local v = item[2]
	if type(v) == "table" then
		local fields = {}
		for i, f in ipairs(v) do fields[i] = f[1] .. " = " .. datafile.value_text(f[2]) end
		return item[1] .. " = { " .. table.concat(fields, ", ") .. " },"
	end
	return item[1] .. " = " .. datafile.value_text(v) .. ","
end

-- The text of a performance file for TGs 0..tg_count-1 (tools/ini2lua.py
-- writes the same), with scripts = extra if extra has anything in it.
-- step, if given, is called after each TG (to yield).
function M.serialize(perf, tg_count, extra, step)
	local out = { "-- MiniDexed performance", "return {", "\ttg = {" }
	for t = 0, tg_count - 1 do
		out[#out + 1] = ("\t\t{\t-- TG %d"):format(t + 1)
		for _, item in ipairs(items(M.tg_schema, perf.tg[t])) do
			out[#out + 1] = "\t\t\t" .. item_text(item)
		end
		out[#out + 1] = "\t\t},"
		if step then step() end
	end
	out[#out + 1] = "\t},"
	if perf.effects and next(perf.effects) ~= nil then
		out[#out + 1] = "\teffects = " .. datafile.serialize(perf.effects, "\t") .. ","
	end
	for _, item in ipairs(items(M.extra_schema, perf)) do
		out[#out + 1] = "\t" .. item_text(item)
	end
	if extra and next(extra) ~= nil then
		out[#out + 1] = "\tscripts = " .. datafile.serialize(extra, "\t") .. ","
	end
	out[#out + 1] = "}"
	return table.concat(out, "\n") .. "\n"
end

function M.save(path, perf, tg_count, extra)
	return datafile.write(path, M.serialize(perf, tg_count, extra))
end

-- std::stoi on a short string: optional white space and sign, then digits.
-- Returns nil where stoi would throw (no digits). C++ is built without
-- exceptions, so there it aborts: such names crash the C++ version.
local function stoi(s)
	local sign, digits = s:match("^[ \t\n\v\f\r]*([+-]?)(%d+)")
	if not digits then return nil end
	local n = tonumber(digits)
	return sign == "-" and -n or n
end

-- unsigned conversion of a stoi result, as "unsigned n = stoi (...)"
local function to_unsigned(n)
	return n < 0 and u32(n) or n
end

-- Lists the bank directories in SD:/performance (ListPerformanceBanks).
-- Returns { names = { [index] = name }, last = highest index, count = n },
-- or nil if there is no performance directory.
function M.list_banks(log)
	log = log or function() end
	if not lfs.attributes(M.Dir) then
		return nil
	end
	local banks = { names = {}, last = 0, count = 0 }
	for name, attrs in lfs.entries(M.Dir) do
		-- Format "001_Bank Name": three digits, "_", name. Hidden and
		-- system directories are skipped, as performance files are.
		if attrs.mode == "directory" and bit.band(attrs.attrib, 6) == 0
		   and #name > 4 and #name < 26 and name:sub(4, 4) == "_" then
			local n = stoi(name:sub(1, 3))
			if not n then
				log("Performance bank name not a number (the C++ version crashes): " .. name)
			else
				n = to_unsigned(n)
				if n > 0 and n <= M.Banks then
					local index = n - 1
					if not banks.names[index] then
						banks.names[index] = name:sub(5)
						banks.count = banks.count + 1
						if index > banks.last then banks.last = index end
					else
						log("Duplicate Performance Bank: " .. name)
					end
				else
					log(("Performance Bank number out of range: %s (1 to %d)"):format(name, M.Banks))
				end
			end
		end
	end
	return banks
end

-- The directory of a bank: SD:/performance/001_Name, or SD:/performance if
-- the bank does not exist (AddPerformanceBankDirName returns "" then)
function M.bank_dir(banks, bank)
	local name = banks and banks.names[bank]
	if not name then
		return M.Dir
	end
	return ("%s/%03d_%s"):format(M.Dir, bank + 1, name)
end

-- A file "*.lua" (any case). Only the long name counts: FatFs's pattern
-- also matched the 8.3 name, so "x.luabak" listed as "X~1.LUA".
local function is_perf(name, attrs)
	return attrs.mode ~= "directory" and #name >= 4 and name:sub(-4):lower() == M.Extension
end

-- Performance files of older versions (*.ini) are not read: said once per
-- directory
local told = {}
local function tell_ini(dir, n)
	if n > 0 and not told[dir] then
		told[dir] = true
		print(("perf: %s: %d .ini performance files are not read any more: convert them with tools/ini2lua.py")
			:format(dir, n))
	end
end
M.tell_ini = tell_ini

-- Lists the performances of a bank (ListPerformances). Returns
-- { names = { [index] = name }, last = highest index }; a name may be ""
-- ("000003_.lua"). Bank 0 always has "Default" (SD:/performance.lua) at
-- index 0.
function M.list_performances(banks, bank, log)
	log = log or function() end
	local perfs = { names = {}, last = 0 }
	if bank == 0 then
		perfs.names[0] = M.DefaultName
	end
	if not banks then
		return perfs
	end
	local dir = M.bank_dir(banks, bank)
	if not lfs.attributes(dir) then
		return perfs		-- C++ returns false here; the lists are the same
	end
	local ini = 0
	for name, attrs in lfs.entries(dir) do
		-- hidden (0x02) and system (0x04) entries and directories are
		-- skipped
		local hidden = bit.band(attrs.attrib, 6) ~= 0
		if attrs.mode ~= "directory" and name:sub(-4):lower() == ".ini" then
			ini = ini + 1
		end
		-- Format "000002_Name.lua": six digits, "_", name, ".lua"
		if not hidden and is_perf(name, attrs)
		   and #name > 8 and #name < 26 and name:sub(7, 7) == "_" then
			local n = stoi(name:sub(1, 6))
			if not n then
				log("Performance name not a number (the C++ version crashes): " .. name)
			else
				n = to_unsigned(n)
				if n < 1 or n >= M.PerBank + 1 then
					log(("Performance number out of range: %s (1 to %d)"):format(name, M.PerBank))
				else
					local index = n - 1
					if not perfs.names[index] then
						if index > perfs.last then perfs.last = index end
						perfs.names[index] = name:sub(1, -5):sub(8, 21)
					else
						log("Duplicate performance " .. name)
					end
				end
			end
		end
	end
	tell_ini(dir, ini)
	return perfs
end

-- The file of a performance (GetPerformanceFullFilePath)
function M.performance_path(banks, perfs, bank, index)
	if bank == 0 and index == 0 then
		return M.DefaultFile
	end
	if not banks then
		return "SD:/"		-- as C++ without a performance directory
	end
	return ("%s/%06d_%s%s"):format(M.bank_dir(banks, bank), index + 1,
					 perfs.names[index] or "", M.Extension)
end

return M
