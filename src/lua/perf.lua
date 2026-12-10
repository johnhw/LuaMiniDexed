-- perf.lua: performance files and performance banks.
--
-- A performance is a properties (.ini) file with settings for each tone
-- generator (TG) and the effects. Banks are directories on the SD card:
--
--   SD:/performance.ini                       bank 1, performance 1 ("Default")
--   SD:/performance/001_Bank Name/            bank 1 (index 0)
--   SD:/performance/002_Other/000002_Pad.ini  bank 2, performance 2 (index 1)
--
-- This is a port of CPerformanceConfig (src/performanceconfig.cpp) and must
-- behave exactly like it until the C++ version is removed; the quirks noted
-- below are deliberate. Indices are 0-based here, as in C++; files and the
-- user see them 1-based.

local properties = require "properties"
local lfs = require "lfs"
local bit = require "bit"

local M = {}

M.Banks = 128			-- NUM_PERFORMANCE_BANKS
M.PerBank = 128			-- NUM_PERFORMANCES
M.Dir = "SD:/performance"
M.DefaultFile = "SD:/performance.ini"
M.DefaultName = "Default"

-- MIDI channel values (CMIDIDevice::TChannel): 0..15, omni, disabled
M.Omni = 16
M.Disabled = 17

-- Settings for each TG, in file order: { name, default, kind }
-- kind: nil (unsigned number), "signed", "bool" or "string"
M.tg_settings = {
	{ "BankNumber", 0 },
	{ "VoiceNumber", 1 },		-- 1-based in the file, 0-based in memory
	{ "MIDIChannel", 0 },		-- file: 0 off, 1-16, >16 omni (saved as 255)
	{ "Volume", 100 },
	{ "Pan", 64 },
	{ "Detune", 0, "signed" },
	{ "Cutoff", 99 },
	{ "Resonance", 0 },
	{ "NoteLimitLow", 0 },
	{ "NoteLimitHigh", 127 },
	{ "NoteShift", 0, "signed" },
	{ "ReverbSend", 50 },
	{ "PitchBendRange", 2 },
	{ "PitchBendStep", 0 },
	{ "PortamentoMode", 0 },
	{ "PortamentoGlissando", 0 },
	{ "PortamentoTime", 0 },
	{ "VoiceData", "", "string" },	-- 156 hex bytes, or empty
	{ "MonoMode", 0, "bool" },
	{ "ModulationWheelRange", 99 },
	{ "ModulationWheelTarget", 1 },
	{ "FootControlRange", 99 },
	{ "FootControlTarget", 0 },
	{ "BreathControlRange", 99 },
	{ "BreathControlTarget", 0 },
	{ "AftertouchRange", 99 },
	{ "AftertouchTarget", 0 },
}

-- Global settings, in file order
M.global_settings = {
	{ "CompressorEnable", 1, "bool" },
	{ "ReverbEnable", 1, "bool" },
	{ "ReverbSize", 70 },
	{ "ReverbHighDamp", 50 },
	{ "ReverbLowDamp", 50 },
	{ "ReverbLowPass", 30 },
	{ "ReverbDiffusion", 65 },
	{ "ReverbLevel", 99 },
}

local function get(props, name, default, kind)
	if kind == "signed" then
		return props:signed(name, default)
	elseif kind == "string" then
		return props:string(name, default)
	elseif kind == "bool" then
		return props:number(name, default) ~= 0
	end
	return props:number(name, default)
end

