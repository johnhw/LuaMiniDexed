-- config.lua
--
-- MiniDexed's settings: SD:/minidexed.lua.
--
-- The settings file is Lua (datafile.lua), in sections:
--
--   board = "pirate_audio"
--   sound = { device = "i2s", sample_rate = 48000 }
--   display.type = "ssd1306"
--   network.ip_address = "192.168.1.20"       -- or { 192, 168, 1, 20 }
--   if platform.MultiCore then engine.tone_generators = 16 end
--
-- Every section exists before the file runs, so "section.name = value"
-- works as well as a whole table. A setting left out has its default (the
-- schema below; src/config/minidexed.lua shows them all). The file sees platform
-- (below) and the math, string and table libraries, and is stopped if it
-- runs too long.
--
-- config.load(path, platform) runs the file and returns the resolved
-- settings, a table shaped as the file (cfg.sound.device, cfg.controls.
-- encoders, ...) with one value for every setting: values checked,
-- defaults filled in (those that depend on the platform too), choices in
-- lower case. A value of the wrong kind is logged and its default used; a
-- number out of range is logged and kept to the range. nil is "none" (no
-- pin, no address). C++ reads its settings from this table by path
-- (CONFIG_FIELDS in config.h; nil there: its own default, which is none).
--
-- board names a preset for the hardware, a file of settings like this one
-- (M.BoardDir .. NAME .. ".lua": SD:/boards/, from hwconfig/ in the
-- source) for what the board fixes: the sound device, the display, the
-- controls. Each setting this file gives replaces the board's.
--
-- If the file cannot be run (a syntax error, say), the last one that could
-- is used (M.LastGood, kept by config.load), so a typo does not cost the
-- sound device or the display. Without either, every setting has its
-- default.
--
-- platform holds build constants from C++ (CConfig):
--   MinToneGenerators, AllToneGenerators, DefToneGenerators,
--   MaxNotes, DefaultNotes, MultiCore (boolean), and the limits of the
--   C++ code: ThruRoutes, MaxEncoders, MaxRouteSteps (M.ThruRoutes, ...)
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
	{ "board", "Hardware preset: SD:/boards/NAME.lua sets what the board fixes (sound device, display, controls); every setting in this file replaces the board's" },
	{ "sound", "Sound output" },
	{ "engine", "Synthesizer" },
	{ "reverb", "Reverb: the type, what both types take (0-1), and Dattorro's own; each performance may override any effect setting" },
	{ "delay", "Feedback delay: fed from each TG's delay send, each echo darker than the last; level 0 is off" },
	{ "chorus", "Chorus: three swept voices, left, centre and right, added to the TGs' mix; level 0 is off" },
	{ "eq", "Equalizer on the whole mix, after the effects: a low shelf, three peaks, a high shelf; a band at 0 dB is off, and all at 0 dB take the EQ out of the path" },
	{ "midi", "MIDI" },
	{ "performance", "Performances" },
	{ "display", "Display: which one, its size in characters, what it shows; its own settings are in the section of its type" },
	{ "hd44780", "HD44780 character LCD (display.type = \"hd44780\"): on GPIO pins, or on an I2C backpack" },
	{ "ssd1306", "SSD1306 OLED on I2C (display.type = \"ssd1306\")" },
	{ "spi", "SPI bus (for the ST7789)" },
	{ "st7789", "ST7789 colour display on SPI (display.type = \"st7789\")" },
	{ "controls", "Controls: buttons and rotary encoders whose triggers (click, double_click, long_press, hold, turn, press_turn) run actions (lua/actions.lua: select, menu, mute, volume_up, tune_down:5, ...)" },
	{ "network", "Network" },
	{ "usb", "USB" },
	{ "lua", "Lua scripts and the watchdog" },
	{ "reset_button", "Reset button: held, it resets the system in safe mode" },
	{ "midi_led", "MIDI LED: flashes when a MIDI message comes in (not clock or active sensing)" },
	{ "fault_led", "Fault LED: lit a while after a Lua error, blinking in safe mode, lit while Lua is stopped" },
	{ "tuning", "Microtuning (lua/tuning.lua): a Scala scale and keyboard mapping, every TG" },
	{ "debug", "Debugging" },
	{ "modules", "Module constants (the M.Name fields of src/lua/*.lua), set before the start" },
}

-- The settings: { path, kind, default, comment, min = , max = , choices = }
--   path:    where it is in the file and the resolved table (section.name)
--   kind:    "number" (whole), "real" (decimals allowed): from min to max
--              (a value out of range is kept to it, with a warning);
--            "bool"; "string"; "choice" (one of choices, any case);
--            "pin" (a GPIO pin, 1-53); "i2c" (an I2C address, 0x03-0x77);
--            "channel" (a MIDI channel: 1-16, "omni" or "off"; the
--              channels choices those it may be); "ip" (a string
--              "a.b.c.d" or { a, b, c, d }); "cc_map" (midi.cc);
--            "thru", "route", "buttons", "encoders" (the lists below);
--            "cents" (-2400..2400)
--   default: nil means none (no pin, no address: the hardware is not
--            there) or, where the comment says, one the platform decides;
--            a table is copied for each load
--   comment: what it is, for src/config/minidexed.lua (which
--            tools/ini2lua.py writes from these rows, ranges and all)
--
-- The controls' default: the menu encoder (a KY-040) with its switch
local MENU_ENCODERS = {
	{ clock = 10, data = 9, turn = "menu", switch = 11, press_turn = "menu_press",
	  click = "select", double_click = "home", long_press = "back",
	  hold = "reboot", hold_time = 120000 },
}
-- What each CC does (lua/midi.lua resolves the names): on a TG's channel,
-- a TG setting of the performance file (by its path, kept to its range),
-- the controllers, sustain, sostenuto, hold, expression, the bank select;
-- CCs 46-56 drive the menus (MIDI buttons). CCs 120-127 are the channel
-- mode messages, always.
local CC_MAP = {
	[0] = "bank_msb", [1] = "mod_wheel", [2] = "breath_control", [4] = "foot_control",
	[5] = "portamento.time", [7] = "volume", [10] = "pan", [11] = "expression",
	[32] = "bank_lsb", [46] = "action:down", [47] = "action:up", [48] = "action:back",
	[49] = "action:select", [50] = "action:home", [51] = "action:program_up",
	[52] = "action:program_down", [53] = "action:bank_up", [54] = "action:bank_down",
	[55] = "action:tg_up", [56] = "action:tg_down", [64] = "sustain",
	[65] = "portamento.mode", [66] = "sostenuto", [69] = "hold", [71] = "resonance",
	[74] = "cutoff", [91] = "reverb_send", [94] = "detune",
}
local NONE = {}
local U32 = 4294967295

