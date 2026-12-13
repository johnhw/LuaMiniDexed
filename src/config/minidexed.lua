-- minidexed.lua: MiniDexed's settings
--
-- Lua: each section below is a table, and a setting left out has its
-- default (see src/lua/config.lua). A file may set only what it changes:
--   sound = { device = "i2s" }
--   hd44780.enabled = false
-- and may use platform (MultiCore, AllToneGenerators, ...):
--   if platform.MultiCore then engine.tone_generators = 16 end
-- tools/ini2lua.py converts the minidexed.ini of older versions.

-- Sound output
sound = {
	compressor = nil,          -- on or off whatever the performances say (off helps a Pi 2 with many TGs); none: each performance's
	device = "pwm",            -- pwm (headphone jack), i2s (DAC), hdmi or null
	sample_rate = 48000,
	chunk_size = nil,          -- samples per audio buffer; default: 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1
	dac_i2c_address = 0,       -- 0: find it
	channels_swapped = false,
	quad_dac_8chan = false,    -- eight channels, one per TG
	master_volume = 27,        -- 0-127; the gain is its square: 27 is -27 dB, 64 -12 dB, 127 full
	effects_route = nil,       -- the effects' order, each from one bus (main, reverb, delay) to another, e.g. { { "chorus", "main", "main" }, { "delay", "delay", "main" }, { "reverb", "reverb", "main" }, { "eq", "main", "main" } }; none: that one
}

-- Synthesizer
engine = {
	type = "msfa",          -- msfa (modern), mki (Mark I) or opl
	tone_generators = nil,  -- 8 to 32 on a Pi 4 or 5 (8 on a Pi 2 or 3, 1 on a Pi 1); default: 8
	polyphony = nil,        -- notes per TG, up to 32 (16 on a Pi 2 or 3, 8 on a Pi 1); default: the most, but 24 above 16 TGs
	cpu_guard = true,       -- while the CPU is slowed (too hot, supply too low), half the notes per TG (fewer still if that is not enough), so the sound does not break up
}

