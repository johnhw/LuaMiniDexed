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
	device = "pwm",            -- pwm (headphone jack), i2s (DAC), hdmi or null
	sample_rate = 48000,
	chunk_size = nil,          -- samples per audio buffer; default: 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1
	dac_i2c_address = 0,       -- 0: find it
	channels_swapped = false,
	quad_dac_8chan = false,    -- eight channels, one per TG
	master_volume = 64,        -- 0-127
}

-- Synthesizer
engine = {
	type = "msfa",          -- msfa (modern), mki (Mark I) or opl
	tone_generators = nil,  -- 8, or 16 on a Pi 4 or 5; default: the most the Pi can play
	polyphony = nil,        -- notes per TG; default: the most the Pi can play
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
}

-- Performances
performance = {
	select_channel = 0,      -- program changes on this channel (1-16, 17: any) select performances; 0: they select voices
	select_to_load = false,  -- the menu loads a performance only when it is selected
}

-- Display size (characters)
display = {
	columns = 16,  -- 20 for a 128-pixel SSD1306, 15 for a 240-pixel ST7789
	rows = 2,      -- 4 for a 128x64 SSD1306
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

-- GPIO buttons: GPIO pin (0: none) and action (click, doubleclick, longpress)
buttons = {
	prev = { pin = 0, action = "" },
	next = { pin = 0, action = "" },
	back = { pin = 11, action = "longpress" },
	select = { pin = 11, action = "click" },
	home = { pin = 11, action = "doubleclick" },
	shortcut = { pin = 11 },                      -- held with the encoder: shortcuts
	pgm_up = { pin = 0, action = "" },
	pgm_down = { pin = 0, action = "" },
	bank_up = { pin = 0, action = "" },
	bank_down = { pin = 0, action = "" },
	tg_up = { pin = 0, action = "" },
	tg_down = { pin = 0, action = "" },
	double_click_timeout = 400,                   -- ms
	long_press_timeout = 400,                     -- ms
}

-- MIDI buttons: a CC (or note) number per button, 0: none
midi_buttons = {
	channel = 17,    -- 0: off, 1-16, 17: any
	notes = false,   -- true: note numbers (note on is pressed), not CCs
	prev = 46,
	next = 47,
	back = 48,
	select = 49,
	home = 50,
	pgm_up = 51,
	pgm_down = 52,
	bank_up = 53,
	bank_down = 54,
	tg_up = 55,
	tg_down = 56,
}

-- KY-040 rotary encoder
encoder = {
	enabled = true,
	pin_clock = 10,
	pin_data = 9,
	resolution = "full",  -- full, half or quarter
	reboot_hold = 120,    -- seconds the switch is held to reboot, 0: never
}

-- Controls: buttons and rotary encoders that run actions (lua/actions.lua: mute, volume_up, tune_down:5, ...)
controls = {
	encoders = nil,  -- rotary encoders (8 at most): each detent runs the turn action with +1 or -1 steps; the switch pin is a button. E.g. { { clock = 17, data = 27, switch = 22, turn = "volume:4", click = "mute" } }; resolution: full (default), half or quarter
	buttons = nil,   -- GPIO (pin) or MIDI (cc, on midi_buttons.channel) buttons, e.g. { { pin = 5, click = "mute", long_press = "tune_reset" } }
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
	midi_dump = false,
	profile = false,
}