M.schema = {
	{ "board",				"string", nil,		"e.g. \"pirate_audio\"; nil: none" },

	{ "sound.compressor",			"bool",   nil,		"nil: each TG's compressor as the performance has it; true or false: every TG's on or off (off helps a Pi 2 with many TGs)" },
	{ "sound.device",			"choice", "pwm",	"pwm (headphone jack), i2s (DAC), hdmi or null", choices = { "pwm", "i2s", "hdmi", "null" } },
	{ "sound.sample_rate",			"number", 48000,	"Hz", min = 8000, max = 192000 },
	{ "sound.chunk_size",			"number", nil,		"samples per audio buffer; nil: 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1", min = 64, max = 4096 },
	{ "sound.dac_i2c_address",		"i2c",    nil,		"nil: find it" },
	{ "sound.channels_swapped",		"bool",   false },
	{ "sound.quad_dac_8chan",		"bool",   false,	"eight channels, one per TG" },
	{ "sound.master_volume",		"number", 27,		"the gain is its square: 27 is -27 dB, 64 -12 dB, 127 full", min = 0, max = 127 },
	{ "sound.effects_route",		"route",  nil,		"the effects' order, each from one bus (main, reverb, delay) to another, e.g. { { effect = \"chorus\", from = \"main\", to = \"main\" }, { effect = \"reverb\", from = \"reverb\", to = \"main\" } }; nil: chorus, delay, reverb, then eq" },

	{ "engine.type",			"choice", "msfa",	"msfa (modern), mki (Mark I) or opl", choices = { "msfa", "mki", "opl" } },
	{ "engine.tone_generators",		"number", nil,		"8 to 32 on a Pi 4 or 5 (8 on a Pi 2 or 3, 1 on a Pi 1); nil: 8", min = 1 },
	{ "engine.polyphony",			"number", nil,		"notes per TG, up to 32 (16 on a Pi 2 or 3, 8 on a Pi 1); nil: the most, but 24 above 16 TGs", min = 1 },
	{ "engine.cpu_guard",			"bool",   true,		"while the CPU is slowed (too hot, supply too low), half the notes per TG (fewer still if that is not enough), so the sound does not break up" },

	-- The effects (src/core/effects.h, lua/fx.lua): the defaults of every
	-- performance, which may override any of them (its effects table).
	-- These rows mirror the C++ tables (tests/lua/fx.lua checks them).
	{ "reverb.type",			"choice", "plate",	"plate, or dattorro (Jon Dattorro's, from his 1997 paper)", choices = { "plate", "dattorro" } },
	{ "reverb.size",			"real",   0.7,		"each of the reverb's settings (both types take them)", min = 0, max = 1 },
	{ "reverb.high_damp",			"real",   0.5,		nil, min = 0, max = 1 },
	{ "reverb.low_damp",			"real",   0.5,		"the plate only", min = 0, max = 1 },
	{ "reverb.low_pass",			"real",   0.3,		nil, min = 0, max = 1 },
	{ "reverb.diffusion",			"real",   0.65,		nil, min = 0, max = 1 },
	{ "reverb.level",			"real",   1,		"the tail's level (0: off)", min = 0, max = 1 },
	{ "reverb.enabled",			"bool",   true,		"false: out of the route (the TGs' reverb sends go nowhere)" },
	{ "reverb.dattorro.predelay",		"real",   0,		"ms before the tail starts", min = 0, max = 500 },
	{ "reverb.dattorro.size",		"real",   1.0,		"scales every delay (1: the paper's)", min = 0.25, max = 2 },
	{ "reverb.dattorro.modulation",		"real",   1.0,		"the depth of the tail's chorus (1: the paper's)", min = 0, max = 4 },
	{ "reverb.dattorro.modulation_rate",	"real",   1.0,		"Hz", min = 0, max = 10 },
	{ "reverb.dattorro.input_diffusion_1",	"real",   0.75,		nil, min = 0, max = 0.9 },
	{ "reverb.dattorro.input_diffusion_2",	"real",   0.625,	nil, min = 0, max = 0.9 },
	{ "delay.time_left",			"real",   375,		"ms", min = 1, max = 2000 },
	{ "delay.time_right",			"real",   500,		"ms", min = 1, max = 2000 },
	{ "delay.feedback",			"real",   0.5,		"each echo's gain from the last", min = 0, max = 0.95 },
	{ "delay.tone",				"real",   10000,	"Hz, the low pass on each echo (20000: none)", min = 100, max = 20000 },
	{ "delay.ping_pong",			"real",   0,		"1 bounces the echoes between left and right", min = 0, max = 1 },
	{ "delay.level",			"real",   0,		"the echoes' level (0: off)", min = 0, max = 1 },
	{ "delay.reverb_send",			"real",   0,		"how much of the echoes go on into the reverb", min = 0, max = 1 },
	{ "delay.enabled",			"bool",   true },
	{ "chorus.rate",			"real",   0.6,		"Hz, the sweep", min = 0.05, max = 5 },
	{ "chorus.depth",			"real",   2,		"ms, each voice's sweep either side of the delay", min = 0, max = 5 },
	{ "chorus.delay",			"real",   12,		"ms, the voices' centre", min = 5, max = 30 },
	{ "chorus.level",			"real",   0,		"the voices' level (0: off; 1: as loud as the dry)", min = 0, max = 1 },
	{ "chorus.enabled",			"bool",   true },
	{ "eq.low_freq",			"real",   100,		"Hz, the low shelf's midpoint (half its gain)", min = 20, max = 20000 },
	{ "eq.low_gain",			"real",   0,		"dB (0: off)", min = -18, max = 18 },
	{ "eq.mid1_freq",			"real",   400,		"Hz, peak 1's centre", min = 20, max = 20000 },
	{ "eq.mid1_gain",			"real",   0,		"dB (0: off)", min = -18, max = 18 },
	{ "eq.mid1_q",				"real",   1,		"higher is narrower (1: about 1.4 octaves)", min = 0.1, max = 10 },
	{ "eq.mid2_freq",			"real",   1500,		"Hz, peak 2's centre", min = 20, max = 20000 },
	{ "eq.mid2_gain",			"real",   0,		"dB (0: off)", min = -18, max = 18 },
	{ "eq.mid2_q",				"real",   1,		"higher is narrower (1: about 1.4 octaves)", min = 0.1, max = 10 },
	{ "eq.mid3_freq",			"real",   5000,		"Hz, peak 3's centre", min = 20, max = 20000 },
	{ "eq.mid3_gain",			"real",   0,		"dB (0: off)", min = -18, max = 18 },
	{ "eq.mid3_q",				"real",   1,		"higher is narrower (1: about 1.4 octaves)", min = 0.1, max = 10 },
	{ "eq.high_freq",			"real",   8000,		"Hz, the high shelf's midpoint (half its gain)", min = 20, max = 20000 },
	{ "eq.high_gain",			"real",   0,		"dB (0: off)", min = -18, max = 18 },
	{ "eq.enabled",				"bool",   true },

	{ "midi.baud_rate",			"number", 31250,	"serial MIDI", min = 300, max = 4000000 },
	{ "midi.thru",				"thru",   NONE,		"routes, each message from one device sent on to another as it arrives, e.g. { { from = \"umidi1\", to = \"ttyS1\" } }" },
	{ "midi.thru_ignore_clock",		"bool",   false },
	{ "midi.thru_ignore_active_sensing",	"bool",   false },
	{ "midi.program_change",		"bool",   true,		"false: ignore program changes" },
	{ "midi.expand_pc_across_banks",	"bool",   true,		"program changes 0-127 select from four banks (else 0-31 only)" },
	{ "midi.ignore_all_notes_off",		"bool",   false },
	{ "midi.auto_voice_dump_on_pc",		"bool",   false },
	{ "midi.headerless_sysex_voices",	"bool",   false },
	{ "midi.cc",				"cc_map", CC_MAP,	"what each CC (0-119) does, [CC] = what: a TG setting (\"cutoff\", \"pitch_bend.range\"; lua/midi.lua CCTargets) on the TGs of the CC's channel; \"tg3.volume\" (TG 3's) or \"all.expression\" (every TG's) or an effect's (\"reverb.size\") on any channel a TG listens to; \"action:NAME\" or a button { click = \"action\", long_press = ... } on controls.midi_channel" },
	{ "midi.program_out",			"string", nil,		"a device (e.g. \"ttyS1\") that voice changes made in the menus go out of, as bank select and program change; nil: not sent" },

	{ "performance.select_channel",		"channel", "off",	"program changes on this channel select performances (off: they select voices)" },
	{ "performance.select_to_load",		"bool",   false,	"the menu loads a performance only when it is selected" },
	{ "performance.fade_ms",		"real",   20,		"ms the output fades out before a performance loads (the notes stop) and in after; 0: no fade, the notes go on", min = 0, max = 1000 },

	{ "display.type",			"choice", "none",	"none, hd44780, ssd1306 or st7789", choices = { "none", "hd44780", "ssd1306", "st7789" } },
	{ "display.columns",			"number", nil,		"nil: the display's: 16 on an HD44780, 20 on a 128-pixel SSD1306, 15 on a 240-pixel ST7789 (30 with small_font)", min = 1, max = 40 },
	{ "display.rows",			"number", nil,		"nil: 2 (an SSD1306: a row per 16 pixels)", min = 1, max = 8 },
	{ "display.midi_activity",		"bool",   false,	"the last column of line 1 flashes * for a note, ~ for a CC" },
	{ "display.show_midi_edits",		"bool",   true,		"a voice parameter changed by SysEx (an editor) is shown for a moment" },

	{ "hd44780.i2c_address",		"i2c",    nil,		"nil: on GPIO pins; an I2C backpack is often 0x27" },
	{ "hd44780.pin_enable",			"pin",    17 },
	{ "hd44780.pin_register_select",	"pin",    4 },
	{ "hd44780.pin_read_write",		"pin",    nil,		"nil: not connected" },
	{ "hd44780.pin_data4",			"pin",    22 },
	{ "hd44780.pin_data5",			"pin",    23 },
	{ "hd44780.pin_data6",			"pin",    24 },
	{ "hd44780.pin_data7",			"pin",    25 },

	{ "ssd1306.i2c_address",		"i2c",    0x3C },
	{ "ssd1306.width",			"number", 128,		nil, min = 64, max = 128 },
	{ "ssd1306.height",			"number", 32,		nil, min = 32, max = 64 },
	{ "ssd1306.rotate",			"bool",   false },
	{ "ssd1306.mirror",			"bool",   false },

	{ "spi.bus",				"number", nil,		"0 for any Pi (GPIO 10, 11, 8, 7), 3-6 on a Pi 4; nil: 0 for an ST7789, else none", min = 0, max = 6 },
	{ "spi.mode",				"number", 0,		nil, min = 0, max = 3 },
	{ "spi.clock_khz",			"number", 15000,	nil, min = 1, max = 125000 },

	{ "st7789.data",			"pin",    nil,		"the D/C pin" },
	{ "st7789.select",			"number", 0,		"CE0 or CE1", min = 0, max = 1 },
	{ "st7789.reset",			"pin",    nil,		"nil: none" },
	{ "st7789.backlight",			"pin",    nil,		"nil: none" },
	{ "st7789.width",			"number", 240,		nil, min = 1, max = 480 },
	{ "st7789.height",			"number", 240,		nil, min = 1, max = 480 },
	{ "st7789.rotation",			"choice", 0,		"degrees: 0, 90, 180 or 270", choices = { 0, 90, 180, 270 } },
	{ "st7789.small_font",			"bool",   false },

	{ "controls.double_click",		"number", 400,		"ms", min = 10, max = 5000 },
	{ "controls.long_press",		"number", 400,		"ms", min = 10, max = 5000 },
	{ "controls.midi_channel",		"channel", "omni",	"the channel of midi.cc's actions and buttons" },
	{ "controls.midi_notes",		"bool",   false,	"midi.cc's actions and buttons are notes of those numbers (note on is pressed), not CCs" },
	{ "controls.encoders",			"encoders", MENU_ENCODERS, "rotary encoders: each detent runs the turn action with +1 or -1 steps, or press_turn while the switch is held; the switch is a button. resolution: full (default), half or quarter" },
	{ "controls.buttons",			"buttons", NONE,	"GPIO buttons, e.g. { pin = 5, click = \"mute\", long_press = \"tune_reset\" }; hold (with hold_time, ms) fires once when held that long" },

	{ "network.enabled",			"bool",   false },
	{ "network.type",			"choice", "wlan",	"wlan or ethernet", choices = { "wlan", "ethernet" } },
	{ "network.hostname",			"string", "MiniDexed" },
	{ "network.dhcp",			"bool",   true,		"false: the addresses below" },
	{ "network.ip_address",			"ip",     nil },
	{ "network.subnet_mask",		"ip",     nil },
	{ "network.default_gateway",		"ip",     nil },
	{ "network.dns_server",			"ip",     nil },
	{ "network.ftp",			"bool",   false },
	{ "network.syslog",			"bool",   false },
	{ "network.syslog_server",		"ip",     nil },
	{ "network.udp_midi",			"bool",   false,	"MIDI over UDP, port 1999" },
	{ "network.udp_midi_address",		"ip",     nil,		"where it sends; nil: broadcast, 0.0.0.0: does not send" },

	{ "usb.gadget",				"bool",   false,	"the Pi is a USB MIDI device" },
	{ "usb.gadget_pin",			"pin",    nil,		"held low, it chooses gadget mode; nil: none" },

	{ "lua.scripts",			"bool",   true,		"load SD:/lua/scripts/*.lua at boot" },
	{ "lua.script_sysex",			"bool",   true,		"accept scripts over MIDI SysEx (tools/lua-sysex.py)" },
	{ "lua.restore_modules",		"bool",   false,	"at boot, write the built-in modules missing from SD:/lua/ there (files that are there are kept)" },
	{ "lua.late_note",			"number", 100,		"ms a note on may wait while Lua is busy; later, it is skipped; 0: never", min = 0, max = 10000 },
	{ "lua.watchdog_stop",			"number", 1000,		"ms before the Lua code is stopped; 0: never", min = 0, max = 600000 },
	{ "lua.watchdog_reboot",		"number", 0,		"s before the system reboots; 0: never", min = 0, max = 3600 },
	{ "lua.watchdog_hardware",		"number", 15,		"s the main loop may stop (a hang outside Lua) before the Pi restarts; 0: off", min = 0, max = 15 },
	{ "lua.memory_limit",			"number", 0,		"MB Lua may use (past it, a script gets \"not enough memory\"); 0: all but 64 MB of the heap", min = 0, max = 4096 },

	{ "reset_button.pin",			"pin",    nil,		"to ground; nil: none" },
	{ "reset_button.hold",			"number", 3000,		"ms", min = 100, max = 60000 },

	{ "midi_led.pin",			"pin",    nil,		"nil: none" },
	{ "midi_led.flash",			"number", 30,		"ms it stays lit after a message", min = 1, max = 1000 },
	{ "midi_led.active_low",		"bool",   false,	"lit when the pin is low" },

	{ "fault_led.pin",			"pin",    nil,		"nil: none. Read at boot" },
	{ "fault_led.hold",			"number", 2000,		"ms it stays lit after a Lua error; 0: until a reset", min = 0, max = 600000 },
	{ "fault_led.active_low",		"bool",   false,	"lit when the pin is low" },

	{ "tuning.scale",			"string", nil,		"a Scala scale, e.g. \"SD:/tuning/werckmeister3.scl\"; nil: equal temperament" },
	{ "tuning.keymap",			"string", nil,		"its Scala keyboard mapping (.kbm); nil: note 60 is the first degree, A4 (69) 440 Hz" },
	{ "tuning.offset",			"real",   0,		"cents: moves every TG (master tune)", min = -2400, max = 2400 },

	{ "debug.log",				"choice", "notice",	"the log lines written: off (none, C++'s neither), error, warning, notice or debug", choices = { "off", "error", "warning", "notice", "debug" } },
	{ "debug.midi_dump",			"bool",   false },
	{ "debug.profile",			"bool",   false },
	{ "debug.demo",				"bool",   false,	"at boot, play a C major scale until the first note on arrives" },
	{ "debug.demo_step",			"number", 500,		"ms a note of the demo lasts", min = 50, max = 10000 },
	{ "debug.demo_channel",			"number", 1,		"MIDI channel the demo plays on (as if received there)", min = 1, max = 16 },
	{ "modules",				"modules", NONE,	"e.g. { pckeyboard = { Velocity = 90 }, cpuguard = { Slow = 0.7 } }" },
}

