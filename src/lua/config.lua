-- config.lua
--
-- MiniDexed system configuration (minidexed.ini).
--
-- config.load(path, platform) reads the file and returns a table with one
-- resolved value for every setting: defaults filled in, invalid values
-- replaced and derived values (EngineType, EncoderDetents, MIDI thru
-- ports, ...) worked out. It gives the same results as the former C++
-- CConfig::Load().
--
-- platform holds build constants from C++ (CConfig):
--   MinToneGenerators, AllToneGenerators, DefToneGenerators,
--   MaxNotes, DefaultNotes, MultiCore (boolean)
--
-- To add a simple setting, add a line to the "settings" table below and
-- a field to CONFIG_FIELDS in config.cpp (if C++ needs to read it).
--
-- minidexed.lua: if a file of that name sits next to the ini (for the
-- system, SD:/minidexed.lua), it runs after the ini is read, and every
-- setting it assigns replaces the ini's:
--
--   SoundDevice = "i2s"
--   LCDEnabled = true
--   NetworkIPAddress = "192.168.1.20"       -- or { 192, 168, 1, 20 }
--   if platform.MultiCore then ToneGenerators = 16 end
--
-- A value counts as if it were written in the ini (true is 1), so it is
-- checked and resolved the same way. The file runs in a sandbox: it sees
-- platform, ini(name) (the ini's text for a setting), and the math,
-- string and table libraries. On an error, or if it runs too long, it is
-- skipped as a whole and the ini stands. The C++ fallback
-- (CConfig::LoadFallback) reads only the ini.

local properties = require "properties"

local M = {}

M.File = "SD:/minidexed.ini"
M.current = nil			-- set when M.File is loaded

-- Simple settings: { name, type, default }
--   "number": unsigned number, default if absent or invalid
--   "bool":   number ~= 0
--   "string": raw text
--   "ip":     { a, b, c, d } or nil if absent or invalid
local SPI_INACTIVE, SPI_DEF_MODE, SPI_DEF_CLOCK = 255, 0, 15000

M.settings = {
	{ "USBGadget",			"bool",   0 },
	{ "USBGadgetPin",		"number", 0 },
	{ "SoundDevice",		"string", "pwm" },
	{ "SampleRate",			"number", 48000 },
	{ "QuadDAC8Chan",		"bool",   0 },
	{ "DACI2CAddress",		"number", 0 },
	{ "ChannelsSwapped",		"bool",   0 },
	{ "MIDIBaudRate",		"number", 31250 },
	{ "MIDIThruIgnoreClock",	"bool",   0 },
	{ "MIDIThruIgnoreActiveSensing","bool",   0 },
	{ "MIDIRXProgramChange",	"bool",   1 },
	{ "IgnoreAllNotesOff",		"bool",   0 },
	{ "MIDIAutoVoiceDumpOnPC",	"bool",   0 },
	{ "HeaderlessSysExVoices",	"bool",   0 },
	{ "ExpandPCAcrossBanks",	"bool",   1 },
	{ "MIDISystemCCVol",		"number", 0 },
	{ "MIDISystemCCPan",		"number", 0 },
	{ "MIDISystemCCDetune",		"number", 0 },
	{ "MIDIGlobalExpression",	"number", 0 },

	{ "LCDEnabled",			"bool",   0 },
	{ "LCDPinEnable",		"number", 4 },
	{ "LCDPinRegisterSelect",	"number", 27 },
	{ "LCDPinReadWrite",		"number", 0 },
	{ "LCDPinData4",		"number", 22 },
	{ "LCDPinData5",		"number", 23 },
	{ "LCDPinData6",		"number", 24 },
	{ "LCDPinData7",		"number", 25 },
	{ "LCDI2CAddress",		"number", 0 },

	{ "SSD1306LCDI2CAddress",	"number", 0 },
	{ "SSD1306LCDWidth",		"number", 128 },
	{ "SSD1306LCDHeight",		"number", 32 },
	{ "SSD1306LCDRotate",		"bool",   0 },
	{ "SSD1306LCDMirror",		"bool",   0 },

	{ "SPIBus",			"number", SPI_INACTIVE },
	{ "SPIMode",			"number", SPI_DEF_MODE },
	{ "SPIClockKHz",		"number", SPI_DEF_CLOCK },

	{ "ST7789Enabled",		"bool",   0 },
	{ "ST7789Data",			"number", 0 },
	{ "ST7789Select",		"number", 0 },
	{ "ST7789Reset",		"number", 0 },
	{ "ST7789Backlight",		"number", 0 },
	{ "ST7789Width",		"number", 240 },
	{ "ST7789Height",		"number", 240 },
	{ "ST7789Rotation",		"number", 0 },
	{ "ST7789SmallFont",		"bool",   0 },

	{ "LCDColumns",			"number", 16 },
	{ "LCDRows",			"number", 2 },

	{ "ButtonPinPrev",		"number", 0 },
	{ "ButtonPinNext",		"number", 0 },
	{ "ButtonPinBack",		"number", 11 },
	{ "ButtonPinSelect",		"number", 11 },
	{ "ButtonPinHome",		"number", 11 },
	{ "ButtonPinShortcut",		"number", 11 },

	{ "ButtonActionPrev",		"string", "" },
	{ "ButtonActionNext",		"string", "" },
	{ "ButtonActionBack",		"string", "doubleclick" },
	{ "ButtonActionSelect",		"string", "click" },
	{ "ButtonActionHome",		"string", "longpress" },

	{ "DoubleClickTimeout",		"number", 400 },
	{ "LongPressTimeout",		"number", 600 },

	{ "ButtonPinPgmUp",		"number", 0 },
	{ "ButtonPinPgmDown",		"number", 0 },
	{ "ButtonPinBankUp",		"number", 0 },
	{ "ButtonPinBankDown",		"number", 0 },
	{ "ButtonPinTGUp",		"number", 0 },
	{ "ButtonPinTGDown",		"number", 0 },

	{ "ButtonActionPgmUp",		"string", "" },
	{ "ButtonActionPgmDown",	"string", "" },
	{ "ButtonActionBankUp",		"string", "" },
	{ "ButtonActionBankDown",	"string", "" },
	{ "ButtonActionTGUp",		"string", "" },
	{ "ButtonActionTGDown",		"string", "" },

	{ "MIDIButtonCh",		"number", 0 },
	{ "MIDIButtonNotes",		"number", 0 },
	{ "MIDIButtonPrev",		"number", 0 },
	{ "MIDIButtonNext",		"number", 0 },
	{ "MIDIButtonBack",		"number", 0 },
	{ "MIDIButtonSelect",		"number", 0 },
	{ "MIDIButtonHome",		"number", 0 },
	{ "MIDIButtonPgmUp",		"number", 0 },
	{ "MIDIButtonPgmDown",		"number", 0 },
	{ "MIDIButtonBankUp",		"number", 0 },
	{ "MIDIButtonBankDown",		"number", 0 },
	{ "MIDIButtonTGUp",		"number", 0 },
	{ "MIDIButtonTGDown",		"number", 0 },

	{ "EncoderEnabled",		"bool",   0 },
	{ "EncoderPinClock",		"number", 10 },
	{ "EncoderPinData",		"number", 9 },
	{ "EncoderRebootHold",		"number", 120 },

	{ "MIDIDumpEnabled",		"bool",   0 },
	{ "ProfileEnabled",		"bool",   0 },
	{ "PerformanceSelectToLoad",	"bool",   0 },
	{ "PerformanceSelectChannel",	"number", 0 },

	{ "NetworkEnabled",		"bool",   0 },
	{ "NetworkDHCP",		"bool",   0 },
	{ "NetworkType",		"string", "wlan" },
	{ "NetworkHostname",		"string", "MiniDexed" },
	{ "NetworkIPAddress",		"ip" },
	{ "NetworkSubnetMask",		"ip" },
	{ "NetworkDefaultGateway",	"ip" },
	{ "NetworkDNSServer",		"ip" },
	{ "NetworkSyslogEnabled",	"bool",   0 },
	{ "NetworkSyslogServerIPAddress","ip" },
	{ "NetworkFTPEnabled",		"bool",   0 },
	{ "UDPMIDIEnabled",		"bool",   0 },
	{ "UDPMIDIIPAddress",		"ip" },

	{ "MasterVolume",		"number", 64 },

	{ "LuaScripts",			"bool",   1 },	-- load SD:/lua/scripts/*.lua
	{ "LuaScriptSysEx",		"bool",   1 },	-- accept scripts over SysEx

	-- the watchdog and the full reset (Step 8, luaengine.cpp)
	{ "LuaWatchdogTakeover",	"number", 100 },	-- ms; 0: off
	{ "LuaWatchdogStop",		"number", 1000 },	-- ms; 0: never
	{ "LuaWatchdogReboot",		"number", 0 },		-- s; 0: never
	{ "ResetButtonPin",		"number", 0 },
	{ "ResetButtonHold",		"number", 3000 },	-- ms
}

local readers = {
	number = function (p, name, default) return p:number(name, default) end,
	bool   = function (p, name, default) return p:number(name, default) ~= 0 end,
	string = function (p, name, default) return p:string(name, default) end,
	ip     = function (p, name)          return p:ip(name) end,
}

-- "in,out" -> in, out; both empty unless both parts are non-empty
local function thru_ports(p, name)
	local arg = p:string(name)
	if arg then
		local pos = arg:find(",", 1, true)
		if pos then
			local from, to = arg:sub(1, pos - 1), arg:sub(pos + 1)
			if from ~= "" and to ~= "" then
				return from, to
			end
		end
	end
	return "", ""
end

local ENGINE_MSFA, ENGINE_MKI, ENGINE_OPL = 0, 1, 2
local ENCODER_DETENTS = { full = 4, half = 2, quarter = 1 }

---------------------------------------------------------------------------
-- minidexed.lua

M.LuaMaxInstructions = 10000000	-- then the file is stopped

-- A Lua value as the ini would have it, or nil if it cannot be one
local function as_text(v)
	local t = type(v)
	if t == "boolean" then
		return v and "1" or "0"
	elseif t == "number" then
		if v == math.floor(v) then return ("%d"):format(v) end
		return tostring(v)
	elseif t == "string" then
		return v
	elseif t == "table" and #v == 4 then		-- an IP address
		for i = 1, 4 do
			if type(v[i]) ~= "number" then return nil end
		end
		return table.concat(v, ".")
	end
	return nil
end

-- Runs the Lua file (if it exists) and puts the settings it assigns into
-- the properties p. Returns a list of warnings and an error, or nil.
local function apply_lua(p, path, platform)
	local f = io.open(path, "rb")
	if not f then return {}, nil end
	local source = f:read("*a")
	f:close()
	local chunk, err = loadstring(source, "@" .. path)
	if not chunk then return {}, err end

	local pf = {}
	for k, v in pairs(platform or {}) do pf[k] = v end
	local sandbox = {
		platform = pf,
		ini = function(name) return p:string(name) end,
		math = math, string = string, table = table,
		tonumber = tonumber, tostring = tostring, type = type,
		pairs = pairs, ipairs = ipairs, print = print,
		error = error, assert = assert, select = select,
	}
	local env = setmetatable({}, { __index = sandbox })
	setfenv(chunk, env)

	-- A step limit: interpreted only, as compiled code does not count
	jit.off(chunk, true)
	debug.sethook(function() error("runs too long", 2) end, "", M.LuaMaxInstructions)
	local ok, run_err = pcall(chunk)
	debug.sethook()
	if not ok then return {}, tostring(run_err) end

	local warnings, set = {}, {}
	local names = {}
	for name in pairs(env) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		local v = env[name]
		if type(v) ~= "function" then	-- helpers are allowed
			local text = as_text(v)
			if text then
				set[name] = text
			else
				warnings[#warnings + 1] = ("%s: not a setting value"):format(name)
			end
		end
	end
	for name, text in pairs(set) do p.props[name] = text end
	return warnings, nil, set
end

-- Records the names the resolution reads, to find unknown settings
local function recorder(p, asked)
	local q = setmetatable({}, { __index = function(_, method)
		local f = p[method]
		if type(f) ~= "function" then return f end
		return function(_, name, ...)
			asked[name] = true
			return f(p, name, ...)
		end
	end })
	return q
end

-- Returns the resolved configuration table, and a parse error message or nil
function M.load(path, platform)
	platform = platform or M.platform
	M.platform = platform		-- for later loads (tests)
	local p, err = properties.load(path)
	local c = {}

	local lua_path = path:match("^(.*)%.[Ii][Nn][Ii]$")
	local warnings, lua_err, set = {}, nil, nil
	if lua_path and rawget(_G, "MINIDEXED_SAFE") then
		print(("config: safe mode, %s.lua not read"):format(lua_path))
		lua_path = nil
	end
	if lua_path then
		lua_path = lua_path .. ".lua"
		warnings, lua_err, set = apply_lua(p, lua_path, platform)
		if lua_err then
			print(("config: %s skipped: %s"):format(lua_path, lua_err))
		elseif set and next(set) then
			local n = 0
			for _ in pairs(set) do n = n + 1 end
			print(("config: %d settings from %s"):format(n, lua_path))
		end
	end
	local asked = {}
	p = recorder(p, asked)

	for _, s in ipairs(M.settings) do
		c[s[1]] = readers[s[2]](p, s[1], s[3])
	end

	-- Number of tone generators and polyphony: only min or max TGs
	c.ToneGenerators = p:number("ToneGenerators", platform.DefToneGenerators)
	if c.ToneGenerators ~= platform.MinToneGenerators
	   and c.ToneGenerators ~= platform.AllToneGenerators then
		c.ToneGenerators = platform.DefToneGenerators
	end
	c.Polyphony = p:number("Polyphony", platform.DefaultNotes)
	if c.Polyphony > platform.MaxNotes then
		c.Polyphony = platform.DefaultNotes
	end

	-- May be overridden later by the USBGadgetPin state
	c.USBGadgetMode = c.USBGadget

	-- Audio chunk size defaults depend on the device and the core count
	local chunk
	if c.SoundDevice == "hdmi" then
		chunk = 384 * 6
	elseif platform.MultiCore then
		chunk = c.QuadDAC8Chan and 1024 or 256		-- 128 per channel
	else
		chunk = 1024
	end
	c.ChunkSize = p:number("ChunkSize", chunk)

	local engine = p:number("EngineType", 1)
	c.EngineType = engine == 2 and ENGINE_MKI or engine == 3 and ENGINE_OPL or ENGINE_MSFA

	c.MIDIThruIn, c.MIDIThruOut = thru_ports(p, "MIDIThru")
	c.MIDIThru2In, c.MIDIThru2Out = thru_ports(p, "MIDIThru2")

	c.EncoderDetents = ENCODER_DETENTS[p:string("EncoderResolution", "full")] or 4

	for name in pairs(set or {}) do
		if not asked[name] then
			warnings[#warnings + 1] = ("%s: not a setting"):format(name)
		end
	end
	table.sort(warnings)
	for _, w in ipairs(warnings) do print(("config: %s: %s"):format(lua_path, w)) end
	M.lua_warnings, M.lua_error = warnings, lua_err

	if path == M.File then
		M.current = c	-- the system configuration, for other modules
	end
	return c, err
end

return M
