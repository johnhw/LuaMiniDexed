-- Test of the settings file, minidexed.lua (lua/config.lua). Run with the
-- console command "test configlua".
--
-- Writes settings files into SD:/test/configlua/ and checks the resolved
-- settings, the warnings and the errors. Each check logs a line only if it
-- fails; the hash covers every check's name and result.

local config = require "config"
local lfs = require "lfs"
local hash = require "tests.hash"

local M = {}

local Dir = "SD:/test/configlua"
local File = Dir .. "/minidexed.lua"

local function write(path, text)
	local f = assert(io.open(path, "wb"))
	f:write(text)
	f:close()
end

-- Loads this text (nil: no file); returns the settings, warnings, error
local function load(text, path)
	path = path or File
	os.remove(path)
	if text then write(path, text) end
	local c, err = config.load(path)
	return c, table.concat(config.warnings or {}, "; "), err
end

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
	local pf = config.platform

	-- No file: the defaults (those src/config/minidexed.lua shows)
	local c, w, e = load(nil)
	check("none: sound", c.SoundDevice, "pwm")
	check("none: lcd", c.LCDEnabled, true)
	check("none: pin", c.LCDPinEnable, 17)
	check("none: back", c.ButtonActionBack, "longpress")
	check("none: spi", c.SPIBus, 255)
	check("none: tgs", c.ToneGenerators, pf.DefToneGenerators)
	check("none: no warnings", w, "")
	check("none: no error", e, nil)
	check("none: as resolve({})", dump(c), dump((config.resolve({}))))

	-- One setting, then a whole section: the rest keep their defaults
	c, w, e = load([[ sound.device = "i2s" ]])
	check("one: sound", c.SoundDevice, "i2s")
	check("one: rate", c.SampleRate, 48000)
	check("one: lcd", c.LCDEnabled, true)
	c, w, e = load([[ sound = { device = "hdmi" } ]])
	check("section: sound", c.SoundDevice, "hdmi")
	check("section: rate", c.SampleRate, 48000)
	check("section: chunk for hdmi", c.ChunkSize, 2304)
	c, w, e = load([[ return { sound = { device = "i2s", sample_rate = 44100 } } ]])
	check("return: sound", c.SoundDevice, "i2s")
	check("return: rate", c.SampleRate, 44100)
	check("return: no warnings", w, "")

	-- Every kind of value
	c, w, e = load([[
		hd44780.enabled = false
		hd44780.i2c_address = 0x27
		encoder.enabled = 0
		usb.gadget = 1
		network.ip_address = "192.168.1.20"
		network.default_gateway = { 192, 168, 1, 1 }
		engine.type = "mki"
		midi.thru = { from = "umidi1", to = "ttyS1" }
		midi.thru2 = "ukbd1,umidi2"
		encoder.resolution = "half"
		buttons.prev = { pin = 5, action = "click" }
		buttons.next.pin = 6
		engine.tone_generators = platform.AllToneGenerators
		network.hostname = "md-" .. string.lower("X")
		local function helper() return 1 end
		twice = helper		-- a function: ignored
	]])
	check("kinds: no error", e, nil)
	check("kinds: no warnings", w, "")
	check("bool false", c.LCDEnabled, false)
	check("hex number", c.LCDI2CAddress, 39)
	check("bool from 0", c.EncoderEnabled, false)
	check("bool from 1", c.USBGadget, true)
	check("gadget mode", c.USBGadgetMode, true)
	check("ip string", table.concat(c.NetworkIPAddress, "."), "192.168.1.20")
	check("ip table", table.concat(c.NetworkDefaultGateway, "."), "192.168.1.1")
	check("ip unset", c.NetworkDNSServer, nil)
	check("engine", c.EngineType, 1)
	check("thru in", c.MIDIThruIn, "umidi1")
	check("thru out", c.MIDIThruOut, "ttyS1")
	check("thru2 in", c.MIDIThru2In, "ukbd1")
	check("thru2 out", c.MIDIThru2Out, "umidi2")
	check("detents", c.EncoderDetents, 2)
	check("group", c.ButtonPinPrev, 5)
	check("group action", c.ButtonActionPrev, "click")
	check("group field", c.ButtonPinNext, 6)
	check("group default", c.ButtonActionNext, "")
	check("platform", c.ToneGenerators, pf.AllToneGenerators)
	check("string lib", c.NetworkHostname, "md-x")

	-- A value of the wrong kind: its default, and a warning
	c, w, e = load([[
		midi.baud_rate = -5
		sound.sample_rate = 44100.5
		hd44780.enabled = "yes"
		network.ip_address = "300.1.1.1"
		network.subnet_mask = { 255, 255, 0 }
		engine.type = "dx7"
		encoder.resolution = "fine"
		midi.thru = "umidi1"
		engine.tone_generators = 7
		engine.polyphony = 1000
		sound.chunk_size = 0
		sound.device = 3
	]])
	check("bad: no error", e, nil)
	check("bad number", c.MIDIBaudRate, 31250)
	check("bad fraction", c.SampleRate, 48000)
	check("bad bool", c.LCDEnabled, true)
	check("bad ip", c.NetworkIPAddress, nil)
	check("bad ip table", c.NetworkSubnetMask, nil)
	check("bad engine", c.EngineType, 0)
	check("bad resolution", c.EncoderDetents, 4)
	check("bad thru", c.MIDIThruIn, "")
	check("bad tgs", c.ToneGenerators, pf.DefToneGenerators)
	check("bad polyphony", c.Polyphony, pf.DefaultNotes)
	check("bad chunk", c.ChunkSize ~= 0, true)
	check("bad string", c.SoundDevice, "pwm")
	check("bad: warnings", w, table.concat({
		"sound.device: 3 is not a string",
		"sound.sample_rate: 44100.5 is not a whole number from 0",
		"sound.chunk_size: 0 is not a whole number above 0",
		'engine.type: "dx7" is not msfa, mki or opl',
		"midi.baud_rate: -5 is not a whole number from 0",
		'midi.thru: "umidi1" is not { from = ..., to = ... }',
		'hd44780.enabled: "yes" is not true or false',
		'encoder.resolution: "fine" is not full, half or quarter',
		'network.ip_address: "300.1.1.1" is not an IP address ("a.b.c.d")',
		'network.subnet_mask: a table is not an IP address ("a.b.c.d")',
		("engine.tone_generators: 7 is not %d or %d"):format(pf.MinToneGenerators, pf.AllToneGenerators),
		("engine.polyphony: 1000 is more than %d"):format(pf.MaxNotes),
	}, "; "))

	-- Names that are not settings
	c, w, e = load([[
		sound.devise = "i2s"
		coords = { 1, 2 }
		buttons.prev.pinn = 3
		display = 4
		sound.master_volume = 80
	]])
	check("unknown: warnings", w, "buttons.prev.pinn: not a setting; coords: not a setting; display: not a setting; sound.devise: not a setting")
	check("unknown: known still set", c.MasterVolume, 80)
	check("unknown: section replaced", c.LCDColumns, 16)

	-- Errors: the file is not used (no last good copy here: the defaults)
	c, w, e = load([[ sound.device = = "i2s" ]])
	check("syntax error", e and e:match("unexpected symbol") ~= nil, true)
	check("syntax error: defaults", c.SoundDevice, "pwm")
	c, w, e = load([[ sound.device = "i2s"; error("oops") ]])
	check("runtime error", e and e:match("oops") ~= nil, true)
	check("runtime error: defaults", c.SoundDevice, "pwm")
	c, w, e = load([[ sound.device = "i2s"; while true do end ]])
	check("endless loop stopped", e and e:match("runs too long") ~= nil, true)
	c, w, e = load([[ sound.device = "i2s"; require("native") ]])
	check("sandbox: no require", e ~= nil, true)
	c, w, e = load([[ sound.device = io and "io" or os and "os" or "none" ]])
	check("sandbox: no io, os", c.SoundDevice, "none")

	-- The system's file: a copy is kept of the last one that ran, and used
	-- when the file does not
	local file, last_good, current = config.File, config.LastGood, config.current
	config.File, config.LastGood = Dir .. "/system.lua", Dir .. "/system.last-good.lua"
	os.remove(config.LastGood)
	c, w, e = load([[ sound.device = "i2s" ]], config.File)
	local f = io.open(config.LastGood, "rb")
	check("system: kept", f ~= nil, true)
	if f then f:close() end
	check("system: current", config.current == c, true)
	c, w, e = load([[ sound.device = = "hdmi" ]], config.File)
	check("system: error", e ~= nil, true)
	check("system: last good used", c.SoundDevice, "i2s")
	c, w, e = load(nil, config.File)
	check("system: missing, last good", c.SoundDevice, "i2s")
	os.remove(config.File)
	os.remove(config.LastGood)
	config.File, config.LastGood, config.current = file, last_good, current

	os.remove(File)

	log(("%d checks, %d failed"):format(count, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