M.LuaMaxInstructions = 10000000	-- then the file is stopped

M.LogLevels = { off = 0, error = 1, warning = 2, notice = 3, debug = 4 }	-- (md_log_level)
M.ReverbTypes = { plate = 0, dattorro = 1 }		-- (reverb.type, fx.lua)
-- An encoder's resolution: the transitions of its two pins in a detent
-- (CControlEncoder)
M.EncoderResolutions = { full = 4, half = 2, quarter = 1 }
-- The limits of the C++ code (the platform gives them; these when it does
-- not, as in tests on the host)
M.ThruRoutes = 8		-- CMIDIDevice::ThruRoutes (midi.thru)
M.MaxEncoders = 8		-- CControlEncoder::MaxEncoders (controls.encoders)
M.MaxRouteSteps = 8		-- CEffects::MaxSteps (sound.effects_route)
local Limits = { "ThruRoutes", "MaxEncoders", "MaxRouteSteps" }

---------------------------------------------------------------------------
-- Checking values

local function copy(v)
	if type(v) ~= "table" then return v end
	local t = {}
	for k, x in pairs(v) do t[k] = copy(x) end
	return t
end

local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

local function whole(v)
	return type(v) == "number" and v == math.floor(v) and v >= -U32 and v <= U32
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

-- (GPIO 0 and 1 are the HAT EEPROM's: C++ takes 0 as "none")
local function is_pin(p) return whole(p) and p >= 1 and p <= 53 end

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

-- A button: a GPIO pin (controls.buttons) or none (a MIDI button, in
-- midi.cc), and at least one trigger bound to an action name
local Triggers = {}
for _, t in ipairs(require("buttons").Triggers) do Triggers[t] = true end
local function trigger_field(k, a)	-- true: a good one, false: bad, nil: not one
	if Triggers[k] then return type(a) == "string" end
	if k == "hold_time" then return whole(a) and a > 0 end
	return nil		-- not a trigger field
end
local function button(b, midi)
	if type(b) ~= "table" or (midi and b.pin ~= nil or not midi and not is_pin(b.pin)) then
		return false
	end
	local any = false
	for k, a in pairs(b) do
		local ok = trigger_field(k, a)
		if ok == false then return false end
		if ok == nil and k ~= "pin" then return false end
		any = any or Triggers[k] ~= nil
	end
	return any
end

-- A controls encoder: clock and data pins, a turn action; a press_turn
-- action, a switch pin with its triggers, a resolution, optional
local EncoderFields = { clock = true, data = true, switch = true, resolution = true }
local Turns = { turn = true, press_turn = true }
local function encoder(e)
	if type(e) ~= "table" then return false end
	if not (is_pin(e.clock) and is_pin(e.data) and e.clock ~= e.data and type(e.turn) == "string") then
		return false
	end
	if e.switch ~= nil and not (is_pin(e.switch) and e.switch ~= e.clock and e.switch ~= e.data) then
		return false
	end
	if e.resolution ~= nil and not (type(e.resolution) == "string" and M.EncoderResolutions[e.resolution:lower()]) then
		return false
	end
	for k, a in pairs(e) do
		local ok = trigger_field(k, a)
		if ok == false or (ok and e.switch == nil) then return false end
		if ok == nil then
			if Turns[k] then
				if type(a) ~= "string" or (k == "press_turn" and e.switch == nil) then return false end
			elseif not EncoderFields[k] then
				return false
			end
		end
	end
	return true
end

-- The GPIO pins the hardware the settings use takes: [kind] = pins
M.HardwarePins = {
	serial_midi = { 14, 15 },
	i2s = { 18, 19, 20, 21 },	-- the I2S DAC
	i2c = { 2, 3 },			-- the DAC's control, and I2C displays
	spi0 = { 7, 8, 10, 11 },	-- (not 9, MISO: the ST7789 is only written; Pirate Audio's takes it for D/C)
}

-- The controls' GPIO pins and the fault LED's must be free: not the reset
-- button's, the MIDI LED's, the hardware's the settings use (serial MIDI,
-- the I2S DAC, I2C, the display, the USB gadget pin) or another control's.
-- A control with a pin in use is left out, as is the fault LED (a
-- warning). Hardware that shares a pin is warned of.
local function controls_pins(c, warnings)
	local used = {}
	local function take(pin, what)
		used[pin] = used[pin] or what
	end
	if c.reset_button.pin then take(c.reset_button.pin, "reset_button.pin") end
	if c.midi_led.pin then take(c.midi_led.pin, "midi_led.pin") end

	local function fixed(what, pins)
		local seen = {}
		for _, pin in pairs(pins) do
			if seen[pin] then
				warnings[#warnings + 1] = ("%s: pin %d is given twice"):format(what, pin)
			elseif used[pin] and used[pin] ~= what then
				warnings[#warnings + 1] = ("%s: pin %d is also used by %s")
					:format(what, pin, used[pin])
			end
			seen[pin] = true
			take(pin, what)
		end
	end
	local hw = M.HardwarePins
	fixed("serial MIDI", hw.serial_midi)
	if c.sound.device == "i2s" then
		fixed("the I2S DAC", hw.i2s)
		fixed("I2C", hw.i2c)
	end
	local display, h = c.display.type, c.hd44780
	if display == "ssd1306" or (display == "hd44780" and h.i2c_address) then
		fixed("I2C", hw.i2c)
	elseif display == "st7789" then
		if c.spi.bus == 0 then fixed("SPI 0", hw.spi0) end
		fixed("the ST7789", { c.st7789.data, c.st7789.reset, c.st7789.backlight })
	elseif display == "hd44780" then
		fixed("the HD44780", { h.pin_enable, h.pin_register_select, h.pin_read_write,
				       h.pin_data4, h.pin_data5, h.pin_data6, h.pin_data7 })
	end
	if c.usb.gadget_pin then fixed("usb.gadget_pin", { c.usb.gadget_pin }) end
	local led = c.fault_led
	if led.pin then
		if used[led.pin] then
			warnings[#warnings + 1] = ("fault_led.pin: pin %d is used by %s (no fault LED)")
				:format(led.pin, used[led.pin])
			led.pin = nil
		else
			take(led.pin, "fault_led.pin")
		end
	end

	local function keep(list, setting, pins_of)
		if not list then return nil end
		local kept = {}
		for i, item in ipairs(list) do
			local free = true
			for _, pin in pairs(pins_of(item)) do
				if used[pin] then
					warnings[#warnings + 1] = ("%s[%d]: pin %d is used by %s (left out)")
						:format(setting, i, pin, used[pin])
					free = false
					break
				end
			end
			if free then
				for _, pin in pairs(pins_of(item)) do take(pin, ("%s[%d]"):format(setting, i)) end
				kept[#kept + 1] = item
			end
		end
		return kept
	end
	local controls = c.controls
	controls.encoders = keep(controls.encoders, "controls.encoders",
		function (e) return { e.clock, e.data, e.switch } end)
	controls.buttons = keep(controls.buttons, "controls.buttons",
		function (b) return { b.pin } end)
end

local function in_range(v, s)
	if s.min and v < s.min then return s.min, true end
	if s.max and v > s.max then return s.max, true end
	return v
end

-- Each kind: function(value, row) -> resolved value (and true if it was
-- kept to the range), or nil if it is not one
local check = {
	number = function (v, s) if whole(v) then return in_range(v, s) end end,
	real = function (v, s)
		if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
			return in_range(v, s)
		end
	end,
	bool = function (v) if type(v) == "boolean" then return v end end,
	string = function (v) if type(v) == "string" then return v end end,
	choice = function (v, s)
		if type(v) == "string" then v = v:lower() end
		for _, c in ipairs(s.choices) do if v == c then return v end end
	end,
	pin = function (v) if is_pin(v) then return v end end,
	i2c = function (v) if whole(v) and v >= 0x03 and v <= 0x77 then return v end end,
	channel = function (v, s)
		if whole(v) and v >= 1 and v <= 16 then return v end
		for _, c in ipairs(s.channels or { "omni", "off" }) do if v == c then return v end end
	end,
	ip = ip,
	thru = function (v)
		if type(v) ~= "table" or #v > M.ThruRoutes or next(v) ~= nil and #v == 0 then return nil end
		local out = {}
		for i, r in ipairs(v) do
			if type(r) ~= "table" or type(r.from) ~= "string" or type(r.to) ~= "string"
			   or r.from == "" or r.to == "" then
				return nil
			end
			out[i] = { from = r.from, to = r.to }
		end
		return out
	end,
	cc_map = function (v)		-- lua/midi.lua checks the names
		if type(v) ~= "table" then return nil end
		local out = {}
		for cc, t in pairs(v) do
			if not (whole(cc) and cc >= 0 and cc <= 119) then return nil end
			if type(t) == "string" and t ~= "" then
				out[cc] = t
			elseif cc >= 1 and button(t, true) then	-- (CC 0: no button)
				out[cc] = copy(t)
			else
				return nil
			end
		end
		return out
	end,
	route = function (v)		-- fx.route checks the names
		if type(v) ~= "table" or #v > M.MaxRouteSteps then return nil end
		local out = {}
		for i, step in ipairs(v) do
			if type(step) ~= "table" or type(step.effect) ~= "string"
			   or type(step.from) ~= "string" or type(step.to) ~= "string" then
				return nil
			end
			out[i] = { effect = step.effect, from = step.from, to = step.to }
		end
		return out
	end,
	buttons = function (v) return list_of(v, button) end,
	encoders = function (v)
		return type(v) == "table" and #v <= M.MaxEncoders and list_of(v, encoder) or nil
	end,
	modules = function (v)
		if type(v) ~= "table" then return nil end
		for k, t in pairs(v) do
			if type(k) ~= "string" or type(t) ~= "table" then return nil end
		end
		return v
	end,
}

-- A value for a message (a table's address would change every run)
local function describe(v)
	if type(v) == "string" then return ("%q"):format(v) end
	if type(v) == "table" or type(v) == "function" then return "a " .. type(v) end
	return tostring(v)
end

-- What a row's values may be, for a warning
local function expect(s)
	local kind = s[2]
	if kind == "number" or kind == "real" then
		return ("a %s from %s%s"):format(kind == "number" and "whole number" or "number",
			tostring(s.min), s.max and " to " .. tostring(s.max) or "")
	elseif kind == "choice" then
		local names = {}
		for i, c in ipairs(s.choices) do names[i] = tostring(c) end
		return "one of " .. table.concat(names, ", ")
	elseif kind == "channel" then
		return "1-16, " .. table.concat(s.channels or { "\"omni\"", "\"off\"" }, " or ")
	end
	return ({
		bool = "true or false", string = "a string", pin = "a GPIO pin, 1-53",
		i2c = "an I2C address, 0x03-0x77", ip = "an IP address (\"a.b.c.d\")",
		thru = ("a list (%d at most) of { from = , to = }"):format(M.ThruRoutes),
		cc_map = "{ [CC] = \"setting\", \"tgN.setting\", \"action:NAME\" or { click = \"action\", ... }, ... } (CC 0-119)",
		route = ("a list (%d at most) of { effect = , from = , to = }"):format(M.MaxRouteSteps),
		buttons = "a list of { pin = ..., click, double_click, long_press, hold = \"action\" [, hold_time = ms] }",
		encoders = ("a list (%d at most) of { clock = pin, data = pin, turn = \"action\" [, switch = pin, press_turn, click, double_click, long_press, hold = \"action\", hold_time = ms, resolution] }"):format(M.MaxEncoders),
		modules = "{ module = { Name = value, ... }, ... }",
	})[kind]
end

---------------------------------------------------------------------------
-- The file

-- An empty table for each section and group, and a copy of each default
-- that is a table (so that midi.cc[21] = "resonance" changes one entry):
-- the file's globals
local function new_env()
	local env = {}
	for _, s in ipairs(M.schema) do
		local t = env
		for part in s[1]:gmatch("([%w_]+)%.") do
			t[part] = t[part] or {}
			t = t[part]
		end
		if type(s[3]) == "table" then t[s[1]:match("([%w_]+)$")] = copy(s[3]) end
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
local function set(root, path, value)
	local t = root
	for part in path:gmatch("([%w_]+)%.") do
		t[part] = t[part] or {}
		t = t[part]
	end
	t[path:match("([%w_]+)$")] = value
end

-- Above ManyTGs TGs the default polyphony is at most ManyTGsNotes: a Pi 4
-- plays 32 TGs of 24 notes in 73% of the time an audio chunk lasts (32 of
-- 32: 94%, too close; tests/hw/load.sh)
M.ManyTGs = 16
M.ManyTGsNotes = 24

-- Each display's size in characters when display.columns or .rows is nil:
-- [type] = function(settings) -> { columns, rows }
M.DisplaySizes = {
	none = function () return { 16, 2 } end,
	hd44780 = function () return { 16, 2 } end,
	ssd1306 = function (c)		-- (a 6x8 font, double height)
		return { math.min(20, math.floor(c.ssd1306.width / 6)), math.floor(c.ssd1306.height / 16) }
	end,
	st7789 = function (c)		-- (an 8x16 font, doubled unless small_font)
		local s = c.st7789
		local width = (s.rotation == 90 or s.rotation == 270) and s.height or s.width
		return { math.min(40, math.floor(width / (s.small_font and 8 or 16))), 2 }
	end,
}

-- The platform when none was given (tests on the host): a Pi 1's
local Pi1 = { MinToneGenerators = 1, AllToneGenerators = 1, DefToneGenerators = 1,
	      MaxNotes = 8, DefaultNotes = 8, MultiCore = false }

M.BoardDir = "SD:/boards/"

-- The settings of board preset name (a settings file), or nil
local function board_settings(name, platform, warnings)
	if type(name) ~= "string" then return nil end	-- (the row's check warns)
	if not name:match("^[%w_%-]+$") then
		warnings[#warnings + 1] = ("board: %q is not a board's name"):format(name)
		return nil
	end
	local path = M.BoardDir .. name .. ".lua"
	local root, err = run(path, platform)
	if not root then
		warnings[#warnings + 1] = ("board: %s %s"):format(path, err and "cannot be used: " .. err or "is not there")
		return nil
	end
	for _, p in ipairs(unknown(root, known_paths())) do
		if p ~= "board" then warnings[#warnings + 1] = ("%s: %s: not a setting"):format(path, p) end
	end
	return root
end

local function resolve(root, platform, warnings)
	root = root or {}
	platform = platform or Pi1
	for _, k in ipairs(Limits) do M[k] = platform[k] or M[k] end
	local board = board_settings(root.board, platform, warnings)
	local c = {}
	for _, s in ipairs(M.schema) do
		local path, kind, default = s[1], s[2], s[3]
		local v = lookup(root, path)
		-- (a table default the file left as it was: not given)
		if type(default) == "table" and same(v, default) then v = nil end
		if v == nil and board and path ~= "board" then v = lookup(board, path) end
		local value, kept = nil, false
		if v ~= nil then
			value, kept = check[kind](v, s)
			if value == nil then
				warnings[#warnings + 1] = ("%s: %s is not %s"):format(path, describe(v), expect(s))
			elseif kept then
				warnings[#warnings + 1] = ("%s: %s is not %s: %s"):format(path, describe(v), expect(s), describe(value))
			end
		end
		if value == nil then value = copy(default) end
		set(c, path, value)
	end

	-- Number of tone generators (any from the platform's least to its
	-- most) and polyphony (fewer notes by default above M.ManyTGs)
	local engine, sound = c.engine, c.sound
	local tgs = engine.tone_generators
	local least, most = platform.MinToneGenerators, platform.AllToneGenerators
	if tgs ~= nil and (tgs < least or tgs > most) then
		warnings[#warnings + 1] = (least == most and "engine.tone_generators: %d is not %d"
			or "engine.tone_generators: %d is not %d to %d"):format(tgs, least, most)
		tgs = nil
	end
	engine.tone_generators = tgs or platform.DefToneGenerators
	if engine.polyphony ~= nil and engine.polyphony > platform.MaxNotes then
		warnings[#warnings + 1] = ("engine.polyphony: %d is more than %d"):format(engine.polyphony, platform.MaxNotes)
		engine.polyphony = nil
	end
	local notes = platform.DefaultNotes
	if engine.tone_generators > M.ManyTGs then notes = math.min(notes, M.ManyTGsNotes) end
	engine.polyphony = engine.polyphony or notes

	-- Audio chunk size defaults depend on the device and the core count
	if not sound.chunk_size then
		if sound.device == "hdmi" then
			sound.chunk_size = 384 * 6
		elseif platform.MultiCore then
			sound.chunk_size = sound.quad_dac_8chan and 1024 or 256	-- 128 per channel
		else
			sound.chunk_size = 1024
		end
	end

	-- The display's size, and the SPI bus an ST7789 is on
	local display = c.display
	local size = M.DisplaySizes[display.type](c)
	display.columns = display.columns or size[1]
	display.rows = display.rows or size[2]
	if display.type == "st7789" and c.spi.bus == nil then c.spi.bus = 0 end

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

-- An audio chunk of resolved settings cfg: its frames (samples per
-- channel), and the us it plays for: the time to render it in
function M.audio_chunk(cfg)
	local s = cfg.sound
	local frames = s.chunk_size / (s.quad_dac_8chan and 8 or 2)
	return frames, frames * 1e6 / s.sample_rate
end

-- Loads a settings file. Returns the resolved settings, and an error
-- message or nil. Warnings are logged, and kept in M.warnings.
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
		M.loaded = copy(c)	-- as the file gave it (M.changes)
	end
	return c, err
end

---------------------------------------------------------------------------
-- Changing settings while running
--
--   config.set(path, value)   checks value as the file's would be, and puts
--                             it in config.current. Returns "live" if it
--                             applies at once, "reboot" if it applies from
--                             the next boot (C++ and the hardware read it
--                             then: the sound device, the TG count, the
--                             displays, pins...); nil and an error if it is
--                             not valid. value nil: back to the file's.
--   config.get(path)          the value in config.current
--   config.default(path)      the default the schema gives (a copy)
--   config.changes()          { [path] = value } of the settings set since
--                             the file was read (checkpoint.lua keeps them)
--   config.on_change(paths, fn)   fn(cfg, path) applies the settings that
--                             start with one of paths ("midi.thru",
--                             "reverb"): the modules register what they can
--                             apply live
--
-- A change is not written to the settings file.

local by_path
local function schema_row(path)
	if not by_path then
		by_path = {}
		for _, s in ipairs(M.schema) do by_path[s[1]] = s end
	end
	return by_path[path]
end

local handlers = {}		-- { paths, fn }

function M.on_change(paths, fn)
	if type(paths) == "string" then paths = { paths } end
	handlers[#handlers + 1] = { paths, fn }
end

local function handler_of(path)
	for _, h in ipairs(handlers) do
		for _, p in ipairs(h[1]) do
			if path == p or path:sub(1, #p + 1) == p .. "." then return h[2] end
		end
	end
end

function M.get(path)
	return lookup(M.current or {}, path)
end

-- A setting's default (a copy), as the schema has it
function M.default(path)
	local s = schema_row(path)
	return s and copy(s[3])
end

function M.set(path, value)
	local s = schema_row(path)
	if not s then return nil, ("%s: not a setting"):format(tostring(path)) end
	if not M.current then return nil, "no settings loaded" end
	local v
	if value == nil then
		v = copy(lookup(M.loaded or {}, path))
	else
		v = check[s[2]](value, s)
		if v == nil then
			return nil, ("%s: %s is not %s"):format(path, describe(value), expect(s))
		end
	end
	set(M.current, path, v)
	if path:match("^controls%.") then
		local warnings = {}
		controls_pins(M.current, warnings)
		for _, w in ipairs(warnings) do print("config: " .. w) end
	end
	local fn = handler_of(path)
	if not fn then return "reboot" end
	fn(M.current, path)
	return "live"
end

function M.changes()
	local out = {}
	if not (M.current and M.loaded) then return out end
	for _, s in ipairs(M.schema) do
		local now = lookup(M.current, s[1])
		if not same(now, lookup(M.loaded, s[1])) then out[s[1]] = copy(now) end
	end
	return out
end

-- The resolved settings of a table (as a settings file gives it), for tests
-- and scripts: M.resolve(root[, platform]) -> settings, warnings
function M.resolve(root, platform)
	local warnings = {}
	return resolve(root, platform or M.platform, warnings), warnings
end

return M
