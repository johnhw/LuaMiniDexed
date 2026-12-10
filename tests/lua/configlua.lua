-- Test of minidexed.lua, the Lua settings read after the ini (lua/config.lua).
-- Run with the console command "test configlua".
--
-- Writes an ini and a Lua file into SD:/test/configlua/ and checks the
-- resolved settings. Each check logs a line only if it fails; the hash
-- covers every check's name and result.

local config = require "config"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}

local Dir = "SD:/test/configlua"
local Ini = Dir .. "/minidexed.ini"
local Lua = Dir .. "/minidexed.lua"

local function write(path, text)
	local f = assert(io.open(path, "wb"))
	f:write(text)
	f:close()
end

local IniText = [[
SoundDevice=pwm
LCDEnabled=0
MIDIBaudRate=31250
NetworkHostname=FromIni
NetworkIPAddress=10.0.0.1
EngineType=1
]]

-- Loads with this Lua file (nil: none); returns the settings, warnings, error
local function load(lua)
	os.remove(Lua)
	if lua then write(Lua, lua) end
	local c = config.load(Ini)
	return c, table.concat(config.lua_warnings or {}, "; "), config.lua_error
end

function M.run(log)
	local h = hash.new()
	local count, failed = 0, 0
	local function check(name, got, want)
		count = count + 1
		if got ~= want then
			failed = failed + 1
			log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
		end
		h:add(name):add(tostring(got))
	end

	if not lfs.attributes(Dir) then lfs.mkdir(Dir) end
	write(Ini, IniText)

	-- No Lua file: the ini alone
	local c, w, e = load(nil)
	check("ini: sound", c.SoundDevice, "pwm")
	check("ini: no warnings", w, "")
	check("ini: no error", e, nil)

	-- Every kind of value
	c, w, e = load([[
		SoundDevice = "i2s"
		LCDEnabled = true
		MIDIBaudRate = 115200
		NetworkIPAddress = "192.168.1.20"
		NetworkDefaultGateway = { 192, 168, 1, 1 }
		EngineType = 2
		MIDIThru = "umidi1,ttyS1"
		EncoderResolution = "half"
		ToneGenerators = platform.AllToneGenerators
		NetworkHostname = ini("NetworkHostname") .. "-lua"
		local function helper() return 1 end
		Twice = helper		-- a function: ignored
	]])
	check("lua: no error", e, nil)
	check("lua: no warnings", w, "")
	check("string", c.SoundDevice, "i2s")
	check("bool", c.LCDEnabled, true)
	check("number", c.MIDIBaudRate, 115200)
	check("ip string", table.concat(c.NetworkIPAddress, "."), "192.168.1.20")
	check("ip table", table.concat(c.NetworkDefaultGateway, "."), "192.168.1.1")
	check("derived: engine", c.EngineType, 1)		-- 2 is MKI (1)
	check("derived: thru in", c.MIDIThruIn, "umidi1")
	check("derived: thru out", c.MIDIThruOut, "ttyS1")
	check("derived: detents", c.EncoderDetents, 2)
	check("platform", c.ToneGenerators, config.platform.AllToneGenerators)
	check("ini()", c.NetworkHostname, "FromIni-lua")

	-- Checked as the ini would be: a bad value gives the default
	c, w, e = load([[ MIDIBaudRate = -5; LCDEnabled = false; NetworkIPAddress = "300.1.1.1" ]])
	check("bad number: default", c.MIDIBaudRate, 31250)
	check("false", c.LCDEnabled, false)
	check("bad ip", c.NetworkIPAddress, nil)

	-- Unknown names and values that are no setting
	c, w, e = load([[ SoundDevise = "i2s"; Coords = { 1, 2 }; MasterVolume = 80 ]])
	check("warnings", w, "Coords: not a setting value; SoundDevise: not a setting")
	check("known still set", c.MasterVolume, 80)

	-- Errors: the whole file is skipped, the ini stands
	c, w, e = load([[ SoundDevice = = "i2s" ]])
	check("syntax error", e and e:match("unexpected symbol") ~= nil, true)
	check("syntax error: ini", c.SoundDevice, "pwm")
	c, w, e = load([[ SoundDevice = "i2s"; error("oops") ]])
	check("runtime error", e and e:match("oops") ~= nil, true)
	check("runtime error: ini", c.SoundDevice, "pwm")
	c, w, e = load([[ SoundDevice = "i2s"; while true do end ]])
	check("endless loop stopped", e and e:match("runs too long") ~= nil, true)
	check("endless loop: ini", c.SoundDevice, "pwm")
	c, w, e = load([[ SoundDevice = "i2s"; require("native") ]])
	check("sandbox: no require", e ~= nil, true)
	c, w, e = load([[ SoundDevice = io and "io" or "none" ]])
	check("sandbox: no io", c.SoundDevice, "none")

	os.remove(Lua)
	os.remove(Ini)

	-- The shipped ini, converted by tools/ini2lua.py (qemu/make-sd.sh puts
	-- it next to an empty ini), gives the same settings as the ini itself
	local function dump(t)
		local keys, out = {}, {}
		for k in pairs(t) do keys[#keys + 1] = k end
		table.sort(keys)
		for _, k in ipairs(keys) do
			local v = t[k]
			if type(v) == "table" then v = table.concat(v, ".") end
			out[#out + 1] = k .. "=" .. tostring(v)
		end
		return table.concat(out, "\n")
	end
	local from_ini = dump(config.load("SD:/minidexed.ini"))
	local from_lua = dump(config.load("SD:/test/ini2lua/minidexed.ini"))
	check("ini2lua: no warnings", table.concat(config.lua_warnings or {}, "; "), "")
	check("ini2lua: same settings", from_lua == from_ini, true)
	if from_lua ~= from_ini then log("ini: " .. from_ini) log("lua: " .. from_lua) end

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
