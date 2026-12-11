-- config.lua
--
-- MiniDexed's settings: SD:/minidexed.lua.
--
-- The settings file is Lua (datafile.lua), in sections:
--
--   sound = { device = "i2s", sample_rate = 48000 }
--   hd44780.enabled = false
--   network.ip_address = "192.168.1.20"       -- or { 192, 168, 1, 20 }
--   if platform.MultiCore then engine.tone_generators = 16 end
--
-- Every section exists before the file runs, so "section.name = value"
-- works as well as a whole table. A setting left out has its default (the
-- schema below; src/config/minidexed.lua shows them all). The file sees platform
-- (below) and the math, string and table libraries, and is stopped if it
-- runs too long.
--
-- config.load(path, platform) runs the file and returns a table with one
-- resolved value for every setting, under the names C++ and the modules
-- use (SoundDevice, LCDEnabled, ...): values checked, defaults filled in
-- and derived values (EngineType, EncoderDetents, MIDI thru ports, ...)
-- worked out. A value of the wrong kind is logged and its default used.
--
-- If the file cannot be run (a syntax error, say), the last one that could
-- is used (M.LastGood, kept by config.load), so a typo does not cost the
-- sound device or the display. Without either, every setting has its
-- default.
--
-- platform holds build constants from C++ (CConfig):
--   MinToneGenerators, AllToneGenerators, DefToneGenerators,
--   MaxNotes, DefaultNotes, MultiCore (boolean)
--
-- To add a setting, add a line to M.schema (and a field to CONFIG_FIELDS in
-- config.h if C++ reads it), then run tools/ini2lua.py --defaults to remake
-- src/config/minidexed.lua. tools/ini2lua.py also converts the minidexed.ini of
-- older versions.

local datafile = require "datafile"

local M = {}

M.File = "SD:/minidexed.lua"
M.LastGood = "SD:/minidexed.last-good.lua"
M.current = nil			-- set when M.File is loaded

-- The sections, in the order of src/config/minidexed.lua: { name, comment }
M.sections = {
	{ "sound", "Sound output" },
	{ "engine", "Synthesizer" },
	{ "midi", "MIDI" },
	{ "performance", "Performances" },
	{ "display", "Display size (characters)" },
	{ "hd44780", "HD44780 character LCD" },
	{ "ssd1306", "SSD1306 OLED" },
	{ "spi", "SPI bus (for the ST7789)" },
	{ "st7789", "ST7789 colour display" },
	{ "buttons", "GPIO buttons: GPIO pin (0: none) and action (click, doubleclick, longpress)" },
	{ "midi_buttons", "MIDI buttons: a CC (or note) number per button, 0: none" },
	{ "encoder", "KY-040 rotary encoder" },
	{ "controls", "Controls: buttons and rotary encoders that run actions (lua/actions.lua: mute, volume_up, tune_down:5, ...)" },
	{ "network", "Network" },
	{ "usb", "USB" },
	{ "lua", "Lua scripts and the watchdog" },
	{ "reset_button", "Reset button: held, it resets the system in safe mode" },
	{ "midi_led", "MIDI LED: flashes when a MIDI message comes in (not clock or active sensing)" },
	{ "fault_led", "Fault LED: lit a while after a Lua error, blinking in safe mode, lit while Lua is stopped" },
	{ "tuning", "Microtuning (lua/tuning.lua): a Scala scale and keyboard mapping, every TG" },
	{ "debug", "Debugging" },
}

-- The settings: { path, name, kind, default, comment }
--   path:  where it is in the file (section.name, or section.group.name)
--   name:  its name in the resolved table (and in the minidexed.ini of
--          older versions)
--   kind:  "number" (whole, 0 to 4294967295), "cents" (-2400..2400, not
--          only whole), "buttons", "encoders" (lists, see button
--          and encoder below), "bool",
--          "string", "ip" (a
--          string "a.b.c.d" or { a, b, c, d }; unset by default), or one
--          resolved below: "engine", "thru", "resolution", "tgs",
--          "polyphony", "chunk"
--   default: nil for the kinds whose default depends on the platform
local SPI_NONE = 255

