-- configschema.lua: MiniDexed's settings (SD:/minidexed.lua) as data: the
-- sections and each setting's kind, default, range and comment.
-- lua/config.lua reads and checks the file by them; tools/export-schema.lua
-- writes them to tools/schema.json, from which tools/ini2lua.py writes
-- src/config/minidexed.lua and converts old ini files. Data, but for the
-- effects' rows: made from fxparams.lua (C++'s tables, generated),
-- after the engine's rows.
--
-- To add a setting, add a row to M.schema (and its name to CONFIG_FIELDS in
-- core/config.h if C++ reads it), then run tools/generate.lua, which makes
-- all that comes of it. An effect's parameter is a row beside the effect's
-- C++, text and all.

local cores = require "cores"
local fxparams = require "fxparams"
local signature = require "signature"
local tgpresets = require "tgpresets"
local bootmodes = require "bootmodes"

local M = {}

-- The TGs and the notes per TG when the settings leave them out, for each
-- Pi model (platform.Model): tone_generators, and the polyphony that
-- engine.tone_generators TGs get, polyphony for any count up to notes /
-- polyphony TGs, and notes / TGs (rounded down) for more. On a Pi 4, as
-- measured (tests/hw/load.sh, every effect on, every note struck at once):
-- the worst chunk of 32 TGs of 32 notes takes 48% of the time a chunk
-- lasts, of 64 of 24 72%, and of 64 of 32 90%: 1536 notes in all leaves
-- room (64 TGs: 24 notes each; 48 TGs: 32).
-- A Pi 5 is not measured yet: as a Pi 4. Any TG count up to
-- platform.AllToneGenerators and any polyphony up to platform.MaxNotes can
-- be set: these are only the defaults (engine.cpu_guard sheds notes if the
-- CPU slows).
M.ModelDefaults = {
  [1] = { tone_generators = 1, polyphony = 8, notes = 8 },
  [2] = { tone_generators = 8, polyphony = 16, notes = 128 },
  [3] = { tone_generators = 8, polyphony = 16, notes = 128 },
  [4] = { tone_generators = 32, polyphony = 32, notes = 1536 },
  [5] = { tone_generators = 32, polyphony = 32, notes = 1536 },
}

-- "32 on a Pi 4 or 5, 8 on a Pi 2 or 3, 1 on a Pi 1": text(defaults) for
-- each model, newest first, models alike together
local function by_model(text)
  local parts, last = {}, #M.ModelDefaults
  while last >= 1 do
    local t, first = text(M.ModelDefaults[last]), last
    while first > 1 and text(M.ModelDefaults[first - 1]) == t do first = first - 1 end
    local models = first == last and tostring(last)
      or first == last - 1 and ("%d or %d"):format(first, last) or ("%d to %d"):format(first, last)
    parts[#parts + 1] = ("%s on a Pi %s"):format(t, models)
    last = first - 1
  end
  return table.concat(parts, ", ")
end

-- The defaults for the platform (a model with none: the nearest older one)
function M.model_defaults(platform)
  local model = platform.Model or 1
  while model > 1 and not M.ModelDefaults[model] do model = model - 1 end
  return M.ModelDefaults[model] or M.ModelDefaults[1]
end

-- The default notes per TG for tgs TGs on platform: the model's
-- polyphony, or fewer to keep the model's notes in all (oversampled N
-- times, a note costs nearly N, so a share of them)
function M.default_polyphony(platform, tgs, oversampling)
  local d = M.model_defaults(platform)
  local n = math.min(d.polyphony, math.floor(d.notes / math.max(tgs or 1, 1) / (oversampling or 1)))
  return math.max(1, math.min(n, platform.MaxNotes))
end

M.SampleRate = 48000            -- Hz: sound.sample_rate when nothing sets it
M.HdmiRates = { 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000 }       -- Hz: all that HDMI has
M.Pi5DacRates = { 22050, 32000, 44100, 48000, 88200, 96000, 176400, 192000 }       -- Hz: a Pi 5's I2S (Circle's gpioclock-rp1.cpp)
M.HdmiChunkUnit = 384           -- samples (all channels): HDMI's chunk is a multiple (Circle's assert)
M.HdmiChunks = 6                -- HDMI's default chunk, in those units
-- The sound output's channels, as C++ has them (CMiniDexed): stereo; the quad DAC's eight; and mono on
-- a Pi with one core
function M.channels(platform, quad) return not platform.MultiCore and 1 or quad and 8 or 2 end
M.MostChunk = 4096              -- samples: two chunks, the device's queue, are a second at most (Circle's assert)

local function nearest(list, v)
  local best = list[1]
  for _, x in ipairs(list) do if math.abs(x - v) < math.abs(best - v) then best = x end end
  return best
end

-- The sections, in the order of src/config/minidexed.lua: { name, comment }
M.sections = {
  { "board", "Hardware preset: SD:/boards/NAME.lua sets what the board fixes (sound device, display, controls); a setting in this file replaces the board's (false takes a pin or an address of it away)" },
  { "unit", "This Pi: its name" },
  { "boot", "The boot's mode: whether anything may write to the SD card, and what is left out so that it cannot disturb a performance (docs/configuring.md, Read-only, iron and lockdown, says how to get back)" },
  { "sound", "Sound output" },
  { "engine", "Synthesizer" },
  { "synth", "The voices' parameters: what the menus call them, how far they go, what a new voice starts with (docs/configuring.md, The voice's parameters)" },
  { "reverb", "Reverb: the type, what both types take (0-1), and Dattorro's own; each performance may override any effect setting" },
  { "delay", "Feedback delay: fed from each TG's delay send, each echo darker than the last; level 0 is off" },
  { "chorus", "Chorus: three swept voices, left, centre and right, added to the TGs' mix; level 0 is off" },
  { "eq", "Equalizer on the whole mix, after the effects: a low shelf, three peaks, a high shelf; a band at 0 dB is off, and all at 0 dB take the EQ out of the path" },
  { "stereo", "The stereo field of the whole mix, after the EQ: its width and its position; at width 1 and position 0 (the default) it is out of the path" },
  { "compressor", "Compressor on the whole mix, last (before sound.master_volume): the TGs' compressor's settings (each TG has its own, compressor in its performance settings), the channels linked; off until enabled" },
  { "drive", "Overdrive on the whole mix, first (before the chorus, the reverb, the EQ and the compressor): each TG's overdrive, on the TGs' mix; at 0 dB (the default) it is out of the path" },
  { "phaser", "Phaser or flanger on the whole mix, after the drive: notches swept up and down, the right channel's ahead of the left's; mix 0 (the default) is off" },
  { "midi", "MIDI" },
  { "tempo", "Tempo: the beat that scripts time arpeggios, sequences and LFOs by; a performance may set its own bpm" },
  { "performance", "Performances" },
  { "record", "Recording: the output kept in memory as it plays, saved as a WAV file when it stops (the sound waits while it is written: about 2 s a minute of stereo, half that as 16-bit); the actions record_toggle, record_save and record_abort, and the Record menu" },
  { "display", "Display: which one, its size in characters, what it shows; its own settings are in the section of its type" },
  { "screen", "HDMI screen: panes of the log and of scripts' text, at a fixed frame rate (lua/screen.lua)" },
  { "hd44780", "HD44780 character LCD (display.type = \"hd44780\"): on GPIO pins, or on an I2C backpack" },
  { "ssd1306", "SSD1306 OLED on I2C (display.type = \"ssd1306\")" },
  { "spi", "SPI bus (for the ST7789)" },
  { "st7789", "ST7789 colour display on SPI (display.type = \"st7789\")" },
  { "controls", "Controls: buttons and rotary encoders whose triggers (click, double_click, long_press, hold, turn, press_turn) run actions (docs/configuring.md, Controls: select, menu, mute, volume_up, tune_down:5, ...), or a list of them in order ({ \"perf:2\", \"set:reverb.level=0.6\" })" },
  { "network", "Network" },
  { "bluetooth", "Bluetooth" },
  { "usb", "USB" },
  { "gamepad", "USB game controllers (lua/gamepad.lua): the D-pad, A and B work the menus, Start is panic, X plays a chord, the left stick bends; each can be bound to an action, notes or a CC" },
  { "lua", "Lua scripts and the watchdog" },
  { "reset_button", "Reset button: held, it resets the system in safe mode; held on while the SD card is read-only (boot.mode), it reboots so that it can be written" },
  { "midi_led", "MIDI LED: flashes when a MIDI message comes in (not clock or active sensing)" },
  { "fault_led", "Fault LED: lit a while after a Lua error, blinking in safe mode, lit while Lua is stopped" },
  { "tuning", "Microtuning: a Scala scale and keyboard mapping, every TG" },
  { "debug", "Debugging" },
  { "modules", "Module constants (the M.Name fields at the top of each module: lua-modules/ in the release), set before the start" },
}

