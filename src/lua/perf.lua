-- perf.lua: performance files and performance banks.
--
-- A performance is a Lua file (datafile.lua) with settings for each tone
-- generator (TG) and the effects:
--
--   return {
--   	tg = {
--   		{ voice = 5, channel = 1, pan = 40 },		-- TG 1
--   		{ voice = 5, channel = 1, pan = 88, detune = 7 },	-- TG 2
--   	},
--   	effects = { reverb = { size = 0.8 }, delay = { level = 0.3 } },
--   }
--
-- A TG setting left out has its default (M.tg_schema), as does a TG left
-- out; a file is saved with only what differs from the defaults. effects
-- lists only what differs from the settings (their reverb, delay, chorus
-- and eq sections, in the same units: fx.lua). scripts = { ... } holds
-- what scripts save with a performance (the performance.save hook). Banks
-- are directories on the SD card:
--
--   SD:/performance.lua                       bank 1, performance 1 ("Default")
--   SD:/performance/001_Bank Name/            bank 1 (index 0)
--   SD:/performance/002_Other/000002_Pad.lua  bank 2, performance 2 (index 1)
--
-- tools/ini2lua.py converts the .ini files of older versions. Indices are
-- 0-based here; files and the user see them 1-based.

local datafile = require "datafile"
local lfs = require "lfs"
local bit = require "bit"

local M = {}

M.Banks = 128			-- performance banks
M.PerBank = 128			-- performances in a bank
M.MaxInstructions = 10000000	-- a file that runs longer is stopped (as the settings)
M.Dir = "SD:/performance"
M.DefaultFile = "SD:/performance.lua"
M.DefaultName = "Default"
M.Extension = ".lua"

-- MIDI channel values (channels.lua): 0..15, omni, disabled
M.Omni = require("channels").Omni
M.Disabled = require("channels").Disabled

