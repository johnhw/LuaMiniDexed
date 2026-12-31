-- Test of the settings file, minidexed.lua (lua/config.lua). Run with the
-- console command "test configlua".
--
-- Writes settings files into SD:/test/configlua/ and checks the resolved
-- settings, the warnings and the errors. Each check logs a line only if it
-- fails; the hash covers every check's name and result.

local config = require "config"
local lfs = require "lfs"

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

-- A value as text: a list {a,b,...}, a table {k=v,...} by key
local function text(v)
  if type(v) ~= "table" then return tostring(v) end
  if type(v[1]) == "number" then return "{" .. table.concat(v, ",") .. "}" end
  local keys, out = {}, {}
  for k in pairs(v) do keys[#keys + 1] = k end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, k in ipairs(keys) do out[#out + 1] = tostring(k) .. "=" .. text(v[k]) end
  return "{" .. table.concat(out, ",") .. "}"
end

local function dump(t)
  local keys, out = {}, {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v = t[k]
    v = text(v)
    out[#out + 1] = k .. "=" .. tostring(v)
  end
  return table.concat(out, "\n")
end

function M.run(log)
  local check = require("tests.check").new(log)

  if not lfs.attributes(Dir) then lfs.mkdir(Dir) end
  local pf = config.platform

  -- No file: the defaults (those src/config/minidexed.lua shows)
  local c, w, e = load(nil)
  check("none: sound", c.sound.device, "pwm")
  check("none: display", c.display.type .. " " .. c.display.columns .. "x" .. c.display.rows, "none 16x2")
  check("none: pin", c.hd44780.pin_enable, 17)
  check("none: back", c.controls.encoders[1].long_press, "back")
  check("none: spi", c.spi.bus, nil)
  check("none: no reset button", c.reset_button.pin, nil)
  check("none: channels", c.performance.select_channel .. " " .. c.controls.midi_channel, "off omni")
  check("none: tgs", c.engine.tone_generators, math.min (config.model_defaults(pf).tone_generators, pf.AllToneGenerators))
  check("none: no warnings", w, "")
  check("none: no error", e, nil)
  check("none: as resolve({})", dump(c), dump((config.resolve({}))))

  -- One setting, then a whole section: the rest keep their defaults
  c, w, e = load([[ sound.device = "i2s" ]])
  check("one: sound", c.sound.device, "i2s")
  check("one: rate", c.sound.sample_rate, 48000)
  check("one: display", c.display.type, "none")
  c, w, e = load([[ sound = { device = "hdmi" } ]])
  check("section: sound", c.sound.device, "hdmi")
  check("section: rate", c.sound.sample_rate, 48000)
  check("section: chunk for hdmi", c.sound.chunk_size, 2304)
  c, w, e = load([[ return { sound = { device = "i2s", sample_rate = 44100 } } ]])
  check("return: sound", c.sound.device, "i2s")
  check("return: rate", c.sound.sample_rate, 44100)
  check("return: no warnings", w, "")

  -- Every kind of value
  c, w, e = load([[
		display.type = "SSD1306"
		ssd1306.height = 64
		hd44780.i2c_address = 0x27
		lua.scripts = false
		usb.gadget = true
		network.dhcp = false
		network.ip_address = "192.168.1.20"
		network.default_gateway = { 192, 168, 1, 1 }
		engine.type = "MKI"
		midi.thru = { { from = "umidi1", to = "ttyS1" }, { from = "ukbd1", to = "umidi2" } }
		midi.cc = { [16] = "tg1.volume", [17] = "tg2.pan", [74] = "cutoff", [20] = { click = "mute", long_press = "panic" } }
		performance.select_channel = 3
		controls.midi_channel = "off"
		record.target = "usb:"
		reset_button.pin = 26
		st7789.rotation = 90
		controls.encoders = { { clock = 5, data = 6, turn = "volume", resolution = "half" } }
		controls.buttons = { { pin = 7, click = "mute", hold = "reset", hold_time = 5000 } }
		engine.tone_generators = platform.AllToneGenerators
		network.hostname = "md-" .. string.lower("X")
		local function helper() return 1 end
		twice = helper		-- a function: ignored
	]])
  check("kinds: no error", e, nil)
  check("kinds: no warnings", w, "")
  check("choice", c.display.type, "ssd1306")
  check("display size", c.display.columns .. "x" .. c.display.rows, "20x4")
  check("hex number", c.hd44780.i2c_address, 39)
  check("bool", c.lua.scripts, false)
  check("bool true", c.usb.gadget, true)
  check("ip string", table.concat(c.network.ip_address, "."), "192.168.1.20")
  check("ip table", table.concat(c.network.default_gateway, "."), "192.168.1.1")
  check("ip unset", c.network.dns_server, nil)
  check("choice, any case", c.engine.type, "mki")
  check("choice with capitals, any case", c.record.target, "USB:")
  check("thru in", c.midi.thru[1].from, "umidi1")
  check("thru out", c.midi.thru[1].to, "ttyS1")
  check("thru 2", c.midi.thru[2].from .. ">" .. c.midi.thru[2].to, "ukbd1>umidi2")
  check("cc map", text(c.midi.cc), "{16=tg1.volume,17=tg2.pan,20={click=mute,long_press=panic},74=cutoff}")
  check("channel", c.performance.select_channel, 3)
  check("channel off", c.controls.midi_channel, "off")
  check("pin", c.reset_button.pin, 26)
  check("numeric choice", c.st7789.rotation, 90)
  check("encoder", c.controls.encoders[1].resolution, "half")
  check("button", c.controls.buttons[1].hold_time, 5000)
  check("list default", #c.controls.encoders, 1)
  check("platform", c.engine.tone_generators, pf.AllToneGenerators)
  check("string lib", c.network.hostname, "md-x")

  -- TGs on a Pi 4 (1 to 64): the default polyphony is 32 up to 48 TGs,
  -- then 1536 / TGs
  local pi4 = { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true }
  local function tgs(n, notes, platform)
    local r, warn = config.resolve({ engine = { tone_generators = n, polyphony = notes } }, platform or pi4)
    return ("%s %s %s"):format(r.engine.tone_generators, r.engine.polyphony, table.concat(warn, "; "))
  end
  check("pi4: default", tgs(nil), "32 32 ")
  check("pi4: 16", tgs(16), "16 32 ")
  check("pi4: 17", tgs(17), "17 32 ")
  check("pi4: 32", tgs(32), "32 32 ")
  check("pi4: 32 of 24", tgs(32, 24), "32 24 ")
  check("pi4: 40", tgs(40), "40 32 ")
  check("pi4: 48", tgs(48), "48 32 ")
  check("pi4: 49", tgs(49), "49 31 ")
  check("pi4: 56", tgs(56), "56 27 ")
  check("pi4: 64", tgs(64), "64 24 ")
  check("pi4: 64 of 20", tgs(64, 20), "64 20 ")
  check("pi4: 65", tgs(65), "64 24 engine.tone_generators: 65 is not 1 to 64: 64")   -- (kept to the range: DOC-D7)
  check("pi4: 1", tgs(1), "1 32 ")
  check("pi4: 2 of 64", tgs(2, 64), "2 64 ")
  check("pi4: 65 notes", tgs(2, 65), "2 64 engine.polyphony: 65 is more than 64: 64")
  check("pi4: 0 notes", tgs(2, 0), "2 32 ")              -- (0: the default, DOC-D7)
  -- a Pi 3: the same range, its own defaults; a later Pi: as the newest
  local pi3 = { Model = 3, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true }
  check("pi3: default", tgs(nil, nil, pi3), "8 16 ")
  check("pi3: 16 of 8", tgs(16, 8, pi3), "16 8 ")
  check("pi3: 16", tgs(16, nil, pi3), "16 8 ")
  check("pi3: 64", tgs(64, nil, pi3), "64 2 ")
  check("pi9: default", tgs(nil, nil, { Model = 9, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true }), "32 32 ")
  -- a platform with fewer TGs than the model's default: as many as it has
  check("pi4 of 16: default", tgs(nil, nil, { Model = 4, AllToneGenerators = 16, MaxNotes = 64, MultiCore = true }), "16 32 ")

  -- HDMI's sound on a Pi 5: silence, and said (it was a line of the log alone)
  local hdmi = { sound = { device = "hdmi" } }
  check("pi5: hdmi", table.concat(select(2, config.resolve(hdmi, { Model = 5 })), "; "), "sound.device: a Pi 5 has no HDMI sound: silent")
  check("pi4: hdmi", #select(2, config.resolve(hdmi, pi4)), 0)

  -- A value of the wrong kind: its default, and a warning; a number out
  -- of range: kept to the range, and a warning
  c, w, e = load([[
		midi.baud_rate = -5
		sound.sample_rate = 44100.5
		display.type = true
		network.ip_address = "300.1.1.1"
		network.subnet_mask = { 255, 255, 0 }
		engine.type = "dx7"
		controls.encoders = { { clock = 5, data = 6, turn = "volume", resolution = "fine" } }
		midi.thru = { from = "umidi1", to = "ttyS1" }
		engine.tone_generators = 99
		engine.polyphony = 1000
		sound.chunk_size = 0
		sound.device = 3
		display.columns = 99
		reset_button.pin = 0
		performance.select_channel = 17
		midi.cc = { [7] = "volume", [120] = "pan" }
	]])
  check("bad: no error", e, nil)
  check("low number", c.midi.baud_rate, 300)
  check("bad fraction", c.sound.sample_rate, 48000)
  check("bad choice: display", c.display.type, "none")
  check("bad ip", c.network.ip_address, nil)
  check("bad ip table", c.network.subnet_mask, nil)
  check("bad engine", c.engine.type, "msfa")
  check("bad encoder", c.controls.encoders[1].turn, "menu")
  check("bad thru", #c.midi.thru, 0)
  check("bad tgs", c.engine.tone_generators, pf.AllToneGenerators)
  check("bad polyphony", c.engine.polyphony, pf.MaxNotes)
  check("low chunk", c.sound.chunk_size, pf.MultiCore and 128 or 64)    -- (whole blocks a channel)
  check("bad choice", c.sound.device, "pwm")
  check("high number", c.display.columns, 40)
  check("pin 0", c.reset_button.pin, nil)
  check("channel 17", c.performance.select_channel, "off")
  check("bad: warnings", w, table.concat({
    "sound.device: 3 is not one of pwm, i2s, hdmi, null",
    "sound.sample_rate: 44100.5 is not a whole number from 22050 to 192000",
    "sound.chunk_size: 0 is not a whole number from 64 to 4096: 64",
    'engine.type: "dx7" is not one of msfa, mki, opl',
    "midi.baud_rate: -5 is not a whole number from 300 to 3000000: 300",
    "midi.thru: a table is not a list (32 at most) of { from = , to = }",
    'midi.cc: [120] left out, not valid (the rest is used); the form: { [CC] = "setting", "tgN.setting", "action:NAME" or { click = "action", ... }, ... } (CC 0-119)',
    'performance.select_channel: 17 is not 1-16, "omni" or "off"',
    "display.type: true is not one of none, hd44780, ssd1306, st7789",
    "display.columns: 99 is not a whole number from 1 to 40: 40",
    'controls.encoders: a table is not a list (16 at most) of { clock, data = pin, turn = "action" or { "action", ... }, [switch = pin], [resolution = resolution], [press_turn, click, double_click, long_press, hold, press, release = "action" or { "action", ... } (with a switch)], [hold_time = ms (with a switch)] }',
    'network.ip_address: "300.1.1.1" is not an IP address ("a.b.c.d")',
    'network.subnet_mask: a table is not an IP address ("a.b.c.d")',
    "reset_button.pin: 0 is not a GPIO pin of the header, 1-27",
    (pf.AllToneGenerators == 1 and "engine.tone_generators: 99 is not 1"
     or ("engine.tone_generators: 99 is not 1 to %d: %d"):format(pf.AllToneGenerators, pf.AllToneGenerators)),
    ("engine.polyphony: 1000 is more than %d: %d"):format(pf.MaxNotes, pf.MaxNotes),
    pf.MultiCore and "sound.chunk_size: 64 is not a multiple of 128: 128 is used" or nil,
  }, "; "))

  -- Names that are not settings
  c, w, e = load([[
		sound.devise = "i2s"
		coords = { 1, 2 }
		controls.buttonz = 3
		display = 4
		sound.master_volume = 80
	]])
  check("unknown: warnings", w, "controls.buttonz: not a setting; coords: not a setting; display: not a setting; sound.devise: not a setting")
  check("unknown: known still set", c.sound.master_volume, 80)
  check("unknown: section replaced", c.display.columns, 16)

  -- Errors: the file is not used (no last good copy here: the defaults)
  c, w, e = load([[ sound.device = = "i2s" ]])
  check("syntax error", e and e:match("unexpected symbol") ~= nil, true)
  check("syntax error: defaults", c.sound.device, "pwm")
  c, w, e = load([[ sound.device = "i2s"; error("oops") ]])
  check("runtime error", e and e:match("oops") ~= nil, true)
  check("runtime error: defaults", c.sound.device, "pwm")
  c, w, e = load([[ sound.device = "i2s"; while true do end ]])
  check("endless loop stopped", e and e:match("runs too long") ~= nil, true)
  c, w, e = load([[ sound.device = "i2s"; require("native") ]])
  check("sandbox: no require", e ~= nil, true)
  c, w, e = load([[ network.hostname = io and "io" or os and "os" or "none" ]])
  check("sandbox: no io, os", c.network.hostname, "none")

  -- A table setting starts as its default: one entry changes
  c, w, e = load([[
		midi.cc[21] = "resonance"
		midi.cc[46] = nil
		table.insert(controls.encoders, { clock = 5, data = 6, turn = "volume" })
	]])
  check("table: changed", tostring(c.midi.cc[21]) .. " " .. tostring(c.midi.cc[46]), "resonance nil")
  check("table: kept", c.midi.cc[74], "cutoff")
  check("table: added", #c.controls.encoders, 2)

  -- A board preset: its settings, each replaced by the file's, the default too
  local board_dir = config.BoardDir
  config.BoardDir = Dir
  write(Dir .. "/testboard.lua", [[
		sound.device = "i2s"
		display = { type = "ssd1306" }
		ssd1306.rotate = true
		ssd1306.height = 32
		ssd1306.width = 132
		controls.buttons = { { pin = 5, click = "back" } }
		nonsense = 1
	]])
  c, w, e = load([[
		board = "testboard"
		ssd1306 = { rotate = false, height = 64 }
		controls.encoders = {}
	]])
  check("board: its value", c.sound.device .. " " .. c.display.type, "i2s ssd1306")
  check("board: replaced", c.ssd1306.height, 64)
  check("board: a default the file gives", tostring(c.ssd1306.rotate) .. " " .. c.ssd1306.width, "false 132")
  check("board: list", #c.controls.buttons .. " " .. #c.controls.encoders, "1 0")
  check("board: warnings", w, "SD:/test/configlua/testboard.lua: nonsense: not a setting")
  c, w, e = load([[
		board = "testboard"
		display.type = "none"
		sound.device = "usb"
		controls.buttons = {}
	]])
  check("board: a default, and a value that cannot be", c.sound.device .. " " .. c.display.type .. " " .. #c.controls.buttons, "i2s none 0")
  write(Dir .. "/testboard.lua", 'midi_led.pin = 24 hd44780.i2c_address = 0x27 engine.preset = "TG16 48kHz"')
  c, w, e = load([[ board = "testboard" midi_led.pin = nil ]])
  check("board: nil is not given", c.midi_led.pin .. " " .. c.hd44780.i2c_address .. " " .. c.engine.preset, "24 39 TG16 48kHz")
  c, w, e = load([[ board = "testboard" midi_led.pin = false hd44780.i2c_address = false engine.preset = false ]])
  check("board: false is none", tostring(c.midi_led.pin) .. " " .. tostring(c.hd44780.i2c_address) .. " " .. tostring(c.engine.preset) .. w, "nil nil nil")
  c, w, e = load([[ board = "missing" ]])
  check("board: missing", w, "board: SD:/test/configlua/missing.lua is not there")
  c, w, e = load([[ board = "../testboard" ]])
  check("board: bad name", w, 'board: "../testboard" is not a board\'s name')
  local last = config.LastGoodBoard
  config.LastGoodBoard = Dir .. "/board.last-good.lua"
  local sys = { config.File, config.LastGood, config.current, config.loaded }
  config.File, config.LastGood = Dir .. "/system.lua", Dir .. "/system.last-good.lua"
  load([[ board = "testboard" ]], config.File)
  config.keep()
  require "tests.written"()
  os.remove(Dir .. "/testboard.lua")
  c, w, e = load([[ board = "testboard" ]])
  check("board: gone, as it was last", c.midi_led.pin .. " " .. w, "24 board: SD:/test/configlua/testboard.lua is not there: as it was last (board.last-good.lua)")
  c, w, e = load([[ board = "missing" ]])
  check("board: another's is not used", w, "board: SD:/test/configlua/missing.lua is not there")
  os.remove(config.File) os.remove(config.LastGood) os.remove(config.LastGoodBoard)
  config.File, config.LastGood, config.current, config.loaded = unpack(sys)
  config.LastGoodBoard = last
  config.BoardDir = board_dir

  -- The system's file: a copy is kept of the last one that ran, and used
  -- when the file does not
  local file, last_good, current, loaded = config.File, config.LastGood, config.current, config.loaded
  config.File, config.LastGood = Dir .. "/system.lua", Dir .. "/system.last-good.lua"
  os.remove(config.LastGood)
  c, w, e = load([[ sound.device = "i2s" ]], config.File)
  config.keep()         -- (at once once the boot is over; the boot's after it)
  require "tests.written"()
  local f = io.open(config.LastGood, "rb")
  check("system: kept", f ~= nil, true)
  if f then f:close() end
  check("system: current", config.current == c, true)
  c, w, e = load([[ sound.device = = "hdmi" ]], config.File)
  check("system: error", e ~= nil, true)
  check("system: last good used", c.sound.device, "i2s")
  c, w, e = load(nil, config.File)
  check("system: missing, last good", c.sound.device, "i2s")
  os.remove(config.File)
  os.remove(config.LastGood)
  config.File, config.LastGood, config.current, config.loaded = file, last_good, current, loaded

  os.remove(File)

  -- modules' constants (main.set_constants): one taken out goes back
  local main, fault = require "main", require "fault"
  main.set_constants(nil)
  local times, slow = fault.SlowTimes, fault.SlowMs
  main.set_constants({ fault = { SlowTimes = 7, SlowMs = 150 } })
  main.set_constants({ fault = { SlowTimes = 8 } })
  check("modules: set again", fault.SlowTimes, 8)
  check("modules: one taken out", fault.SlowMs, slow)
  main.set_constants(nil)
  check("modules: none, as shipped", fault.SlowTimes, times)
  main.set_constants(config.current.modules)

  return check.done()
end

return M