-- The settings: { path, kind, default, comment, min = , max = , values =,
-- choices =, channels =, max_length =, off_below =, strict =, live =, and what
-- depends on others: fix =, init =, unless =, needs =, without =, safe = }
--   path:    where it is in the file and the resolved table (section.name)
--   kind:    "number" (whole), "real" (decimals allowed): from min to max
--              (a value out of range is kept to it, with a warning);
--            "bool"; "string"; "choice" (one of choices, any case);
--            "pin" (a GPIO pin of the header, 1-27); "i2c" (an I2C address, 0x03-0x77);
--            "channel" (a MIDI channel: 1-16, "omni" or "off"; the
--              channels choices those it may be); "ip" (a string
--              "a.b.c.d" or { a, b, c, d }); "cc_map" (midi.cc); "nrpn_map" (midi.nrpn); "control_map" (midi.controls);
--            "thru", "route", "buttons", "encoders", "panes" (the lists
--              below); "pad_bindings" (gamepad.bindings);
--            "modules" (module constants); "core_params" (synth.params)
--   default: nil means none (no pin, no address: the hardware is not
--            there) or, where the comment says, one the platform decides;
--            a table is copied for each load
--   comment: what it is, for src/config/minidexed.lua (which
--            tools/ini2lua.py writes from these rows, ranges and all)
--   needs:   what a boot's mode must have (bootmodes.lua) for it; in one that has not that it is held at
--            without (nil: false, for a pin none), whatever the file and the board say
--   safe:    false in a safe boot from this level on: 1, what may have changed since the settings were
--            good; 2, what could have taken the boot down (config.lua)
--   values:  the only numbers it may be, of those from min to max
--   max_length: a string's longest (a longer one is cut, with a warning;
--            network.hostname: DHCP's limit)
--   off_below: 0 is off, and a number under this one is that (with a warning)
--   strict:  a value out of range in a file is not valid, rather than kept to it
--   What depends on the Pi or on other settings. Each function is given the settings (c), each value
--   checked by itself, and the platform (config.lua says what is in it); M.First has the few that
--   are settled before the rest, which go in the rows' order: one may look only at those before it.
--   fix:     function(v, c, platform, whose) -> the value to use in place of v (nil: as if none was
--            given), and what to say of it, or nil. whose[path]: the layer a value came from
--   init:    function(c, platform) -> the value where there is none
--   unless:  function(c, platform) -> why the setting is off (false, or its default), or nil or
--            false; said if it was asked for
--   live:    true for a setting read each time it is used, so config.set
--            changes it at once with no module's on_change to apply it
--
-- record.target's places; any other is a drive's name
M.RecordPlaces = { "auto", "SD:", "USB:", "USB2:", "USB3:" }

-- The controls' default: the menu encoder (a KY-040) with its switch
local MENU_ENCODERS = {
  { clock = 10, data = 9, turn = "menu", switch = 11, press_turn = "menu_press",
    click = "select", double_click = "home", long_press = "back",
    hold = "reboot", hold_time = 120000 },
}
-- What a controller file's names do (controllers.lua)
local CONTROLS = {}
for n = 1, 8 do CONTROLS["knob" .. n], CONTROLS["fader" .. n] = "macro" .. n, ("tg%d.volume"):format(n) end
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
  [65] = "portamento.switch", [66] = "sostenuto", [69] = "hold", [91] = "reverb_send", [94] = "detune",
}
for cc, what in pairs(cores.CC) do CC_MAP[cc] = what end        -- (the synths': as it comes, each TG's own)
local NONE = {}
local HOSTNAME = "MiniDexed"