M.schema = {
	{ "sound.device",			"SoundDevice",		"string", "pwm",	"pwm (headphone jack), i2s (DAC), hdmi or null" },
	{ "sound.sample_rate",			"SampleRate",		"number", 48000 },
	{ "sound.chunk_size",			"ChunkSize",		"chunk",  nil,		"samples per audio buffer; default: 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1" },
	{ "sound.dac_i2c_address",		"DACI2CAddress",	"number", 0,		"0: find it" },
	{ "sound.channels_swapped",		"ChannelsSwapped",	"bool",   false },
	{ "sound.quad_dac_8chan",		"QuadDAC8Chan",		"bool",   false,	"eight channels, one per TG" },
	{ "sound.master_volume",		"MasterVolume",		"number", 64,		"0-127" },

	{ "engine.type",			"EngineType",		"engine", "msfa",	"msfa (modern), mki (Mark I) or opl" },
	{ "engine.tone_generators",		"ToneGenerators",	"tgs",    nil,		"8, or 16 on a Pi 4 or 5; default: the most the Pi can play" },
	{ "engine.polyphony",			"Polyphony",		"polyphony", nil,	"notes per TG; default: the most the Pi can play" },

	{ "midi.baud_rate",			"MIDIBaudRate",		"number", 31250 },
	{ "midi.thru",				"MIDIThru",		"thru",   nil,		"e.g. { from = \"umidi1\", to = \"ttyS1\" }" },
	{ "midi.thru2",				"MIDIThru2",		"thru",   nil,		"a second thru route" },
	{ "midi.thru_ignore_clock",		"MIDIThruIgnoreClock",	"bool",   false },
	{ "midi.thru_ignore_active_sensing",	"MIDIThruIgnoreActiveSensing", "bool", false },
	{ "midi.program_change",		"MIDIRXProgramChange",	"bool",   true,		"false: ignore program changes" },
	{ "midi.expand_pc_across_banks",	"ExpandPCAcrossBanks",	"bool",   true,		"program changes 0-127 select from four banks (else 0-31 only)" },
	{ "midi.ignore_all_notes_off",		"IgnoreAllNotesOff",	"bool",   false },
	{ "midi.auto_voice_dump_on_pc",		"MIDIAutoVoiceDumpOnPC", "bool",  false },
	{ "midi.headerless_sysex_voices",	"HeaderlessSysExVoices", "bool",  false },
	{ "midi.system_cc_volume",		"MIDISystemCCVol",	"number", 0 },
	{ "midi.system_cc_pan",			"MIDISystemCCPan",	"number", 0 },
	{ "midi.system_cc_detune",		"MIDISystemCCDetune",	"number", 0 },
	{ "midi.global_expression",		"MIDIGlobalExpression",	"number", 0 },

	{ "performance.select_channel",		"PerformanceSelectChannel", "number", 0, "program changes on this channel (1-16, 17: any) select performances; 0: they select voices" },
	{ "performance.select_to_load",		"PerformanceSelectToLoad", "bool", false, "the menu loads a performance only when it is selected" },

	{ "display.columns",			"LCDColumns",		"number", 16,		"20 for a 128-pixel SSD1306, 15 for a 240-pixel ST7789" },
	{ "display.rows",			"LCDRows",		"number", 2,		"4 for a 128x64 SSD1306" },

	{ "hd44780.enabled",			"LCDEnabled",		"bool",   true },
	{ "hd44780.i2c_address",		"LCDI2CAddress",	"number", 0,		"0: on GPIO pins; an I2C backpack is often 0x27" },
	{ "hd44780.pin_enable",			"LCDPinEnable",		"number", 17 },
	{ "hd44780.pin_register_select",	"LCDPinRegisterSelect",	"number", 4 },
	{ "hd44780.pin_read_write",		"LCDPinReadWrite",	"number", 0,		"0: not connected" },
	{ "hd44780.pin_data4",			"LCDPinData4",		"number", 22 },
	{ "hd44780.pin_data5",			"LCDPinData5",		"number", 23 },
	{ "hd44780.pin_data6",			"LCDPinData6",		"number", 24 },
	{ "hd44780.pin_data7",			"LCDPinData7",		"number", 25 },

	{ "ssd1306.i2c_address",		"SSD1306LCDI2CAddress",	"number", 0,		"0: none; often 0x3C" },
	{ "ssd1306.width",			"SSD1306LCDWidth",	"number", 128 },
	{ "ssd1306.height",			"SSD1306LCDHeight",	"number", 32 },
	{ "ssd1306.rotate",			"SSD1306LCDRotate",	"bool",   false },
	{ "ssd1306.mirror",			"SSD1306LCDMirror",	"bool",   false },

	{ "spi.bus",				"SPIBus",		"number", SPI_NONE,	"0 for any Pi (GPIO 10, 11, 8, 7); 255: none" },
	{ "spi.mode",				"SPIMode",		"number", 0 },
	{ "spi.clock_khz",			"SPIClockKHz",		"number", 15000 },

	{ "st7789.enabled",			"ST7789Enabled",	"bool",   false },
	{ "st7789.data",			"ST7789Data",		"number", 0,		"GPIO pin" },
	{ "st7789.select",			"ST7789Select",		"number", 0,		"0 or 1: CE0 or CE1" },
	{ "st7789.reset",			"ST7789Reset",		"number", 0,		"GPIO pin, 0: none" },
	{ "st7789.backlight",			"ST7789Backlight",	"number", 0,		"GPIO pin, 0: none" },
	{ "st7789.width",			"ST7789Width",		"number", 240 },
	{ "st7789.height",			"ST7789Height",		"number", 240 },
	{ "st7789.rotation",			"ST7789Rotation",	"number", 0,		"0, 90, 180 or 270" },
	{ "st7789.small_font",			"ST7789SmallFont",	"bool",   false },

	{ "buttons.prev.pin",			"ButtonPinPrev",	"number", 0 },
	{ "buttons.prev.action",		"ButtonActionPrev",	"string", "" },
	{ "buttons.next.pin",			"ButtonPinNext",	"number", 0 },
	{ "buttons.next.action",		"ButtonActionNext",	"string", "" },
	{ "buttons.back.pin",			"ButtonPinBack",	"number", 11 },
	{ "buttons.back.action",		"ButtonActionBack",	"string", "longpress" },
	{ "buttons.select.pin",			"ButtonPinSelect",	"number", 11 },
	{ "buttons.select.action",		"ButtonActionSelect",	"string", "click" },
	{ "buttons.home.pin",			"ButtonPinHome",	"number", 11 },
	{ "buttons.home.action",		"ButtonActionHome",	"string", "doubleclick" },
	{ "buttons.shortcut.pin",		"ButtonPinShortcut",	"number", 11,		"held with the encoder: shortcuts" },
	{ "buttons.pgm_up.pin",			"ButtonPinPgmUp",	"number", 0 },
	{ "buttons.pgm_up.action",		"ButtonActionPgmUp",	"string", "" },
	{ "buttons.pgm_down.pin",		"ButtonPinPgmDown",	"number", 0 },
	{ "buttons.pgm_down.action",		"ButtonActionPgmDown",	"string", "" },
	{ "buttons.bank_up.pin",		"ButtonPinBankUp",	"number", 0 },
	{ "buttons.bank_up.action",		"ButtonActionBankUp",	"string", "" },
	{ "buttons.bank_down.pin",		"ButtonPinBankDown",	"number", 0 },
	{ "buttons.bank_down.action",		"ButtonActionBankDown",	"string", "" },
	{ "buttons.tg_up.pin",			"ButtonPinTGUp",	"number", 0 },
	{ "buttons.tg_up.action",		"ButtonActionTGUp",	"string", "" },
	{ "buttons.tg_down.pin",		"ButtonPinTGDown",	"number", 0 },
	{ "buttons.tg_down.action",		"ButtonActionTGDown",	"string", "" },
	{ "buttons.double_click_timeout",	"DoubleClickTimeout",	"number", 400,		"ms" },
	{ "buttons.long_press_timeout",		"LongPressTimeout",	"number", 400,		"ms" },

	{ "midi_buttons.channel",		"MIDIButtonCh",		"number", 17,		"0: off, 1-16, 17: any" },
	{ "midi_buttons.notes",			"MIDIButtonNotes",	"bool",   false,	"true: note numbers (note on is pressed), not CCs" },
	{ "midi_buttons.prev",			"MIDIButtonPrev",	"number", 46 },
	{ "midi_buttons.next",			"MIDIButtonNext",	"number", 47 },
	{ "midi_buttons.back",			"MIDIButtonBack",	"number", 48 },
	{ "midi_buttons.select",		"MIDIButtonSelect",	"number", 49 },
	{ "midi_buttons.home",			"MIDIButtonHome",	"number", 50 },
	{ "midi_buttons.pgm_up",		"MIDIButtonPgmUp",	"number", 51 },
	{ "midi_buttons.pgm_down",		"MIDIButtonPgmDown",	"number", 52 },
	{ "midi_buttons.bank_up",		"MIDIButtonBankUp",	"number", 53 },
	{ "midi_buttons.bank_down",		"MIDIButtonBankDown",	"number", 54 },
	{ "midi_buttons.tg_up",			"MIDIButtonTGUp",	"number", 55 },
	{ "midi_buttons.tg_down",		"MIDIButtonTGDown",	"number", 56 },

	{ "encoder.enabled",			"EncoderEnabled",	"bool",   true },
	{ "encoder.pin_clock",			"EncoderPinClock",	"number", 10 },
	{ "encoder.pin_data",			"EncoderPinData",	"number", 9 },
	{ "encoder.resolution",			"EncoderResolution",	"resolution", "full",	"full, half or quarter" },
	{ "encoder.reboot_hold",		"EncoderRebootHold",	"number", 120,		"seconds the switch is held to reboot, 0: never" },

	{ "controls.encoders",			"ControlEncoders",	"encoders", nil,	"rotary encoders (8 at most): each detent runs the turn action with +1 or -1 steps; the switch pin is a button. E.g. { { clock = 17, data = 27, switch = 22, turn = \"volume:4\", click = \"mute\" } }; resolution: full (default), half or quarter" },
	{ "controls.buttons",			"ControlButtons",	"buttons", nil,		"GPIO (pin) or MIDI (cc, on midi_buttons.channel) buttons, e.g. { { pin = 5, click = \"mute\", long_press = \"tune_reset\" } }" },

	{ "network.enabled",			"NetworkEnabled",	"bool",   false },
	{ "network.type",			"NetworkType",		"string", "wlan",	"wlan or ethernet" },
	{ "network.hostname",			"NetworkHostname",	"string", "MiniDexed" },
	{ "network.dhcp",			"NetworkDHCP",		"bool",   true,		"false: the addresses below" },
	{ "network.ip_address",			"NetworkIPAddress",	"ip",     nil },
	{ "network.subnet_mask",		"NetworkSubnetMask",	"ip",     nil },
	{ "network.default_gateway",		"NetworkDefaultGateway", "ip",    nil },
	{ "network.dns_server",			"NetworkDNSServer",	"ip",     nil },
	{ "network.ftp",			"NetworkFTPEnabled",	"bool",   false },
	{ "network.syslog",			"NetworkSyslogEnabled",	"bool",   false },
	{ "network.syslog_server",		"NetworkSyslogServerIPAddress", "ip", nil },
	{ "network.udp_midi",			"UDPMIDIEnabled",	"bool",   false,	"MIDI over UDP, port 1999" },
	{ "network.udp_midi_address",		"UDPMIDIIPAddress",	"ip",     nil,		"where it sends; default: broadcast, 0.0.0.0: does not send" },

	{ "usb.gadget",				"USBGadget",		"bool",   false,	"the Pi is a USB MIDI device" },
	{ "usb.gadget_pin",			"USBGadgetPin",		"number", 0,		"GPIO pin that, held low, chooses gadget mode; 0: none" },

	{ "lua.scripts",			"LuaScripts",		"bool",   true,		"load SD:/lua/scripts/*.lua at boot" },
	{ "lua.script_sysex",			"LuaScriptSysEx",	"bool",   true,		"accept scripts over MIDI SysEx (tools/lua-sysex.py)" },
	{ "lua.restore_modules",		"LuaRestoreModules",	"bool",   false,	"at boot, write the built-in modules missing from SD:/lua/ there (files that are there are kept)" },
	{ "lua.late_note",			"LuaLateNote",		"number", 100,		"ms a note on may wait while Lua is busy; later, it is skipped; 0: never" },
	{ "lua.watchdog_stop",			"LuaWatchdogStop",	"number", 1000,		"ms before the Lua code is stopped; 0: never" },
	{ "lua.watchdog_reboot",		"LuaWatchdogReboot",	"number", 0,		"s before the system reboots; 0: never" },

	{ "reset_button.pin",			"ResetButtonPin",	"number", 0,		"GPIO pin, to ground; 0: none" },
	{ "reset_button.hold",			"ResetButtonHold",	"number", 3000,		"ms" },

	{ "midi_led.pin",			"MIDILEDPin",		"number", 0,		"GPIO pin; 0: none" },
	{ "midi_led.flash",			"MIDILEDFlash",		"number", 30,		"ms it stays lit after a message" },
	{ "midi_led.active_low",		"MIDILEDActiveLow",	"bool",   false,	"lit when the pin is low" },

	{ "fault_led.pin",			"FaultLEDPin",		"number", 0,		"GPIO pin; 0: none. Read at boot" },
	{ "fault_led.hold",			"FaultLEDHold",		"number", 2000,		"ms it stays lit after a Lua error; 0: until a reset" },
	{ "fault_led.active_low",		"FaultLEDActiveLow",	"bool",   false,	"lit when the pin is low" },

	{ "tuning.scale",			"TuningScale",		"string", nil,		"a Scala scale, e.g. \"SD:/tuning/werckmeister3.scl\"; none: equal temperament" },
	{ "tuning.keymap",			"TuningKeymap",		"string", nil,		"its Scala keyboard mapping (.kbm); none: note 60 is the first degree, A4 (69) 440 Hz" },
	{ "tuning.offset",			"TuningOffset",		"cents",  0,		"cents, -2400..2400: moves every TG (master tune)" },

	{ "debug.midi_dump",			"MIDIDumpEnabled",	"bool",   false },
	{ "debug.profile",			"ProfileEnabled",	"bool",   false },
}