-- A TG's settings, one row each, in the order of the file (and the order
-- performance.lua applies them in):
--
--   { path, kind, default, min = , max = , choices = , param = , doc = }
--
--   path     where it is in a TG's table ("pitch_bend.range")
--   kind     "number" (whole, min to max), "real" (min to max), "bool",
--            "string", "channel" (1-16, "omni" or "off"), "choice" (one of
--            choices), "voice" (1-32), "response" (a name or a table, as
--            lua/response.lua takes it)
--   default  as the file has it
--   param    the synth parameter (lua/synth.lua: synth.set and get) it is;
--            performance.lua sets and reads it so. Rows without one are
--            bound there by hand. A param row's range is the setting's,
--            within C++'s (core/tgparam.h: what the engine takes).
--   doc      what it is, for the documentation
--
-- A value out of range is kept to the range, and a value of the wrong
-- kind gives the default; both are warnings.
local Controllers = {	-- the modulation sources: { path, C++'s prefix }, in the engine's order
	{ "mod_wheel", "mw" }, { "foot_control", "fc" },
	{ "breath_control", "bc" }, { "aftertouch", "at" },
}
M.Controllers = Controllers

M.tg_schema = {
	{ "bank", "number", 0, min = 0, max = 16383, doc = "voice bank" },
	{ "voice", "voice", 1, min = 1, max = 32 },
	{ "channel", "channel", "off", doc = "1-16, \"omni\" or \"off\"" },
	{ "device", "string", "", doc = "the MIDI inputs the TG plays from, e.g. \"umidi1\" or \"umidi1,ttyS1\"; empty: any" },
	{ "volume", "number", 100, min = 0, max = 127, param = "volume" },
	{ "pan", "number", 64, min = 0, max = 127, param = "pan", doc = "0 left, 64 centre, 127 right" },
	{ "detune", "number", 0, min = -99, max = 99, param = "master_tune", doc = "cents" },
	{ "cutoff", "number", 99, min = 0, max = 99, param = "cutoff" },
	{ "resonance", "number", 0, min = 0, max = 99, param = "resonance" },
	{ "note_low", "number", 0, min = 0, max = 127, doc = "the lowest note played (0: C-2)" },
	{ "note_high", "number", 127, min = 0, max = 127, doc = "the highest (127: G8)" },
	{ "note_shift", "number", 0, min = -24, max = 24, doc = "semitones" },
	{ "note_filter.every", "number", 1, min = 1, max = 12, doc = "the TG plays every Nth note number (1: all)" },
	{ "note_filter.offset", "number", 0, min = 0, max = 11, doc = "those whose number mod every is this" },
	{ "reverb_send", "number", 50, min = 0, max = 99, param = "reverb_send" },
	{ "delay_send", "number", 50, min = 0, max = 99, param = "delay_send", doc = "the TG's level into the delay" },
	{ "delay_ms", "real", 0, min = 0, max = 200, doc = "the TG sounds this many ms late (to layer it behind another, or as a slapback)" },
	{ "compressor", "bool", true, param = "compressor" },
	{ "mono", "bool", false, param = "mono" },
	{ "pitch_bend.range", "number", 2, min = 0, max = 12, param = "pb_range", doc = "semitones" },
	{ "pitch_bend.step", "number", 0, min = 0, max = 12, param = "pb_step", doc = "0: smooth" },
	{ "portamento.mode", "choice", "fingered", choices = { "fingered", "full_time" }, param = "porta_mode" },
	{ "portamento.glissando", "bool", false, param = "porta_gliss" },
	{ "portamento.time", "number", 0, min = 0, max = 99, param = "porta_time" },
	-- each controller: its range, and what it moves (pitch, amplitude, EG bias)
	{ "mod_wheel.range", "number", 99, min = 0, max = 99, param = "mw_range" },
	{ "mod_wheel.pitch", "bool", true, param = "mw_pitch" },
	{ "mod_wheel.amplitude", "bool", false, param = "mw_amplitude" },
	{ "mod_wheel.eg_bias", "bool", false, param = "mw_eg_bias" },
	{ "foot_control.range", "number", 99, min = 0, max = 99, param = "fc_range" },
	{ "foot_control.pitch", "bool", false, param = "fc_pitch" },
	{ "foot_control.amplitude", "bool", false, param = "fc_amplitude" },
	{ "foot_control.eg_bias", "bool", false, param = "fc_eg_bias" },
	{ "breath_control.range", "number", 99, min = 0, max = 99, param = "bc_range" },
	{ "breath_control.pitch", "bool", false, param = "bc_pitch" },
	{ "breath_control.amplitude", "bool", false, param = "bc_amplitude" },
	{ "breath_control.eg_bias", "bool", false, param = "bc_eg_bias" },
	{ "aftertouch.range", "number", 99, min = 0, max = 99, param = "at_range" },
	{ "aftertouch.pitch", "bool", false, param = "at_pitch" },
	{ "aftertouch.amplitude", "bool", false, param = "at_amplitude" },
	{ "aftertouch.eg_bias", "bool", false, param = "at_eg_bias" },
	{ "response.velocity", "response", "linear", doc = "linear, soft, hard, s-curve, a name a script defined, or a table (lua/response.lua)" },
	{ "response.mod_wheel", "response", "linear" },
	{ "response.foot_control", "response", "linear" },
	{ "response.breath_control", "response", "linear" },
	{ "response.aftertouch", "response", "linear" },
	{ "voice_data", "string", "", doc = "the voice itself: 156 hex bytes (\"5F 1D 14 ...\") or a voice table (lua/patch.lua); empty: the bank's voice" },
}

-- The performance's own settings, apart from its TGs
M.extra_schema = {
	{ "midi_thru.from", "string", "", doc = "MIDI thru route 1 for this performance, e.g. \"umidi1\"; empty: as the settings have it" },
	{ "midi_thru.to", "string", "", doc = "e.g. \"ttyS1\"" },
}

-- The settings by path, and by synth parameter
M.by_path, M.by_param = {}, {}
for _, s in ipairs(M.tg_schema) do
	M.by_path[s[1]] = s
	if s.param then M.by_param[s.param] = s end
end
for _, s in ipairs(M.extra_schema) do M.by_path[s[1]] = s end

local function whole(v)
	return type(v) == "number" and v == math.floor(v) and v > -2^53 and v < 2^53
end

-- A file value, checked: the value (kept to the range), and whether it was
-- changed; nil if it is not one
local check = {
	number = function(v, s)
		if not whole(v) then return nil end
		if v < s.min then return s.min, true end
		if v > s.max then return s.max, true end
		return v
	end,
	real = function(v, s)
		if type(v) ~= "number" or v ~= v then return nil end
		if v < s.min then return s.min, true end
		if v > s.max then return s.max, true end
		return v
	end,
	bool = function(v) if type(v) == "boolean" then return v end end,
	string = function(v) if type(v) == "string" then return v end end,
	channel = function(v)
		if v == "off" or v == "omni" then return v end
		if whole(v) and v >= 1 and v <= 16 then return v end
	end,
	choice = function(v, s)
		for _, c in ipairs(s.choices) do if v == c then return v end end
	end,
	response = function(v) if type(v) == "string" or type(v) == "table" then return v end end,
}
check.voice = check.number

-- A file value of a setting (its row or path), checked: the value (kept to
-- the range) and whether it was changed; nil if it is not one
function M.check(s, v)
	if type(s) == "string" then s = M.by_path[s] end
	return check[s[2]](v, s)
end

-- A file value as the synthesizer has it (M.memory) and back (M.file):
-- channels 0..15, omni or disabled; voices 0-31; choices 0, 1, ...;
-- booleans 1 and 0. s: the setting's row (or its path).
function M.memory(s, v)
	if type(s) == "string" then s = M.by_path[s] end
	local kind = s[2]
	if kind == "channel" then
		if v == "off" then return M.Disabled end
		if v == "omni" then return M.Omni end
		return v - 1
	elseif kind == "voice" then
		return v - 1
	elseif kind == "choice" then
		for i, c in ipairs(s.choices) do if v == c then return i - 1 end end
		return 0
	elseif kind == "bool" and s.param then
		return v and 1 or 0
	end
	return v
end

function M.file(s, v)
	if type(s) == "string" then s = M.by_path[s] end
	local kind = s[2]
	if kind == "channel" then
		if v == M.Omni then return "omni" end
		if v < 16 then return v + 1 end
		return "off"
	elseif kind == "voice" then
		return v + 1
	elseif kind == "choice" then
		return s.choices[v + 1] or s.choices[1]
	elseif kind == "bool" and s.param then
		return v ~= 0 and v ~= false
	end
	return v
end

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

-- One setting from a file's table, checked, or the default; a warning
-- ("tg[2].pan") for one that was not used as given
local function get(t, s, warnings, where)
	local v = lookup(t, s[1])
	if v == nil then return s[3] end
	local value, changed = check[s[2]](v, s)
	if value == nil then
		warnings[#warnings + 1] = where .. s[1]
		return s[3]
	end
	if changed then warnings[#warnings + 1] = where .. s[1] .. " (kept to its range)" end
	return value
end

-- The settings a TG's table has that are not settings
local function unknown(file, warnings, where)
	for k, v in pairs(file) do
		if type(v) == "table" and k ~= "voice_data" then
			for k2 in pairs(v) do
				if not M.by_path[k .. "." .. tostring(k2)] then
					warnings[#warnings + 1] = ("%s%s.%s (not a setting)"):format(where, tostring(k), tostring(k2))
				end
			end
		elseif not M.by_path[k] then
			warnings[#warnings + 1] = ("%s%s (not a setting)"):format(where, tostring(k))
		end
	end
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
		local where = ("tg[%d]."):format(t + 1)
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
				warnings[#warnings + 1] = ("%svoice_data: %s"):format(where, err)
			end
			file = copy
		end
		for _, s in ipairs(M.tg_schema) do
			put(tg, s[1], get(file, s, warnings, where))
		end
		unknown(file, warnings, where)
		if tg.channel ~= "off" then
			has_channels = true
		end
		perf.tg[t] = tg
		if step then step() end
	end
	perf.effects = type(root.effects) == "table" and root.effects or nil
	for _, s in ipairs(M.extra_schema) do
		put(perf, s[1], get(root, s, warnings, ""))
	end
	if type(root.scripts) == "table" then perf.scripts = root.scripts end
	return perf, has_channels, warnings
end

-- Runs a performance file's text. Returns its table, or nil and an error.
function M.run(text, name)
	-- a file that loops is stopped in tens of ms, not by the watchdog (1 s)
	return datafile.run(text, name or "performance", {}, { max_instructions = M.MaxInstructions })
end

-- Loads a performance file: perf, has_channels; or nil and an error (the
-- settings of the previous performance then stay).
function M.load(path, tg_count)
	local text, err = datafile.read(path)
	if not text then return nil, err end
	local root
	root, err = M.run(text, path)
	if not root then return nil, err end
	local p, has_channels = M.parse(root, tg_count)
	return p, has_channels
end

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

-- [(key, value or { (key, value) })] in schema order, a group's settings
-- joined (pitch_bend = { range = 4 }); settings at their default left out
local function items(schema, values)
	local out, groups = {}, {}
	for _, s in ipairs(schema) do
		local group, key = s[1]:match("^([%w_]+)%.([%w_]+)$")
		local v = lookup(values, s[1])
		if v == nil or same(v, s[3]) then
			-- the default: left out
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

local function value_text(v)
	if type(v) == "table" then return datafile.serialize(v):gsub("%s+", " ") end
	return datafile.value_text(v)
end

local function item_text(item)
	local v = item[2]
	if type(v) == "table" then
		local fields = {}
		for i, f in ipairs(v) do fields[i] = f[1] .. " = " .. value_text(f[2]) end
		return item[1] .. " = { " .. table.concat(fields, ", ") .. " },"
	end
	return item[1] .. " = " .. value_text(v) .. ","
end

-- The text of a performance file for TGs 0..tg_count-1 (tools/ini2lua.py
-- writes the same), with scripts = extra if extra has anything in it.
-- step, if given, is called after each TG (to yield).
function M.serialize(perf, tg_count, extra, step)
	local out = { "-- MiniDexed performance", "return {", "\ttg = {" }
	for t = 0, tg_count - 1 do
		local list = items(M.tg_schema, perf.tg[t])
		if #list == 0 then
			out[#out + 1] = ("\t\t{},\t-- TG %d"):format(t + 1)
		else
			out[#out + 1] = ("\t\t{\t-- TG %d"):format(t + 1)
			for _, item in ipairs(list) do
				out[#out + 1] = "\t\t\t" .. item_text(item)
			end
			out[#out + 1] = "\t\t},"
		end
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

-- Lists the bank directories in SD:/performance: "001_Bank Name", the
-- number (1 to M.Banks), "_", the name. Returns { names = { [index] =
-- name }, dirs = { [index] = directory name }, last = highest index,
-- count = n }, or nil if there is no
-- performance directory.
function M.list_banks(log)
	log = log or function() end
	if not lfs.attributes(M.Dir) then
		return nil
	end
	local banks = { names = {}, dirs = {}, last = 0, count = 0 }
	for name, attrs in lfs.entries(M.Dir) do
		-- hidden and system directories are skipped, as performance files are
		local number, title = name:match("^(%d+)_(.+)$")
		if attrs.mode == "directory" and bit.band(attrs.attrib, 6) == 0 and number then
			local n = tonumber(number)
			if n > 0 and n <= M.Banks then
				local index = n - 1
				if not banks.names[index] then
					banks.names[index], banks.dirs[index] = title, name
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
	return banks
end

-- The directory of a bank: SD:/performance/001_Name, or SD:/performance if
-- the bank does not exist
function M.bank_dir(banks, bank)
	local name = banks and banks.names[bank]
	if not name then
		return M.Dir
	end
	return M.Dir .. "/" .. (banks.dirs and banks.dirs[bank] or ("%03d_%s"):format(bank + 1, name))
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

-- Lists the performances of a bank: files "000002_Name.lua", the number
-- (1 to M.PerBank), "_", the name. Returns { names = { [index] = name },
-- files = { [index] = file name }, last = highest index }; a name may be "" ("000003_.lua"). Bank 0 always
-- has "Default" (SD:/performance.lua) at index 0.
function M.list_performances(banks, bank, log)
	log = log or function() end
	local perfs = { names = {}, files = {}, last = 0 }
	if bank == 0 then
		perfs.names[0] = M.DefaultName
	end
	if not banks then
		return perfs
	end
	local dir = M.bank_dir(banks, bank)
	if not lfs.attributes(dir) then
		return perfs
	end
	local ini = 0
	for name, attrs in lfs.entries(dir) do
		-- hidden (0x02) and system (0x04) entries and directories are
		-- skipped
		local hidden = bit.band(attrs.attrib, 6) ~= 0
		if attrs.mode ~= "directory" and name:sub(-4):lower() == ".ini" then
			ini = ini + 1
		end
		local number, title = name:match("^(%d+)_(.*)%.[lL][uU][aA]$")
		if not hidden and attrs.mode ~= "directory" and number then
			local n = tonumber(number)
			if n < 1 or n > M.PerBank then
				log(("Performance number out of range: %s (1 to %d)"):format(name, M.PerBank))
			else
				local index = n - 1
				if not perfs.names[index] then
					if index > perfs.last then perfs.last = index end
					perfs.names[index], perfs.files[index] = title, name
				else
					log("Duplicate performance " .. name)
				end
			end
		end
	end
	tell_ini(dir, ini)
	return perfs
end

-- The file of a performance
function M.performance_path(banks, perfs, bank, index)
	if bank == 0 and index == 0 then
		return M.DefaultFile
	end
	if not banks then
		return "SD:/"		-- no performance directory
	end
	local file = perfs.files and perfs.files[index]
		or ("%06d_%s%s"):format(index + 1, perfs.names[index] or "", M.Extension)
	return M.bank_dir(banks, bank) .. "/" .. file
end

return M