-- The GPIO pins the hardware the settings use takes: [kind] = pins
M.HardwarePins = {
  serial_midi = { 14, 15 },
  i2s = { 18, 19, 20, 21 },     -- the I2S DAC
  i2s_quad = { 23, 25, 27 },    -- sound.quad_dac_8chan: its data lines 2 to 4 (Circle's i2ssoundbasedevice-rp1.cpp)
  i2c = { 2, 3 },                       -- the DAC's control, and I2C displays
  spi0 = { 7, 8, 10, 11 },      -- (not 9, MISO: spi_miso)
  spi3 = { 0, 2, 3, 24 },       -- a Pi 4's others (Circle's spimaster.cpp)
  spi4 = { 4, 6, 7, 25 },
  spi5 = { 12, 14, 15, 26 },
  spi6 = { 18, 20, 21, 27 },
  -- the buses' inputs. They give way: the ST7789 is only written, and a board may have
  -- something else there (Pirate Audio's takes it for D/C, a knob works there too)
  spi_miso = { [0] = 9, [3] = 1, [4] = 5, [5] = 13, [6] = 19 },
}

-- The displays: size(c) gives the { columns, rows } it has where display.columns and .rows are nil, most(c) the
-- most it can have (nil: those settings' ranges), i2c(c) whether it is on I2C: else it has
-- the pins that its section's settings name (M.display_pins)
M.Displays = {
  none = { size = function() return { 16, 2 } end },
  hd44780 = {
    size = function() return { 16, 2 } end,
    most = function() return { 40, 4 } end,
    i2c = function(c) return c.hd44780.i2c_address ~= nil end,
  },
  ssd1306 = {                   -- (a 6x8 font, double height)
    size = function(c)
      return { math.min(20, math.floor(c.ssd1306.width / 6)), math.floor(c.ssd1306.height / 16) }
    end,
    most = function(c) return { 20, math.floor(c.ssd1306.height / 16) } end,
    i2c = function() return true end,
  },
  st7789 = {                    -- (an 8x16 font, doubled unless small_font)
    size = function(c)
      local s = c.st7789
      local width = (s.rotation == 90 or s.rotation == 270) and s.height or s.width
      return { math.min(40, math.floor(width / (s.small_font and 8 or 16))), 2 }
    end,
    most = function(c)
      local s = c.st7789
      local height = (s.rotation == 90 or s.rotation == 270) and s.width or s.height
      return { M.Displays.st7789.size(c)[1], math.max(math.floor(height / (s.small_font and 16 or 32)), 1) }
    end,
  },
}

-- The pins the display of settings c takes, { { what, pins }, ... }
function M.display_pins(c)
  local kind, pins = c.display.type, {}
  local display = M.Displays[kind]
  if display.i2c and display.i2c(c) then return { { "I2C", M.HardwarePins.i2c } } end
  for _, s in ipairs(M.schema) do
    local name = s[2] == "pin" and s[1]:match("^" .. kind .. "%.(.+)$")
    if name then pins[#pins + 1] = c[kind][name] end
  end
  local out = pins[1] and { { "the " .. kind:upper(), pins } } or {}
  if c.display.segments and c.display.segments[1] then
    out[#out + 1] = { "I2C", M.HardwarePins.i2c }
  end
  return out
end

-- One of a display's columns (1) or rows (2): what it has, and at most
-- (more: Circle's HD44780 driver halted, at every boot, and an SSD1306's wrote rows over others)
local function shown(i)
  return function(c) return M.Displays[c.display.type].size(c)[i] end
end
local function at_most(i)
  return function(v, c)
    local display = M.Displays[c.display.type]
    local most = display.most and display.most(c)[i] or v
    if v <= most then return v end
    return most, ("%d, but this %s has at most %d (%d used)"):format(v, c.display.type, most, most)
  end
end

M.First = { "engine.tone_generators", "engine.oversampling", "engine.polyphony", "sound.quad_dac_8chan" }

-- (the effects' switches; what their other rows say is C++'s, with the row: fxparams.lua)
local Switch = { reverb = "false: out of the route (the TGs' reverb sends go nowhere)", compressor = "true: on (off by default)" }

M.schema = {
  { "board",                            "string", nil,          "e.g. \"pirate_audio\"; nil: none" },

  { "unit.name",                        "string", "",           "this Pi's name (letters, digits and -): recordings' folders, and the network's name always MiniDexed-NAME; empty: its animal (from its serial number), on the network only if another unit has the hostname", max_length = 30 },
  { "boot.mode",                        "choice", "normal",     "normal; readonly: nothing writes to the SD card, from power on to power off (USB drives can still be written); iron: that, and less that could go wrong on a stage: no FTP, no live reload, no scripts or performances over MIDI, and a USB device not seen soon after the boot is ignored; lockdown: only MIDI without SysEx (serial and USB), the buttons, encoders and LCD or OLED: no network, HDMI, scripts or other USB devices; headless-lockdown: MIDI in and sound out, and nothing else. To write to the card again: the console's reboot normal, for one boot; from the lockdowns also MIDI, and the reset button held at power on. Try it first: reboot lockdown 5 on the console is that mode for 5 minutes", choices = bootmodes.names() },
  { "boot.sdram",                       "bool",   false,        "true: the card's files are read into RAM after the start, and the SD card is not used any more: a save is lost at power off, unless sync (the console, an action, the SD Card menu, FTP's SITE SYNC) has written it to the card. Not kernels, firmware and recordings (sdram.lua's LeaveOut). With boot.mode readonly it can be saved to RAM but not synced; iron and the lockdowns always have it", needs = "sdcard", without = true, safe = 1 },
  { "boot.usb_settle",                  "number", 60,           "iron and the lockdowns: s after the USB starts in which its devices are found; those may be unplugged and come back, others are ignored", min = 5, max = 3600 },

  { "sound.compressor",                 "bool",   nil,          "nil: each TG's compressor as the performance has it; true or false: every TG's on or off (off helps a Pi 2 with many TGs)" },
  { "sound.device",                     "choice", "pwm",        "pwm (the headphone jack), i2s (a DAC board), hdmi (not on a Pi 5), or null (none: for a USB interface alone, or tests)", choices = { "pwm", "i2s", "hdmi", "null" },
    fix = function(v, _, platform)
      return v, v == "hdmi" and platform.Model == 5 and "a Pi 5 has no HDMI sound: silent" or nil
    end },
  { "sound.sample_rate",                        "number", nil,          "Hz; nil: engine.preset's, else 48000. HDMI has only 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400 and 192000 (the nearest is used), a DAC on a Pi 5 the same but for 24000", min = 22050, max = 192000,
    init = function() return M.SampleRate end,
    -- (another halted the kernel with HDMI, at each boot, and gave no sound with a Pi 5's I2S)
    fix = function(v, c, platform)
      local device = c.sound.device
      local rates = device == "hdmi" and M.HdmiRates or device == "i2s" and platform.Model == 5 and M.Pi5DacRates
      local best = rates and nearest(rates, v) or v
      if best == v then return v end
      return best, ("%s has no %s Hz: %d is used"):format(rates == M.HdmiRates and "HDMI" or "a Pi 5's I2S", tostring(v), best)
    end },
  { "sound.chunk_size",                 "number", nil,          "samples per audio buffer, all channels counted: smaller is less latency and more CPU; nil: engine.preset's, else 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1", min = 64, max = M.MostChunk,
    init = function(c, platform)
      if c.sound.device == "hdmi" then return M.HdmiChunkUnit * M.HdmiChunks end
      if not platform.MultiCore then return 1024 end
      return 128 * M.channels(platform, c.sound.quad_dac_8chan)
    end,
    -- Whole blocks a channel (a TG renders whole ones: the rest of the last was lost, its pitch was off
    -- and it clicked), and HDMI's unit (Circle's assert stops the kernel)
    fix = function(v, c, platform, whose)
      local hdmi, quad = c.sound.device == "hdmi", c.sound.quad_dac_8chan
      -- (a preset's is for stereo PWM or I2S: HDMI and the 8 channels keep theirs)
      if whose["sound.chunk_size"] == "preset" and (hdmi or quad) then return nil end
      local unit = hdmi and M.HdmiChunkUnit or platform.BlockFrames * M.channels(platform, quad)
      local size = math.min(math.max(math.floor(v / unit + 0.5), 1), math.floor(M.MostChunk / unit)) * unit
      if size == v then return v end
      return size, ("%d is not a multiple of %d: %d is used"):format(v, unit, size)
    end },
  { "sound.dac_i2c_address",            "i2c",    nil,          "the I2C address of a DAC that needs setting up over I2C (a PCM5122, say); nil: it is looked for" },
  { "sound.channels_swapped",           "bool",   false,        "left and right swapped" },
  { "sound.quad_dac_8chan",             "bool",   false,        "eight channels, one per TG (a Pi 5 only, with engine.tone_generators = 8 and the i2s device)",
    -- (only a Pi 5 has the lanes, and each of the 8 TGs goes to its own channel)
    unless = function(c, platform)
      return platform.Model ~= 5 and "only a Pi 5 has it: not used"
        or c.sound.device ~= "i2s" and "sound.device is not i2s: not used"
        or c.engine.tone_generators ~= 8 and "it needs 8 tone generators: not used"
    end },
  { "sound.also_hdmi",                  "bool",   nil,          "the sound to HDMI as well as to the device (pwm or i2s), resampled to HDMI's clock; the device's own sound is untouched (not on a Pi 5 or a single-core Pi: 1 or Zero; nor with quad_dac_8chan, nor at a sample rate HDMI has not); nil: when the screen is on",
    init = function(c) return c.screen.enabled end,
    unless = function(c, platform)
      local device, rate = c.sound.device, c.sound.sample_rate
      return (device == "hdmi" or device == "null") and ("the device is %s: not used"):format(device)
        or c.sound.quad_dac_8chan and "quad_dac_8chan has no stereo: not used"
        or platform.Model == 5 and "a Pi 5 has no HDMI sound: not used"
        or not platform.MultiCore and "this Pi has one core: not used"
        or nearest(M.HdmiRates, rate) ~= rate and ("HDMI has no %s Hz: not used"):format(tostring(rate))
    end, needs = "screen" },
  { "sound.also_usb",                   "bool",   false,        "experimental, tried on no hardware yet: the sound to a USB audio interface as well as to the device, resampled to its clock (a class-compliant one, on a Pi 4 or 5, at sound.sample_rate). For USB alone: sound.device = \"null\" with it",
    unless = function(c, platform)
      return platform.Model < 4 and "only a Pi 4 or 5 has it: not used"
        or c.sound.quad_dac_8chan and "quad_dac_8chan has no stereo: not used"
        or c.usb.gadget and "usb.gadget has the USB port: not used"
    end, needs = "usb_other", safe = 1 },
  { "sound.usb_transfer",               "number", 1,            "with sound.also_usb, ms of sound in a USB transfer, two of which wait: more if it clicks (the console's stats: errors, or it ran dry), at the price of latency", min = 1, max = 3 },
  { "sound.master_volume",              "number", 27,           "the volume that a new card starts with; from then on the Pi starts with the one it was left at (sound.start_limit), until this is changed. The gain is its square: 27 is -27 dB, 64 -12 dB, 127 full", min = 0, max = 127, strict = true },
  { "sound.start_limit",                "number", 64,           "the Pi starts with the volume that it was left at, but no louder than this (or than sound.master_volume, if that is more); 0: always with sound.master_volume", min = 0, max = 127, live = true },
  { "sound.effects_route",              "route",  nil,          "the effects' order, each from one bus (main, reverb, delay) to another, e.g. { { effect = \"chorus\", from = \"main\", to = \"main\" }, { effect = \"reverb\", from = \"reverb\", to = \"main\" } }; nil: the default route (docs/configuring.md, Effects)" },

  { "engine.type",                      "choice", "msfa",       "msfa (modern), mki (Mark I) or opl; mki and opl play the operator waves W1-W8 only, the others as a sine", choices = { "msfa", "mki", "opl" } },
  { "engine.preset",                    "string", nil,          "a TG preset (lua/tgpresets.lua): its TG count, sample rate, chunk size and maybe polyphony and oversampling, for each of them this file leaves out: \"" .. table.concat(tgpresets.names(), "\", \"") .. "\"; nil: none" },
  { "engine.tone_generators",           "number", nil,          "1 to 64 (1 on a Pi 1); nil: engine.preset's, else "
                                                                .. by_model(function(d) return d.tone_generators end), min = 1,
    init = function(_, platform)
      return math.min(M.model_defaults(platform).tone_generators, platform.AllToneGenerators)
    end,
    fix = function(v, _, platform)
      local most = platform.AllToneGenerators
      if v <= most then return v end
      return most, (most == 1 and "%s is not 1" or "%s is not 1 to %d: %d"):format(tostring(v), most, most)
    end },
  { "engine.polyphony",                 "number", nil,          "notes per TG, up to 64 (a performance can set a TG's own: polyphony); nil or 0: engine.preset's if it has one, else "
                                                                .. by_model(function(d)
                                                                  local most = math.floor(d.notes / d.polyphony)
                                                                  return most <= 1 and tostring(d.polyphony)
                                                                    or ("%d (%d / TGs above %d TGs)"):format(d.polyphony, d.notes, most)
                                                                end) .. "; fewer with engine.oversampling (32 TGs at 2: 24)", min = 0,
    init = function(c, platform)
      return M.default_polyphony(platform, c.engine.tone_generators, c.engine.oversampling)
    end,
    fix = function(v, _, platform)
      local most = platform.MaxNotes
      if v == 0 then return nil end
      if v <= most then return v end
      return most, ("%s is more than %d: %d"):format(tostring(v), most, most)
    end },
  { "engine.oversampling",              "number", nil,          "the TGs' sound, whichever synth they play, made at this many times sound.sample_rate and brought back down to it: 1, 2, 4, 8, 16 or 32 (the pad, the SID, the analogue synth and the drums: 2 at least; the SID 4 at most at 48 kHz); less aliasing, and as many times the CPU a note; nil: engine.preset's, else 1", min = 1, max = 32,
    init = function() return 1 end,
    fix = function(v)
      local power = 1
      while power * 2 <= v do power = power * 2 end
      if power == v then return v end
      return power, ("%s is not 1, 2, 4, 8, 16 or 32: %d is used"):format(tostring(v), power)
    end },
  { "engine.cpu_guard",                 "bool",   true,         "fewer notes per TG before the sound can break up: as the Pi nears socmaxtemp (cmdline.txt), when audio chunks near their time, and half while the CPU is slowed" },
  { "synth.params",                     "core_params", NONE,    "by a parameter's name (an operator's: op.NAME), any of label, init, min, max, step and hide, e.g. { [\"op.level\"] = { label = \"Volume\", init = 90 }, [\"op.coarse\"] = { max = 8 } }" },

  -- (the effects' rows: below, from fxparams.lua)

  { "midi.baud_rate",                   "number", 31250,        "serial MIDI", min = 300, max = 3000000 },
  { "midi.thru",                                "thru",   NONE,         "routes, each message from one device sent on to another as it arrives, e.g. { { from = \"umidi1\", to = \"ttyS1\" } }" },
  { "midi.thru_ignore_clock",           "bool",   false,        "true: the thru routes leave out the MIDI clock" },
  { "midi.thru_ignore_active_sensing",  "bool",   false,        "true: the thru routes leave out active sensing" },
  { "midi.program_change",              "bool",   true,         "false: ignore program changes" },
  { "midi.expand_pc_across_banks",      "bool",   true,         "program changes 0-127 select from four banks in a row (false: 0-31 only, in the bank selected)" },
  { "midi.notes_off_by_device",                 "bool",   false,        "true: All Notes Off (CC 123) from one MIDI input ends the notes only of TGs that hear that input (a TG's device): for several players, each at a keyboard, or a drone on a TG whose channel is off; false: of every TG on its channel, and of those whose channel is off" },
  { "midi.ignore_all_notes_off",                "bool",   false,        "true: All Notes Off (CC 123) is ignored, for a keyboard or DAW that sends it when it should not" },
  { "midi.auto_voice_dump_on_pc",               "bool",   false,        "a voice selected (program change, the menus) is sent out as a voice dump, on the TG's channel" },
  { "midi.voice_dump_device",           "string", "ttyS1",      "the device auto_voice_dump_on_pc sends it out of, and a TG's menu DX7 Exchange its voices and banks" },
  { "midi.dx7_channel",                 "number", 1,            min = 1, max = 16, live = true, "the MIDI channel of the DX7 at that device (DX7 Exchange)" },
  { "midi.headerless_sysex_voices",     "bool",   false,        "true: a bank file of exactly 4096 bytes (the voice data with no SysEx header) is loaded too. Read at boot" },
  { "midi.program_out",                 "string", nil,          "a device (e.g. \"ttyS1\") that voice changes made in the menus go out of, as bank select and program change; nil: not sent" },
  { "midi.cc",                          "cc_map", CC_MAP,       "what each CC (0-119) does, [CC] = what: a TG setting (\"cutoff\", \"pitch_bend.range\"; docs/configuring.md, MIDI) on the TGs of the CC's channel; \"tg3.volume\" (TG 3's) or \"all.expression\" (every TG's) or an effect's (\"reverb.size\") on any channel a TG listens to; any of these with a - before it, the other way round; \"action:NAME\" or a button { click = \"action\", long_press = ... } on controls.midi_channel" },
  { "midi.nrpn",                        "nrpn_map", NONE,       "what each NRPN moves, [\"MSB:LSB\"] = what (or by its number, MSB * 128 + LSB): a setting named as in midi.cc, e.g. { [\"1:20\"] = \"cutoff\", [\"1:21\"] = \"tg2.volume\" }. (The RPNs for the bend range and the tuning need nothing here)" },
  { "midi.controls",                    "control_map", CONTROLS, "what the knobs and faders of a controller file do (SD:/controllers), by their names there: a target as MIDI learn has it (\"macro1\", \"tg2.cutoff\", \"reverb.size\"), or false for nothing. The names it does not have here do as ever: knob1 to knob8 the macros, fader1 to fader8 the TGs' volumes" },
  { "midi.din_controller",              "string", "",           "the controller file for the serial MIDI input, by its name in SD:/controllers (\"oxygen61\"): a USB device is known by its own name" },
  { "midi.learn_pickup",                        "bool",   false,        "a knob learnt (MIDI learn) moves its parameter only once it reaches the parameter's value, so the value does not jump" },
  { "tempo.bpm",                                "real",   120,          "beats a minute of the internal clock", min = 20, max = 300 },
  { "tempo.time_signature",             "choice", "4/4",        "how long a bar is, for the looper, sequences, cues and live.sync; a beat stays a quarter note: a bar of 6/8 has 3. A performance may set its own (time_signature = \"3/4\")",
    choices = signature.Names },
  { "tempo.source",                     "choice", "auto",       "what drives the beat: internal (the bpm), midi (the MIDI clock that comes in) or auto (the MIDI clock while one comes in, else internal)", choices = { "auto", "internal", "midi" } },
  { "tempo.swing",                      "number", 50,           "% of each pair of 1/8, 1/16 or 1/32 steps the first takes: 50 is straight, 67 a triplet feel", min = 50, max = 75 },
  { "tempo.clock_out",                  "string", nil,          "a device (e.g. \"ttyS1\") the internal clock goes out of: 24 clocks a beat, start, stop and continue; nil: not sent" },

  { "performance.select_channel",               "channel", "off",       "program changes on this channel select performances; on the other channels (all, if off) they select voices" },
  { "performance.select_to_load",               "bool",   false,        "the menu loads a performance only when it is selected", live = true },
  { "performance.fade_ms",              "real",   20,           "ms the output fades out before a performance loads (the notes stop) and in after; 0: no fade, the notes go on", min = 0, max = 1000 },
  { "performance.tails",                "bool",   false,        "the echoes and the reverb of a performance ring on as the next one loads: only its notes fade out. Its effects then go over to the next one's", live = true },
  { "record.mode",                      "choice", "off",        "off (no memory used); once: from a start until a stop (or the memory is full), then saved; loop: always recording, a save keeps the last record.seconds", choices = { "off", "once", "loop" }, needs = "record", without = "off" },
  { "record.seconds",                   "number", 600,          "the longest recording (once; not with record.save = \"background\"), or what a save keeps (loop); less if the memory has not the room (stereo: 23 MB a minute)", min = 1, max = 10800 },
  { "record.save",                      "choice", "stop",       "stop: the sound is muted while a recording is written, once it has stopped; background: it is written while you play, and nothing waits for it. Once: as it is recorded, so it is as long as the card has room (record.seconds, save_on_stop and abort_on_panic do not matter then); loop: a save writes the last record.seconds, and the next goes on where it ended. From the next recording. Not on a Pi with one core", choices = { "stop", "background" },
    unless = function(c, platform)
      return c.record.save == "background"
        and (not platform.MultiCore and "this Pi has one core: \"stop\" is used"
          or c.boot.sdram and c.record.target == "SD:"
            and "the SD card is in RAM (boot.sdram), and record.target is the card: \"stop\" is used")
    end },
  { "record.format",                    "choice", "float",      "float: 32-bit, as the mix is; 16: 16-bit, dithered, written in half the time", choices = { "float", "16" } },
  { "record.source",                    "choice", "mix",        "mix: the output, effects and all; dry: the TGs before the effects (at the master volume; the stereo output only). From the next start", choices = { "mix", "dry" } },
  { "record.target",                    "string", "auto",       "where files go: auto, the first USB drive if one is plugged in, else the card; \"SD:\", \"USB:\", \"USB2:\" (a second drive) or \"USB3:\", only that; or a USB drive's name, \"MYTAKES\" (11 characters at most, capitals or not): that drive, whichever port it is in",
    fix = function(v)
      for _, place in ipairs(M.RecordPlaces) do if place:lower() == v:lower() then return place end end
      if v == "" or v:find(":", 1, true) then return "auto", ("%s is no drive: auto is used"):format(v == "" and "(empty)" or v) end
      return v, #v > 11 and ("a drive's name has 11 characters at most, so none is called %s"):format(v) or nil
    end },
  { "record.naming",                    "choice", "auto",       "the files' folder: auto, recordings/NAME/SESSION/ (unit.name, or the Pi's animal, and the session's two words, new each boot: recordings/tiger/acre-ruby/); basic, recordings/; custom, record.path/. Files are 0001.wav, 0002.wav, ...: one more than the highest there; with auto, than in any session's folder", choices = { "auto", "basic", "custom" } },
  { "record.path",                      "string", "recordings", "record.naming = \"custom\": the folder, on record.target's volume, made if it is missing" },
  { "record.midi",                      "choice", "both",       "a MIDI file beside each recording (0001.mid), timed to fit the WAV: in, what came in (every device, before scripts and routing: track 1); out, what each TG was given after them (a track each); both; or off", choices = { "both", "in", "out", "off" } },
  { "record.audio",                     "bool",   true,         "save the sound as a WAV file; false: a save writes only the MIDI file and the patch (record.midi, record.patch), at once (the recording's memory is still used: it sets the time saved)" },
  { "record.patch",                     "bool",   true,         "with each WAV, the performance as it was when recording started, as a performance file beside it (0001.lua: load it to play as it was); if it was changed by the time of the save, that beside it too (0001-end.lua)" },
  { "record.save_on_stop",              "bool",   true,         "once: a stop saves at once" },
  { "record.abort_on_panic",            "bool",   true,         "a panic message (All Sound Off, All Notes Off, System Reset) stops a save; what was recorded is kept" },
  { "record.reserve_mb",                "number", -1,           "MB left for others of the memory for large blocks (the sounds of the sampler, the pad and the granular synth), when the recording's is set aside; -1: a third of it, if the kernel has another synth than the DX7", min = -1, max = 4096 },

  { "display.segments",                 "segments", nil,        "auxiliary HT16K33 displays in reading order (docs/segments.md), e.g. { { address = 0x70, digits = 4 } }", needs = "display" },
  { "display.type",                     "choice", "none",       "none, hd44780, ssd1306 or st7789", choices = { "none", "hd44780", "ssd1306", "st7789" },
    -- (none: GPIO 0 was taken, and the screen stayed blank with no word why)
    unless = function(c)
      return c.display.type == "st7789" and c.st7789.data == nil and "an ST7789 needs st7789.data (its D/C pin): no display"
    end, needs = "display", without = "none" },
  { "display.columns",                  "number", nil,          "nil: the display's (config.Displays): 16 on an HD44780, 20 on a 128-pixel SSD1306, 15 on a 240-pixel ST7789 (30 with small_font)", min = 1, max = 40, init = shown(1), fix = at_most(1) },
  { "display.rows",                     "number", nil,          "nil: 2 (an SSD1306: a row per 16 pixels)", min = 1, max = 8, init = shown(2), fix = at_most(2) },
  { "display.midi_activity",            "bool",   false,        "the last column of line 1 flashes * for a note, ~ for a CC" },
  { "display.show_midi_edits",          "bool",   true,         "a voice parameter changed by SysEx (an editor) is shown for a moment" },
  { "display.show_cc_edits",            "bool",   true,         "a value a CC moves (the CC map, MIDI learn) is shown for a moment" },
  { "display.welcome",                  "string", "LuaMiniDexed",  "shown at power on until a control or a PC key is first used (a turn or press for the menus does nothing else), each line centred; one line has the IP address put under it once the network is up; \\n splits the lines (and leaves the address out); \"\": none (at the next boot)" },

  { "screen.enabled",                   "bool",   true,         "the HDMI screen (1920x1080): the dashboard, or the log without one (screen.dashboard); false: no framebuffer at all, no cost to the sound (at the next boot)", needs = "screen", safe = 2 },
  { "screen.fps",                       "number", 30,           "frames a second the screen is drawn at", min = 1, max = 60 },
  { "screen.budget_us",                 "number", 4000,         "us a frame may spend drawing; what is left waits for the next frame", min = 200, max = 30000 },
  { "screen.margin_x",                  "number", 4,            "columns kept clear at the left and the right (a TV may not show the picture's edges: overscan); the default layout and panels keep inside", min = 0, max = 40 },
  { "screen.margin_y",                  "number", 2,            "rows kept clear at the top and the bottom, as margin_x", min = 0, max = 20 },
  { "screen.splash",                    "string", "",           "a picture (screen.picture: tools/ansi2lua.py; the card has SD:/pictures/logo.lua) shown alone at power on, centred, faded in from white; the sound starts after it, 1.5 s later; \"\": none (at the next boot)" },
  { "screen.splash_white_ms",           "number", 0,            "ms the screen is held white before the splash fades in (a monitor may take seconds to show a new signal); the sound starts later by as much", min = 0, max = 10000 },
  { "screen.splash_fade_ms",            "number", 1000,         "ms the splash takes to fade in from white", min = 0, max = 10000 },
  { "screen.splash_ease",               "real",   2,            "the fade's ease-in: the picture's share is the time's share to this power (1: even; 2, 3: slower at first)", min = 0.1, max = 8 },
  { "screen.splash_ms",                 "number", 500,          "ms the splash is held after the fade", min = 0, max = 10000 },
  { "screen.splash_row",                "number", 8,            "rows down from the top the splash starts", min = 0, max = 59 },
  { "screen.blank_after_ms",            "number", 0,            "ms with no input (the controls, a PC key, MIDI, a menu event) before the screen goes black, against burn-in on a stage TV or an OLED panel (10 minutes: 10 * 60000); input shows it again and does what it always does; 0: never", min = 0, max = 86400000 },
  { "screen.panes",                     "panes",  nil,          "the screen's panes, up to 16, each { name, kind = \"log\" or \"text\", x, y, w, h (cells, from 0; the frame's outside), fg, bg, level, source, wrap, border = \"single\" or \"double\", title, ... } (docs/configuring.md, HDMI screen); frames may share their lines; nil: one log pane, the whole screen within the margins" },
  { "screen.dashboard",                 "string", "hdmilayout", "the script that lays the screen out as a dashboard, by name: SD:/lua/library/NAME.lua (else SD:/lua/scripts/), loaded at boot if there is a screen (not in safe mode); changed, the old one goes and the new one comes; one not found is a problem; \"\": none, the screen as screen.panes has it" },
  { "screen.theme",                     "string", "",           "the colour theme of the dashboard and every layout of panels: plain, midnight, neon, ember, or one a script adds (lua/themes.lua); one a script sets (panels.set_theme) stands over it while the script is loaded; one not known is a problem; \"\": the default theme (themes.Default)" },

  { "hd44780.i2c_address",              "i2c",    nil,          "nil: on GPIO pins; an I2C backpack is often 0x27" },
  { "hd44780.pin_enable",                       "pin",    17,        "without a backpack: the pin of the LCD's E" },
  { "hd44780.pin_register_select",      "pin",    4,        "its RS" },
  { "hd44780.pin_read_write",           "pin",    nil,          "nil: not connected" },
  { "hd44780.pin_data4",                        "pin",    22,        "its D4 to D7: the LCD is driven by four data lines" },
  { "hd44780.pin_data5",                        "pin",    23,        "D5" },
  { "hd44780.pin_data6",                        "pin",    24,        "D6" },
  { "hd44780.pin_data7",                        "pin",    25,        "D7" },

  { "ssd1306.i2c_address",              "i2c",    0x3C,        "0x3C on most; 0x3D on some" },
  { "ssd1306.controller",               "choice", "ssd1306",    "sh1106: the display has that one (many of 1.3 inches; 128 x 64 only: set the height too)", choices = { "ssd1306", "sh1106" } },
  { "ssd1306.width",                    "number", 128,          "128, or 132 (SSD1305)", min = 128, max = 132, values = { 128, 132 } },
  { "ssd1306.height",                   "number", 32,           "32 or 64", min = 32, max = 64, values = { 32, 64 } },
  { "ssd1306.rotate",                   "bool",   false,        "turned by 180 degrees" },
  { "ssd1306.mirror",                   "bool",   false,        "left and right the other way round" },

  { "spi.bus",                          "number", nil,          "0 for any Pi (GPIO 10, 11, 8, 7), 3-6 on a Pi 4; nil: 0 for an ST7789, else none", min = 0, max = 6,
    init = function(c) if c.display.type == "st7789" then return 0 end end },
  { "spi.mode",                         "number", 0,            "the SPI mode: some ST7789s need 3", min = 0, max = 3 },
  { "spi.clock_khz",                    "number", 15000,        "kHz, the bus's speed", min = 1000, max = 125000 },

  { "st7789.data",                      "pin",    nil,          "the D/C pin" },
  { "st7789.select",                    "number", 0,            "the chip select: 0 is CE0 (GPIO 8 on bus 0), 1 is CE1 (GPIO 7)", min = 0, max = 1 },
  { "st7789.reset",                     "pin",    nil,          "nil: none" },
  { "st7789.backlight",                 "pin",    nil,          "nil: none" },
  { "st7789.width",                     "number", 240,          "pixels", min = 1, max = 480 },
  { "st7789.height",                    "number", 240,          "pixels", min = 1, max = 480 },
  { "st7789.rotation",                  "choice", 0,            "degrees: 0, 90, 180 or 270", choices = { 0, 90, 180, 270 } },
  { "st7789.small_font",                        "bool",   false,        "twice as many letters a line" },

  { "controls.locked",                  "bool",   false,        "true: the panel starts locked, for a box among strangers: its knobs, buttons and menus do nothing until one is held for 2 s (the action lock, and Lock in the main menu, lock it again)" },
  { "controls.double_click",            "number", 400,          "ms from the first press in which a second one makes it a double click", min = 10, max = 5000 },
  { "controls.long_press",              "number", 400,          "ms a button is held for a long press", min = 10, max = 5000 },
  { "controls.midi_channel",            "channel", "omni",      "the channel of midi.cc's actions and buttons" },
  { "controls.midi_notes",              "bool",   false,        "midi.cc's actions and buttons are notes of those numbers (note on is pressed), not CCs" },
  { "controls.guard",                   "bool",   true,         "bad wiring kept from doing harm: a shorted LED's or display's pin is not driven, a button that chatters or an encoder pin with a signal on it is switched off (each is a problem: the menu's Problems); false: nothing is looked at" },
  { "controls.encoders",                        "encoders", MENU_ENCODERS, "rotary encoders: each detent runs the turn action with +1 or -1 steps, or press_turn while the switch is held; the switch is a button. resolution: \"full\" (the default); \"half\" for a knob that takes two detents to move one step, \"quarter\" for one that takes four", needs = "controls", without = {} },
  { "controls.buttons",                 "buttons", NONE,        "GPIO buttons, e.g. { pin = 5, click = \"mute\", long_press = \"tune_reset\" }; hold (with hold_time, ms) fires once when held that long", needs = "controls", without = {} },

  { "network.enabled",                  "bool",   false,        "the master switch: false, no network at all (the device is not started, nor any service below)", needs = "network", safe = 2 },
  { "network.type",                     "choice", "wlan",       "wlan (Wi-Fi) or ethernet (a cable)", choices = { "wlan", "ethernet" } },
  { "network.hostname",                 "string", HOSTNAME,    "the name on the network (DHCP, mDNS): letters, digits and -", max_length = 30,
    -- a DNS label: DHCP and mDNS take no other (a space or "!" was kept: D-O11)
    fix = function(v)
      if v == "" then return HOSTNAME end
      local fixed = v:gsub("%.local$", ""):gsub("[^%w%-]", "-")
      if fixed == "" then fixed = HOSTNAME end
      if fixed == v then return v end
      return fixed, ("%q has characters a name on the network cannot: %q"):format(v, fixed)
    end },
  { "network.dhcp",                     "bool",   true,         "false: the addresses below" },
  { "network.ip_address",                       "ip",     nil,        "the Pi's address, with dhcp = false",
    fix = function(v, c)
      return v, c.network.dhcp and "not used, as network.dhcp is true (for a fixed address: network.dhcp = false)" or nil
    end },
  { "network.subnet_mask",              "ip",     nil,        "and its network's mask" },
  { "network.default_gateway",          "ip",     nil,        "the router's address: needed only with local_only = false" },
  { "network.dns_server",                       "ip",     nil,        "the DNS server's address" },
  { "network.local_only",               "bool",   true,         "only this network: nothing is sent to the router, nor taken that came through it (the Internet). false: beyond it too" },
  { "network.ftp",                      "bool",   false,        "the FTP server (port 21; transfers on ports 9000-9015): the SD card's files, for anyone on the network; SITE REBOOT reboots, SITE REBOOT NORMAL into a boot that can write a read-only card", needs = "ftp" },
  { "network.ftp_user",                 "string", "admin",      "its user name" },
  { "network.ftp_password",             "string", "admin",      "and password (sent in plain text: FTP has no encryption)" },
  { "network.mdns",                     "bool",   true,         "announce the services on (mDNS, as HOSTNAME.local)" },
  { "network.telnet",                   "bool",   false,        "the console over the network (telnet HOST): every command of the serial console, Lua included, for anyone on the network; and the log" },
  { "network.telnet_port",              "number", 23,           "its TCP port", min = 1, max = 65535 },
  { "network.syslog",                   "bool",   false,        "the log, sent to a syslog server (python3 tools/syslogserver.py on that computer shows it)" },
  { "network.syslog_server",            "ip",     nil,        "that server's address" },
  { "network.syslog_port",              "number", 8514,         "its UDP port", min = 1, max = 65535 },
  { "network.osc",                      "bool",   false,        "Open Sound Control over UDP (osc.lua): MIDI, every setting and the actions, for anyone on the network" },
  { "network.osc_port",                 "number", 8000,         "its UDP port", min = 1, max = 65535 },
  { "network.osc_reply_port",           "number", 0,            "where answers go (/get, /ping): this port of the sender (TouchOSC: 9000); 0: the port it sent from", min = 0, max = 65535 },
  { "network.rtp_midi",                 "bool",   true,         "RTP-MIDI (AppleMIDI, UDP ports 5004-5005): MIDI from a Mac, iOS or rtpMIDI" },
  { "network.udp_midi",                 "bool",   false,        "MIDI over UDP" },
  { "network.udp_midi_port",            "number", 1999,         "its UDP port: received on, and sent to", min = 1, max = 65535 },
  { "network.udp_midi_address",         "ip",     nil,          "where it sends; nil: broadcast, 0.0.0.0: does not send" },
  { "network.web_midi",                 "bool",   false,        "MIDI for a page in a browser on this network: the live page's Network (docs/patch_editor.md). It can play, and look at and set every parameter, with no password; and a site that somebody here visits could pass for such a page" },
  { "network.web_midi_port",            "number", 8080,         "its TCP port", min = 1, max = 65535 },
  { "network.web_midi_origins",         "string", "https://johnhw.github.io", "whose pages may connect, beside a file on the computer and its own server: where they are from, apart by spaces (the patch editor's own page; *: anyone's)" },

  { "bluetooth.midi",                   "bool",   false,        "experimental, tried on a Pi 4 alone, and only in a kernel built with BLE=1, for a Pi 3 or 4: MIDI over Bluetooth Low Energy; a tablet, phone or computer finds the Pi by network.hostname and plays it (device ble). Anyone near can: there is no pairing. It needs a firmware file and enable_uart=1 (docs/configuring.md)", needs = "network", safe = 1 },

  { "usb.gadget",                               "bool",   false,        "the Pi is a USB MIDI device for a computer (on its USB OTG port: a Pi 4's USB-C), in place of a host for USB keyboards. Not on a Pi 5" },
  { "usb.gadget_pin",                   "pin",    nil,          "with usb.gadget, a pin read at boot: low (grounded) gives gadget mode, high (left open) host mode; nil: none" },
  { "usb.gadget_vendor",                "number", 0x1209,       "the USB ID a computer sees, its vendor half (0x1209: pid.codes)", min = 1, max = 0xFFFF },
  { "usb.gadget_product",               "number", 0xF043,       "and its product half (0xF043: MiniDexed): a computer may remember a name by the ID, so change this if a new name does not show", min = 1, max = 0xFFFF },
  { "usb.gadget_maker",                 "string", "probonopd",  "the maker's name it sees (letters without accents)", max_length = 32 },
  { "usb.gadget_name",                  "string", "MiniDexed",  "the device's: what its MIDI port is called (letters without accents). Notes from other inputs wait 0.17 s each time the computer lets go of it", max_length = 32 },
  { "gamepad.enabled",                  "bool",   true,         "its controls do what they are bound to (false: nothing; they are still mod matrix sources)", needs = "usb_other" },
  { "gamepad.bindings",                 "pad_bindings", NONE,   "over the default, e.g. { x = \"mute\", lb = \"cc:64\", a = \"note:60\", [\"y+start\"] = \"reset\", left_y = \"cc:74\", guide = false }: an action, \"note:N\", \"chord:N+N\", \"cc:N\", \"bend\", \"aftertouch\" or false; \"held+button\" with another held" },
  { "gamepad.dead_zone",                "real",   0.12,         "of a stick's travel either side of the middle, read as 0; a trigger moves nothing before it", min = 0, max = 0.9 },
  { "gamepad.channel",                  "number", 1,            "the channel of what a pad plays", min = 1, max = 16 },

  { "lua.scripts",                      "bool",   true,         "load SD:/lua/scripts/*.lua at boot; false: no user scripts", needs = "scripts" },
  { "lua.always_load",                  "string", "",           "scripts of SD:/lua/library that are there whatever performance plays, by name, apart by spaces: \"setlist\" (Always in Performance > Scripts)", needs = "scripts", without = "" },
  { "lua.script_sysex",                 "bool",   true,         "accept scripts and performances over MIDI SysEx, the performance asked for, and values asked for and set by name (tools/lua-sysex.py, the patch editor's Pi over MIDI); false: the full reset and reboot messages still work, the way back from a stuck system", needs = "script_sysex" },
  { "lua.random_seed",                  "number", 0,            "what random numbers begin from (math.random: the arpeggiator's Random, Randomize, scripts): 0: new at each start, and the log says which; 1 to 999999: the same at each", min = 0, max = 999999 },
  { "lua.live_reload",                  "bool",   true,         "load a user script again as soon as it is sent to SD:/lua/scripts over FTP (live coding: tools/live.py)", needs = "live_reload" },
  { "lua.live_sync",                    "number", 0,            "beats a script sent over FTP waits for: it loads at the next bar line, a whole multiple of these beats on tempo.lua's beat (4: a bar of 4/4); 0: at once", min = 0, max = 64 },
  { "lua.script_sysex_network",         "bool",   false,        "also from network MIDI (RTP-MIDI, UDP) and OSC's /midi/raw: anyone on the network could then run code and store it on the card" },
  { "lua.restore_modules",              "bool",   false,        "at boot, write the built-in modules missing from SD:/lua/ there (files that are there are kept)", needs = "restore" },
  { "lua.late_note",                    "number", 100,          "ms a note on may wait while Lua is busy; later, it is skipped; 0: never; else at least 20", min = 0, max = 10000, off_below = 20 },
  { "lua.watchdog_stop",                        "number", 1000,         "ms before the Lua code is stopped; 0: only by the hard stop (one pass of over 10 s, or a script that has not loaded after 10 s, is stopped whatever this is); else 100 at least", min = 0, max = 10000, off_below = 100 },
  { "lua.watchdog_reboot",              "number", 0,            "s before the system reboots; 0: never", min = 0, max = 3600 },
  { "lua.watchdog_hardware",            "number", 15,           "s the main loop may stop (a hang outside Lua), before the chip's watchdog restarts the Pi, as it does if no audio is written for 3 s; 0: off; else 5 at least. Read at boot", min = 0, max = 15, off_below = 5 },
  { "lua.memory_limit",                 "number", 0,            "MB Lua may use; 0: all but 64 MB of the heap, about 190. Past it, a script gets \"not enough memory\", its garbage is freed and Lua goes on; one block (a table's values, a string) may be up to 16 MB", min = 0, max = 4096 },

  { "reset_button.pin",                 "pin",    nil,          "to ground; nil: none. Held down as the Pi is switched on, the boot is a safe one" },
  { "reset_button.hold",                        "number", 3000,         "ms it is held to reset", min = 100, max = 60000 },
  { "reset_button.unlock_hold",         "number", 10000,        "ms, with the SD card read-only: a reboot into boot.mode normal, for one boot; 0: never", min = 0, max = 60000 },

  { "midi_led.pin",                     "pin",    nil,          "nil: none. Lit all the while a recording is saved, as notes are not played then", needs = "leds" },
  { "midi_led.flash",                   "number", 30,           "ms it stays lit after a message", min = 1, max = 1000 },
  { "midi_led.active_low",              "bool",   false,        "lit when the pin is low" },
  { "midi_led.board",                   "bool",   true,         "the Pi's own green LED flashes too; false: it stays dark" },

  { "fault_led.pin",                    "pin",    nil,          "nil: none. Read at boot", needs = "leds" },
  { "fault_led.hold",                   "number", 2000,         "ms it stays lit after a Lua error; 0: until a reset", min = 0, max = 600000 },
  { "fault_led.active_low",             "bool",   false,        "lit when the pin is low" },
  { "fault_led.board",                  "bool",   true,         "the Pi's own red LED: dark after the boot, blinking for any of these; false: it is left lit. Read at boot" },

  { "tuning.scale",                     "string", nil,          "a Scala scale, e.g. \"SD:/tuning/werckmeister3.scl\"; nil: equal temperament" },
  { "tuning.keymap",                    "string", nil,          "its Scala keyboard mapping (.kbm); nil: note 60 is the first degree, A4 (69) 440 Hz" },
  { "tuning.offset",                    "real",   0,            "cents: moves every TG (master tune)", min = -2400, max = 2400 },

  { "debug.log",                                "choice", "notice",     "the log lines written: off (none, C++'s neither), error, warning, notice or debug", choices = { "off", "error", "warning", "notice", "debug" } },
  { "debug.midi_dump",                  "bool",   false,        "each MIDI message in the log (not the clock or active sensing)" },
  { "debug.profile",                    "bool",   false,        "the longest audio chunk of each second in the log" },
  { "debug.demo",                               "bool",   false,        "at boot, play a C major scale until the first note on arrives, to check the sound with nothing plugged in (its scale, channel and step: modules.demo), and look for wiring faults (debug.pinsafe)", needs = "tryout" },
  { "debug.pinsafe",                    "bool",   nil,          "at boot, look for wiring faults and say what to do: on the displays, in the log, and in SD:/WIRING-REPORT.txt (the network, HDMI and the power too); nil: when the demo is on",
    init = function(c) return c.debug.demo or c.debug.walkthrough end,
    fix = function(v, c) return v or c.debug.walkthrough end, needs = "tryout" },
  { "debug.walkthrough",                "bool",   false,        "for new hardware: at boot, after pinsafe's look at the wiring, each knob, button, MIDI input, LED, display and the sound tried with you, step by step (docs/wiring.md); it can keep what it finds in this file, and turn itself off", needs = "tryout" },
  { "modules",                          "modules", NONE,        "e.g. { pckeyboard = { Velocity = 90 }, cpuguard = { Slow = 0.7 } }" },
}

-- The effects (src/core/effects.h, lua/fx.lua): the defaults of every
-- performance, which may override any of them (its effects table). After
-- the engine's rows; a choice "off,on" is a bool.
do
  local rows = {}
  for _, e in ipairs(fxparams) do
    for _, p in ipairs(e.params) do
      local path = e.section .. "." .. p.name
      local doc = p.doc or Switch[e.name] or "false: out of the route"
      local row
      if p.choices == "off,on" then
        row = { path, "bool", p.default ~= 0, doc }
      elseif p.choices then
        local list = {}
        for c in p.choices:gmatch("[^,]+") do list[#list + 1] = c end
        row = { path, "choice", list[p.default + 1], doc, choices = list }
      else
        row = { path, "real", p.default, doc, min = p.min, max = p.max }
      end
      rows[#rows + 1] = row
    end
  end
  local at
  for i, row in ipairs(M.schema) do
    if row[1] == "synth.params" then at = i + 1 end
  end
  for i, row in ipairs(rows) do table.insert(M.schema, at + i - 1, row) end
end

return M