M.LuaMaxInstructions = 10000000	-- then the file is stopped

local ENGINE = { msfa = 0, mki = 1, opl = 2 }
local DETENTS = { full = 4, half = 2, quarter = 1 }

---------------------------------------------------------------------------
-- Checking values

local function whole(v)
	return type(v) == "number" and v == math.floor(v) and v >= 0 and v <= 4294967295
end

local function ip(v)
	local parts
	if type(v) == "string" then
		parts = { v:match("^(%d+)%.(%d+)%.(%d+)%.(%d+)$") }
		if #parts ~= 4 then return nil end
		for i = 1, 4 do parts[i] = tonumber(parts[i]) end
	elseif type(v) == "table" and #v == 4 then
		parts = { v[1], v[2], v[3], v[4] }
	else
		return nil
	end
	for i = 1, 4 do
		local n = parts[i]
		if type(n) ~= "number" or n ~= math.floor(n) or n < 0 or n > 255 then return nil end
	end
	return parts
end

-- "in,out" or { from = "in", to = "out" } -> "in", "out"
local function thru(v)
	local from, to
	if type(v) == "string" then
		from, to = v:match("^([^,]*),(.*)$")
	elseif type(v) == "table" then
		from, to = v.from, v.to
	end
	if type(from) == "string" and type(to) == "string" and from ~= "" and to ~= "" then
		return from, to
	end
	return nil