-- Reads the settings from a properties object. Returns perf, has_channels.
-- perf = { tg = { [0] = {...}, ... }, <globals> }, with the values as the
-- synthesizer uses them (0-based voice, channel values as above, booleans).
-- Every TG up to tg_count-1 is read, as C++ reads
-- CConfig::AllToneGenerators. has_channels is true if any TG has a MIDI
-- channel (CPerformanceConfig::Load's result).
function M.parse(props, tg_count)
	local perf = { tg = {} }
	local has_channels = false
	for t = 0, tg_count - 1 do
		local tg = {}
		for _, s in ipairs(M.tg_settings) do
			tg[s[1]] = get(props, s[1] .. (t + 1), s[2], s[3])
		end
		if tg.VoiceNumber > 0 then
			tg.VoiceNumber = tg.VoiceNumber - 1
		end
		local ch = tg.MIDIChannel
		if ch == 0 then
			tg.MIDIChannel = M.Disabled
		elseif ch <= 16 then
			tg.MIDIChannel = ch - 1
			has_channels = true
		else
			tg.MIDIChannel = M.Omni
			has_channels = true
		end
		perf.tg[t] = tg
	end
	for _, s in ipairs(M.global_settings) do
		perf[s[1]] = get(props, s[1], s[2], s[3])
	end
	return perf, has_channels
end

-- On a syntax error nothing is returned: C++ then keeps the settings of the
-- previous performance (CPerformanceConfig::Load returns early).
function M.load(path, tg_count)
	local props, err = properties.load(path)
	if err then
		return nil, err
	end
	return M.parse(props, tg_count)
end

-- unsigned (32-bit) arithmetic, as in C++
local function u32(n)
	return n % 4294967296
end

local function format_value(value, kind)
	if kind == "string" then
		return value
	elseif kind == "bool" then
		return value and "1" or "0"
	elseif kind == "signed" then
		return ("%d"):format(value)
	end
	return ("%d"):format(u32(value))
end

-- The text CPerformanceConfig::Save writes for TGs 0..tg_count-1, then
-- the { key, value } pairs of extra (from scripts), if given
function M.serialize(perf, tg_count, extra)
	local list = {}
	for t = 0, tg_count - 1 do
		local tg = perf.tg[t]
		for _, s in ipairs(M.tg_settings) do
			local name, kind = s[1], s[3]
			local value = tg[name]
			if name == "VoiceNumber" then
				value = value + 1
			elseif name == "MIDIChannel" then
				if value < 16 then
					value = value + 1
				elseif value == M.Omni then
					value = 255
				else
					value = 0
				end
			end
			list[#list + 1] = { name .. (t + 1), format_value(value, kind) }
		end
	end
	for _, s in ipairs(M.global_settings) do
		list[#list + 1] = { s[1], format_value(perf[s[1]], s[3]) }
	end
	for _, kv in ipairs(extra or {}) do
		list[#list + 1] = { tostring(kv[1]), tostring(kv[2]) }
	end
	return properties.serialize(list)
end

function M.save(path, perf, tg_count)
	local f, err = io.open(path, "wb")
	if not f then return nil, err end
	local ok, werr = f:write(M.serialize(perf, tg_count))
	f:close()
	if not ok then return nil, werr end
	return true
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
		-- Format "001_Bank Name": three digits, "_", name
		if attrs.mode == "directory"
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

-- FatFs pattern "*.ini" (f_findfirst): case-insensitive, and it also
-- matches the 8.3 name, so "x.inibak" matches as "X~1.INI"
local function is_ini(name, attrs)
	local function match(n) return #n >= 4 and n:sub(-4):lower() == ".ini" end
	return match(name) or match(attrs.altname)
end

-- Lists the performances of a bank (ListPerformances). Returns
-- { names = { [index] = name }, last = highest index }; a name may be ""
-- (no valid performance, see below). Bank 0 always has
-- "Default" (SD:/performance.ini) at index 0.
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
	for name, attrs in lfs.entries(dir) do
		-- hidden (0x02) and system (0x04) entries are skipped; directories
		-- are not (C++ does not check)
		local hidden = bit.band(attrs.attrib, 6) ~= 0
		-- Format "000002_Name.ini": six digits, "_", name, ".ini"
		if not hidden and is_ini(name, attrs)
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
					-- "000003_.ini" gives an empty name: that counts as
					-- no performance, but does move "last" (as in C++)
					if (perfs.names[index] or "") == "" then
						if index > perfs.last then perfs.last = index end
						perfs.names[index] = name:sub(1, -5):sub(8, 21)
					else
						log("Duplicate performance " .. name)
					end
				end
			end
		end
	end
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
	return ("%s/%06d_%s.ini"):format(M.bank_dir(banks, bank), index + 1,
					 perfs.names[index] or "")
end

return M