-- Reverb: the type, what both types take (0-1), and Dattorro's own; each performance may override any effect setting
reverb = {
	type = "plate",             -- plate, or dattorro (Jon Dattorro's, from his 1997 paper)
	size = 0.7,                 -- 0-1, each of the reverb's settings (both types take them)
	high_damp = 0.5,
	low_damp = 0.5,             -- the plate only
	low_pass = 0.3,
	diffusion = 0.65,
	level = 1,                  -- the tail's level (0: off)
	enabled = true,             -- false: out of the route (the TGs' reverb sends go nowhere)
	dattorro = {
		predelay = 0,               -- ms before the tail starts, 0-500
		size = 1.0,                 -- scales every delay, 0.25-2 (1: the paper's)
		modulation = 1.0,           -- the depth of the tail's chorus, 0-4 (1: the paper's)
		modulation_rate = 1.0,      -- Hz, 0-10
		input_diffusion_1 = 0.75,   -- 0-0.9
		input_diffusion_2 = 0.625,  -- 0-0.9
	},
}

-- Feedback delay: fed from each TG's delay send, each echo darker than the last; level 0 is off
delay = {
	time_left = 375,   -- ms, 1-2000
	time_right = 500,  -- ms, 1-2000
	feedback = 0.5,    -- each echo's gain from the last, 0-0.95
	tone = 10000,      -- Hz, the low pass on each echo, 100-20000 (20000: none)
	ping_pong = 0,     -- 0-1: 1 bounces the echoes between left and right
	level = 0,         -- the echoes' level, 0-1 (0: off)
	reverb_send = 0,   -- how much of the echoes go on into the reverb, 0-1
	enabled = true,
}

-- Chorus: three swept voices, left, centre and right, added to the TGs' mix; level 0 is off
chorus = {
	rate = 0.6,      -- Hz, the sweep, 0.05-5
	depth = 2,       -- ms, each voice's sweep either side of the delay, 0-5
	delay = 12,      -- ms, the voices' centre, 5-30
	level = 0,       -- the voices' level, 0-1 (0: off; 1: as loud as the dry)
	enabled = true,
}

-- Equalizer on the whole mix, after the effects: a low shelf, three peaks, a high shelf; a band at 0 dB is off, and all at 0 dB take the EQ out of the path
eq = {
	low_freq = 100,    -- Hz, the low shelf's midpoint (half its gain), 20-20000
	low_gain = 0,      -- dB, -18 to 18 (0: off)
	mid1_freq = 400,   -- Hz, peak 1's centre, 20-20000
	mid1_gain = 0,     -- dB, -18 to 18 (0: off)
	mid1_q = 1,        -- 0.1-10: higher is narrower (1: about 1.4 octaves)
	mid2_freq = 1500,  -- Hz, peak 2's centre, 20-20000
	mid2_gain = 0,     -- dB, -18 to 18 (0: off)
	mid2_q = 1,        -- 0.1-10: higher is narrower (1: about 1.4 octaves)
	mid3_freq = 5000,  -- Hz, peak 3's centre, 20-20000
	mid3_gain = 0,     -- dB, -18 to 18 (0: off)
	mid3_q = 1,        -- 0.1-10: higher is narrower (1: about 1.4 octaves)
	high_freq = 8000,  -- Hz, the high shelf's midpoint (half its gain), 20-20000
	high_gain = 0,     -- dB, -18 to 18 (0: off)
	enabled = true,
}

-- MIDI
midi = {
	baud_rate = 31250,
	thru = nil,                          -- e.g. { from = "umidi1", to = "ttyS1" }
	thru2 = nil,                         -- a second thru route
	thru_ignore_clock = false,
	thru_ignore_active_sensing = false,
	program_change = true,               -- false: ignore program changes
	expand_pc_across_banks = true,       -- program changes 0-127 select from four banks (else 0-31 only)
	ignore_all_notes_off = false,
	auto_voice_dump_on_pc = false,
	headerless_sysex_voices = false,
	system_cc_volume = 0,
	system_cc_pan = 0,
	system_cc_detune = 0,
	global_expression = 0,
	program_out = nil,                   -- a device (e.g. "ttyS1") that voice changes made in the menus go out of, as bank select and program change; none: not sent
}

-- Performances
performance = {
	select_channel = 0,      -- program changes on this channel (1-16, 17: any) select performances; 0: they select voices
	select_to_load = false,  -- the menu loads a performance only when it is selected
	fade_ms = 20,            -- ms the output fades out before a performance loads (the notes stop) and in after; 0: no fade, the notes go on
}

-- Display size (characters)
display = {
	columns = 16,            -- 20 for a 128-pixel SSD1306, 15 for a 240-pixel ST7789
	rows = 2,                -- 4 for a 128x64 SSD1306
	midi_activity = false,   -- the last column of line 1 flashes * for a note, ~ for a CC
	show_midi_edits = true,  -- a voice parameter changed by SysEx (an editor) is shown for a moment
}

-- HD44780 character LCD
hd44780 = {
	enabled = true,
	i2c_address = 0,          -- 0: on GPIO pins; an I2C backpack is often 0x27
	pin_enable = 17,
	pin_register_select = 4,
	pin_read_write = 0,       -- 0: not connected
	pin_data4 = 22,
	pin_data5 = 23,
	pin_data6 = 24,
	pin_data7 = 25,
}

-- SSD1306 OLED
ssd1306 = {
	i2c_address = 0,  -- 0: none; often 0x3C
	width = 128,
	height = 32,
	rotate = false,
	mirror = false,
}

-- SPI bus (for the ST7789)
spi = {
	bus = 255,          -- 0 for any Pi (GPIO 10, 11, 8, 7); 255: none
	mode = 0,
	clock_khz = 15000,
}

-- ST7789 colour display
st7789 = {
	enabled = false,
	data = 0,            -- GPIO pin
	select = 0,          -- 0 or 1: CE0 or CE1
	reset = 0,           -- GPIO pin, 0: none
	backlight = 0,       -- GPIO pin, 0: none
	width = 240,
	height = 240,
	rotation = 0,        -- 0, 90, 180 or 270
	small_font = false,
}

-- Controls: buttons and rotary encoders whose triggers (click, double_click, long_press, hold, turn, press_turn) run actions (lua/actions.lua: select, menu, mute, volume_up, tune_down:5, ...)
controls = {
	double_click = 400,  -- ms
	long_press = 400,    -- ms
	midi_channel = 17,   -- the MIDI buttons' channel: 0 off, 1-16, 17 any
	midi_notes = false,  -- MIDI buttons are notes (note on is pressed), not CCs
	-- rotary encoders (8 at most): each detent runs the turn action with +1 or -1 steps, or press_turn while the switch is held; the switch is a button. resolution: full (default), half or quarter
	encoders = {
		{ clock = 10, data = 9, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", double_click = "home", long_press = "back", hold = "reboot", hold_time = 120000 },
	},
	buttons = {},        -- GPIO buttons, e.g. { pin = 5, click = "mute", long_press = "tune_reset" }; hold (with hold_time, ms) fires once when held that long
	-- MIDI buttons: a CC (or note) number on midi_channel each
	midi_buttons = {
		{ cc = 46, click = "down" },
		{ cc = 47, click = "up" },
		{ cc = 48, click = "back" },
		{ cc = 49, click = "select" },
		{ cc = 50, click = "home" },
		{ cc = 51, click = "program_up" },
		{ cc = 52, click = "program_down" },
		{ cc = 53, click = "bank_up" },
		{ cc = 54, click = "bank_down" },
		{ cc = 55, click = "tg_up" },
		{ cc = 56, click = "tg_down" },
	},
}

-- Network
network = {
	enabled = false,
	type = "wlan",           -- wlan or ethernet
	hostname = "MiniDexed",
	dhcp = true,             -- false: the addresses below
	ip_address = nil,
	subnet_mask = nil,
	default_gateway = nil,
	dns_server = nil,
	ftp = false,
	syslog = false,
	syslog_server = nil,
	udp_midi = false,        -- MIDI over UDP, port 1999
	udp_midi_address = nil,  -- where it sends; default: broadcast, 0.0.0.0: does not send
}

-- USB
usb = {
	gadget = false,  -- the Pi is a USB MIDI device
	gadget_pin = 0,  -- GPIO pin that, held low, chooses gadget mode; 0: none
}

-- Lua scripts and the watchdog
lua = {
	scripts = true,           -- load SD:/lua/scripts/*.lua at boot
	script_sysex = true,      -- accept scripts over MIDI SysEx (tools/lua-sysex.py)
	restore_modules = false,  -- at boot, write the built-in modules missing from SD:/lua/ there (files that are there are kept)
	late_note = 100,          -- ms a note on may wait while Lua is busy; later, it is skipped; 0: never
	watchdog_stop = 1000,     -- ms before the Lua code is stopped; 0: never
	watchdog_reboot = 0,      -- s before the system reboots; 0: never
	watchdog_hardware = 15,   -- s the main loop may stop (a hang outside Lua) before the Pi restarts; 0: off; at most 15
	memory_limit = 0,         -- MB Lua may use (past it, a script gets "not enough memory"); 0: all but 64 MB of the heap
}

-- Reset button: held, it resets the system in safe mode
reset_button = {
	pin = 0,      -- GPIO pin, to ground; 0: none
	hold = 3000,  -- ms
}

-- MIDI LED: flashes when a MIDI message comes in (not clock or active sensing)
midi_led = {
	pin = 0,             -- GPIO pin; 0: none
	flash = 30,          -- ms it stays lit after a message
	active_low = false,  -- lit when the pin is low
}

-- Fault LED: lit a while after a Lua error, blinking in safe mode, lit while Lua is stopped
fault_led = {
	pin = 0,             -- GPIO pin; 0: none. Read at boot
	hold = 2000,         -- ms it stays lit after a Lua error; 0: until a reset
	active_low = false,  -- lit when the pin is low
}

-- Microtuning (lua/tuning.lua): a Scala scale and keyboard mapping, every TG
tuning = {
	scale = nil,   -- a Scala scale, e.g. "SD:/tuning/werckmeister3.scl"; none: equal temperament
	keymap = nil,  -- its Scala keyboard mapping (.kbm); none: note 60 is the first degree, A4 (69) 440 Hz
	offset = 0,    -- cents, -2400..2400: moves every TG (master tune)
}

-- Debugging
debug = {
	log = "debug",      -- off, error, warning, notice or debug: the log lines written (off: none, C++'s neither)
	midi_dump = false,
	profile = false,
	demo = false,       -- at boot, play a C major scale until the first note on arrives
	demo_step = 500,    -- ms a note of the demo lasts
	demo_channel = 1,   -- MIDI channel 1..16 the demo plays on (as if received there)
}