end

-- A list (1..n, nothing else) whose every item passes ok(item)
local function list_of(v, ok)
	if type(v) ~= "table" then return nil end
	local n = #v
	for k in pairs(v) do
		if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then return nil end
	end
	for i = 1, n do
		if not ok(v[i]) then return nil end
	end
	return v
end

-- A controls button: a GPIO pin (1-53) or a MIDI button CC (1-127), and
-- at least one trigger bound to an action name
local ButtonFields = { click = true, double_click = true, long_press = true }
local function button(b)
	if type(b) ~= "table" then return false end
	local pin, cc = b.pin, b.cc
	if not ((whole(pin) and pin >= 1 and pin <= 53 and cc == nil)
		or (whole(cc) and cc >= 1 and cc <= 127 and pin == nil)) then
		return false
	end
	local any = false
	for k, a in pairs(b) do
		if ButtonFields[k] then
			if type(a) ~= "string" then return false end
			any = true
		elseif k ~= "pin" and k ~= "cc" then
			return false
		end
	end
	return any
end

-- A controls encoder: clock and data pins, a turn action; a switch pin
-- with its triggers, a resolution, optional
local EncoderFields = { clock = true, data = true, switch = true, turn = true, resolution = true }
local MaxEncoders = 8
local function encoder(e)
	if type(e) ~= "table" then return false end
	local function pin(p) return whole(p) and p >= 1 and p <= 53 end
	if not (pin(e.clock) and pin(e.data) and e.clock ~= e.data and type(e.turn) == "string") then
		return false
	end
	if e.switch ~= nil and not (pin(e.switch) and e.switch ~= e.clock and e.switch ~= e.data) then
		return false
	end
	if e.resolution ~= nil and not (type(e.resolution) == "string" and DETENTS[e.resolution:lower()]) then
		return false
	end
	for k, a in pairs(e) do
		if ButtonFields[k] then
			if type(a) ~= "string" or e.switch == nil then return false end
		elseif not EncoderFields[k] then
			return false
		end
	end
	return true
end

-- The controls' GPIO pins and the fault LED's must be free: not the menu
-- encoder's, a menu button's (they may share one pin among them), the
-- reset button's, the MIDI LED's, or another control's. A control with a
-- pin in use is left out, as is the fault LED (a warning).
local function controls_pins(c, warnings)
	local used = {}
	local function take(pin, what)
		used[pin] = used[pin] or what
	end
	if c.EncoderEnabled then
		take(c.EncoderPinClock, "encoder.pin_clock")
		take(c.EncoderPinData, "encoder.pin_data")
	end
	for _, row in ipairs(M.schema) do
		local name = row[2]
		if name:match("^ButtonPin") and (c[name] or 0) ~= 0 then take(c[name], row[1]) end
	end
	if (c.ResetButtonPin or 0) ~= 0 then take(c.ResetButtonPin, "reset_button.pin") end
	if (c.MIDILEDPin or 0) ~= 0 then take(c.MIDILEDPin, "midi_led.pin") end
	if (c.FaultLEDPin or 0) ~= 0 then
		if used[c.FaultLEDPin] then
			warnings[#warnings + 1] = ("fault_led.pin: pin %d is used by %s (no fault LED)")
				:format(c.FaultLEDPin, used[c.FaultLEDPin])
			c.FaultLEDPin = 0
		else
			take(c.FaultLEDPin, "fault_led.pin")
		end
	end

	local function keep(list, setting, pins_of)
		if not list then return nil end
		local kept = {}
		for i, item in ipairs(list) do
			local free = true
			for _, pin in ipairs(pins_of(item)) do
				if used[pin] then
					warnings[#warnings + 1] = ("%s[%d]: pin %d is used by %s (left out)")
						:format(setting, i, pin, used[pin])
					free = false
					break
				end
			end
			if free then
				for _, pin in ipairs(pins_of(item)) do take(pin, ("%s[%d]"):format(setting, i)) end
				kept[#kept + 1] = item
			end
		end
		return kept
	end
	c.ControlEncoders = keep(c.ControlEncoders, "controls.encoders",
		function (e) return { e.clock, e.data, e.switch } end)
	c.ControlButtons = keep(c.ControlButtons, "controls.buttons",
		function (b) return { b.pin } end)
end

-- Each kind: function(value) -> resolved value, or nil if it is not one
local check = {
	number = function (v) if whole(v) then return v end end,
	bool = function (v)
		if type(v) == "boolean" then return v end
		if type(v) == "number" then return v ~= 0 end
	end,
	string = function (v) if type(v) == "string" then return v end end,
	ip = ip,
	engine = function (v) return type(v) == "string" and ENGINE[v:lower()] and v:lower() or nil end,
	resolution = function (v) return type(v) == "string" and DETENTS[v:lower()] and v:lower() or nil end,
	thru = function (v) if thru(v) then return v end end,
	tgs = function (v) if whole(v) then return v end end,
	polyphony = function (v) if whole(v) then return v end end,
	chunk = function (v) if whole(v) and v > 0 then return v end end,
	cents = function (v)
		if type(v) == "number" and v >= -2400 and v <= 2400 then return v end
	end,
	buttons = function (v) return list_of(v, button) end,
	encoders = function (v)
		return type(v) == "table" and #v <= MaxEncoders and list_of(v, encoder) or nil
	end,
}

-- A value for a message (a table's address would change every run)
local function describe(v)
	if type(v) == "string" then return ("%q"):format(v) end
	if type(v) == "table" or type(v) == "function" then return "a " .. type(v) end
	return tostring(v)
end

local Expect = {
	number = "a whole number from 0", bool = "true or false", string = "a string",
	ip = "an IP address (\"a.b.c.d\")", engine = "msfa, mki or opl",
	resolution = "full, half or quarter", thru = "{ from = ..., to = ... }",
	tgs = "a whole number", polyphony = "a whole number", chunk = "a whole number above 0",
	cents = "a number from -2400 to 2400",
	buttons = "a list of { pin = ... or cc = ..., click, double_click, long_press = \"action\" }",
	encoders = "a list (8 at most) of { clock = pin, data = pin, turn = \"action\" [, switch = pin, click, double_click, long_press = \"action\", resolution] }",
}

---------------------------------------------------------------------------
-- The file

-- An empty table for each section and group: the file's globals
local function new_env()
	local env = {}
	for _, s in ipairs(M.schema) do
		local t = env
		for part in s[1]:gmatch("([%w_]+)%.") do
			t[part] = t[part] or {}
			t = t[part]
		end
	end
	return env
end

local function lookup(root, path)
	local v = root
	for part in path:gmatch("[%w_]+") do
		if type(v) ~= "table" then return nil end
		v = v[part]
	end
	return v
end

-- The paths of the file's values that are not settings
local function unknown(root, known)
	local found = {}
	local function walk(t, prefix, depth)
		for k, v in pairs(t) do
			local path = prefix .. tostring(k)
			if known[path] == "group" then
				if type(v) == "table" then
					walk(v, path .. ".", depth + 1)
				else
					found[#found + 1] = path
				end
			elseif not known[path] and type(v) ~= "function" then
				found[#found + 1] = path
			end
		end
	end
	walk(root, "", 0)
	table.sort(found)
	return found
end

local Known
local function known_paths()
	if Known then return Known end
	Known = {}
	for _, s in ipairs(M.schema) do
		Known[s[1]] = "setting"
		local prefix = ""
		for part in s[1]:gmatch("([%w_]+)%.") do
			prefix = prefix .. part
			Known[prefix] = "group"
			prefix = prefix .. "."
		end
	end
	return Known
end

-- Runs a settings file. Returns its table, or nil and an error message
-- (nil, nil if there is no such file).
local function run(path, platform)
	local text = datafile.read(path)
	if not text then return nil, nil end
	local pf = {}
	for k, v in pairs(platform or {}) do pf[k] = v end
	return datafile.run(text, path, new_env(), {
		lib = { platform = pf },
		max_instructions = M.LuaMaxInstructions,
	})
end

-- The resolved settings from the file's table (nil: all defaults). Appends
-- a line to warnings for each value that was not used.
local function resolve(root, platform, warnings)
	root = root or {}
	local c = {}
	for _, s in ipairs(M.schema) do
		local path, name, kind, default = s[1], s[2], s[3], s[4]
		local v = lookup(root, path)
		local value = nil
		if v ~= nil then
			value = check[kind](v)
			if value == nil then
				warnings[#warnings + 1] = ("%s: %s is not %s"):format(path, describe(v), Expect[kind])
			end
		end
		if value == nil and kind ~= "ip" then value = default end
		c[name] = value
	end

	-- Number of tone generators and polyphony: only min or max TGs
	local tgs = c.ToneGenerators
	if tgs ~= nil and tgs ~= platform.MinToneGenerators and tgs ~= platform.AllToneGenerators then
		warnings[#warnings + 1] = ("engine.tone_generators: %d is not %d or %d"):format(
			tgs, platform.MinToneGenerators, platform.AllToneGenerators)
		tgs = nil
	end
	c.ToneGenerators = tgs or platform.DefToneGenerators
	if c.Polyphony ~= nil and c.Polyphony > platform.MaxNotes then
		warnings[#warnings + 1] = ("engine.polyphony: %d is more than %d"):format(c.Polyphony, platform.MaxNotes)
		c.Polyphony = nil
	end
	c.Polyphony = c.Polyphony or platform.DefaultNotes

	-- May be overridden later by the USBGadgetPin state
	c.USBGadgetMode = c.USBGadget

	-- Audio chunk size defaults depend on the device and the core count
	if not c.ChunkSize then
		if c.SoundDevice == "hdmi" then
			c.ChunkSize = 384 * 6
		elseif platform.MultiCore then
			c.ChunkSize = c.QuadDAC8Chan and 1024 or 256	-- 128 per channel
		else
			c.ChunkSize = 1024
		end
	end

	c.EngineType = ENGINE[c.EngineType:lower()]

	c.MIDIThruIn, c.MIDIThruOut = "", ""
	if c.MIDIThru then c.MIDIThruIn, c.MIDIThruOut = thru(c.MIDIThru) end
	c.MIDIThru2In, c.MIDIThru2Out = "", ""
	if c.MIDIThru2 then c.MIDIThru2In, c.MIDIThru2Out = thru(c.MIDIThru2) end
	c.MIDIThru, c.MIDIThru2 = nil, nil

	c.EncoderDetents = DETENTS[c.EncoderResolution]
	c.EncoderResolution = nil

	controls_pins(c, warnings)

	for _, path in ipairs(unknown(root, known_paths())) do
		warnings[#warnings + 1] = ("%s: not a setting"):format(path)
	end
	return c
end

-- Keeps a copy of a settings file that ran, for when a later one does not
local function keep(path, copy)
	local text = datafile.read(path)
	if text and datafile.read(copy) ~= text then
		local ok, err = datafile.write(copy, text)
		if not ok then print(("config: cannot write %s: %s"):format(copy, tostring(err))) end
	end
end

-- Returns the resolved settings, and an error message or nil. Warnings
-- are logged, and kept in M.warnings.
function M.load(path, platform)
	platform = platform or M.platform
	M.platform = platform		-- for later loads (tests)
	local system = path == M.File

	local root, err = run(path, platform)
	local used = path
	if not root then
		if err then
			print(("config: %s cannot be used: %s"):format(path, err))
		else
			print(("config: no %s, using the defaults"):format(path))
			local ini = path:gsub("%.lua$", ".ini")
			local f = ini ~= path and io.open(ini, "rb")
			if f then
				f:close()
				print(("config: %s is not read any more: convert it with tools/ini2lua.py"):format(ini))
			end
		end
		if system then
			root = run(M.LastGood, platform)
			if root then
				used = M.LastGood
				print(("config: using %s"):format(M.LastGood))
			end
		end
	elseif system then
		keep(path, M.LastGood)
	end

	local warnings = {}
	local c = resolve(root, platform, warnings)
	for _, w in ipairs(warnings) do print(("config: %s: %s"):format(used, w)) end
	M.warnings, M.error = warnings, err

	if system then
		M.current = c	-- the system configuration, for other modules
	end
	return c, err
end

-- The resolved settings of a table (as a settings file gives it), for tests
-- and scripts: M.resolve(root[, platform]) -> settings, warnings
function M.resolve(root, platform)
	local warnings = {}
	return resolve(root, platform or M.platform, warnings), warnings
end

return M
