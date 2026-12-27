-- config.lua: MiniDexed's settings, SD:/minidexed.lua: read, checked, changed live.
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
-- pin, no address); a file writes false for that where a layer below has one. C++ reads its settings from this table by path
-- (CONFIG_FIELDS in config.h; nil there: its own default, which is none).
--
-- board names a preset for the hardware, a file of settings like this one
-- (M.BoardDir .. "/" .. NAME .. ".lua": SD:/boards, from hwconfig/ in the
-- source) for what the board fixes: the sound device, the display, the
-- controls.
--
-- engine.preset names a TG preset (lua/tgpresets.lua: "TG16 96kHz",
-- "default", "super-safe", ...): the TG count, sample rate, chunk size and
-- maybe polyphony.
--
-- So a value comes from a layer: the default, the board's file, the preset, this file, or
-- what boot.mode holds. The last of them that gives a valid one counts, whatever it is
-- (value_of, below).
--
-- If the file cannot be run (a syntax error, say), the last one that could
-- is used (M.LastGood, kept by M.keep), so a typo does not cost the
-- sound device or the display. Without either, every setting has its
-- default.
--
-- platform holds what C++ (CConfig) says of the hardware and its own
-- limits: Model (the Pi: 1 to 5), MultiCore (boolean), AllToneGenerators
-- (the most TGs: 64, or 1 on a single core), MaxNotes (the most notes a TG
-- can play: 64), and the sizes of C++'s tables the settings fill:
-- ThruRoutes (CMIDIDevice::ThruRoutes, midi.thru), MaxEncoders
-- (CControlEncoder::MaxEncoders, controls.encoders), MaxRouteSteps
-- (CEffects::MaxSteps, sound.effects_route), MaxPanes
-- (CScreenConsole::MaxPanes, screen.panes), BlockFrames (a TG's block),
-- SafeLevel (the boot-loop guard's, below). config.platform is the one
-- the settings were loaded with: other modules read these there
-- (config.platform.MaxEncoders). After a full reset, which reads the settings
-- again while the hardware stays as it was started, Sound too: the sample_rate,
-- chunk_size and quad_dac_8chan it runs with (M.audio_chunk). How many TGs and
-- notes to use by default, for each model, is decided here (M.ModelDefaults).
--
-- A safe boot (platform.SafeLevel: C++'s boot-loop guard, bootguard.h,
-- after boots that did not finish; the reset button held at power-on is
-- level 2): 1, the last good settings (M.LastGood) instead of the file's,
-- if there are any; 2, those too, with M.SafeOff turned off (what could
-- have taken the boot down: the network, the HDMI screen); 3, every
-- setting's default, M.SafeOff off too. Nothing is kept as the last good
-- settings then.
--
-- The boot's mode (boot.mode: src/support/bootmode.h): platform.BootMode is
-- the one asked for this boot, over the file's; platform.CanLock false says
-- that this Pi cannot lock its card (then it is normal, with a problem). A
-- safe boot takes the mode (and the reset button's pin) from the file itself,
-- not from the settings it uses: a card is not opened by a crash. What each mode
-- is without is bootmodes.lua's table: the settings it holds are held (whatever the file,
-- the board or engine.preset say), and config.has(capability) says whether this
-- boot has the rest (the settings' boot.has, which C++ reads too).
--
-- The settings themselves are data, in lua/configschema.lua (which says
-- how to add one). tools/ini2lua.py converts the minidexed.ini of older
-- versions.

local datafile = require "datafile"
local schema = require "configschema"
local util = require "util"
-- The kinds shared with the performance files (kinds.lua): checks and
-- descriptions; the settings' own kinds are added below
local kinds = require "kinds"
local buttons = require "buttons"
local bootmodes = require "bootmodes"
local hooks = require "hooks"
-- Fault is required where used: the host tools load this module.

local M = {}

M.File = "SD:/minidexed.lua"
M.LastGood = "SD:/minidexed.last-good.lua"
M.SafeOff = { "network.enabled", "screen.enabled" }     -- a safe boot's (level 2) off
M.current = nil                 -- set when M.File is loaded

-- The sections and settings (lua/configschema.lua)
M.sections, M.schema = schema.sections, schema.schema

M.LogLevels = { off = 0, error = 1, warning = 2, notice = 3, debug = 4 }        -- (md_log_level_set)
-- An encoder's resolution: the transitions of its two pins in a detent
-- (CControlEncoder)
M.EncoderResolutions = { full = 4, half = 2, quarter = 1 }
M.SampleRate = 48000            -- Hz: sound.sample_rate when nothing sets it
M.HdmiRates = { 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400, 192000 }       -- Hz: all that HDMI has
M.Pi5DacRates = { 22050, 32000, 44100, 48000, 88200, 96000, 176400, 192000 }       -- Hz: a Pi 5's I2S (Circle's gpioclock-rp1.cpp)
M.HdmiChunkUnit = 384           -- samples (all channels): HDMI's chunk is a multiple (Circle's assert)
M.HdmiChunks = 6                -- HDMI's default chunk, in those units
M.I2CAddresses = { 0x03, 0x77 } -- the 7-bit addresses a device may have (i2c.lua too)

-- The platform when none was given (tests on the host): a Pi 1's, and C++'s
-- limits (above) as they are
local Pi1 = { Model = 1, AllToneGenerators = 1, MaxNotes = 64, MultiCore = false,
              ThruRoutes = 32, MaxEncoders = 16, MaxRouteSteps = 8, MaxPanes = 16,
              BlockFrames = 64 }

-- The platform the checks go by: the one resolved last
local platform_now = Pi1
local function limit(name) return platform_now[name] or Pi1[name] end

---------------------------------------------------------------------------
-- Checking values

local log = util.logger("config")
local copy, same, lookup, set = util.copy, util.same, util.lookup, util.put
local whole = kinds.whole

local function hdmi_rate(rate)
  for _, r in ipairs(M.HdmiRates) do if r == rate then return true end end
  return false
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

-- (GPIO 0 and 1 are the HAT EEPROM's: C++ takes 0 as "none". Those above
-- the header's are the Pi's own: the Wi-Fi chip's, the headphone jack's, a
-- Pi 3's SD card's: a button there took the card or the network away)
M.MostPin = 27
local function is_pin(p) return whole(p) and p >= 1 and p <= M.MostPin end

-- A list (1..n, nothing else) whose items pass ok(item); an item that does not is left out,
-- the rest kept (and the second result names those left out: "[2], [5]").
-- None passes: not valid (the default used: the board's encoder, say,
-- rather than none)
local function list_of(v, ok)
  if type(v) ~= "table" or not util.is_list(v) then return nil end
  local out, bad = {}, {}
  for i = 1, #v do
    if ok(v[i]) then out[#out + 1] = v[i] else bad[#bad + 1] = ("[%d]"):format(i) end
  end
  if #bad == 0 then return v end
  if #out == 0 then return nil end
  return out, table.concat(bad, ", ")
end

-- A map whose entries pass: ok(key, value) gives the value to keep, or nil. One that does
-- not is left out, as list_of does
local function map_of(v, ok)
  if type(v) ~= "table" then return nil end
  local out, bad = {}, {}
  for k, x in pairs(v) do
    local kept = ok(k, x)
    if kept ~= nil then
      out[k] = kept
    else
      bad[#bad + 1] = ("[%s]"):format(type(k) == "string" and ("%q"):format(k) or tostring(k))
    end
  end
  if #bad == 0 then return out end
  if next(out) == nil then return nil end
  table.sort(bad)
  return out, table.concat(bad, ", ")
end

-- The fields of a button and of an encoder (controls.buttons,
-- controls.encoders), in order: { name, kind, need = "always" | "switch"
-- (only with a switch pin) }; a button's triggers (buttons.Triggers) are
-- actions after these, and an encoder's switch has them too. Kinds: pin
-- (each of an item's pins different), action (a name), ms (above 0),
-- resolution (M.EncoderResolutions). A button needs a trigger; a MIDI
-- button (midi.cc) has no pin.
local FieldKinds = {
  pin = { is_pin, "pin" },
  -- an action, or a list of them run in order
  action = { function(a)
      if type(a) == "string" then return true end
      if type(a) ~= "table" or #a == 0 or not util.is_list(a) then return false end
      for _, x in ipairs(a) do
        if type(x) ~= "string" then return false end
      end
      return true
    end, "\"action\" or { \"action\", ... }" },
  ms = { function(a) return whole(a) and a > 0 end, "ms" },
  resolution = { function(a) return type(a) == "string" and M.EncoderResolutions[a:lower()] ~= nil end,
           "resolution" },
}
local Triggers = buttons.Triggers
M.ButtonFields = { { "pin", "pin", need = "always" } }
M.EncoderFields = {
  { "clock", "pin", need = "always" }, { "data", "pin", need = "always" },
  { "turn", "action", need = "always" }, { "switch", "pin" }, { "resolution", "resolution" },
  { "press_turn", "action", need = "switch" },
}
for _, list in ipairs { M.ButtonFields, M.EncoderFields } do
  local need = list == M.EncoderFields and "switch" or nil
  for _, t in ipairs(Triggers) do list[#list + 1] = { t, "action", need = need, trigger = true } end
  list[#list + 1] = { "hold_time", "ms", need = need }
end

-- An item checked by its fields; midi: a MIDI button (no pin)
local function by_fields(fields, v, midi)
  if type(v) ~= "table" then return false end
  local known, pins, any_trigger = {}, {}, false
  for _, f in ipairs(fields) do
    local name, a = f[1], v[f[1]]
    known[name] = true
    if midi and f[2] == "pin" then
      if a ~= nil then return false end
    elseif a == nil then
      if f.need == "always" then return false end
    else
      if not FieldKinds[f[2]][1](a) then return false end
      if f.need == "switch" and v.switch == nil then return false end
      if f[2] == "pin" then
        if pins[a] then return false end
        pins[a] = true
      end
      any_trigger = any_trigger or f.trigger
    end
  end
  for k in pairs(v) do
    if not known[k] then return false end
  end
  return fields ~= M.ButtonFields or any_trigger
end

-- What the fields may be, for a warning
local function describe_fields(fields)
  local out, i = {}, 1
  while fields[i] do            -- (fields of one kind and need together)
    local f, names = fields[i], { fields[i][1] }
    i = i + 1
    while fields[i] and fields[i][2] == f[2] and fields[i].need == f.need do
      names[#names + 1] = fields[i][1]
      i = i + 1
    end
    local text = table.concat(names, ", ") .. " = " .. FieldKinds[f[2]][2]
    if f.need == "switch" then text = text .. " (with a switch)" end
    if f.need ~= "always" then text = "[" .. text .. "]" end
    out[#out + 1] = text
  end
  return "{ " .. table.concat(out, ", ") .. " }"
end

local function button(b, midi) return by_fields(M.ButtonFields, b, midi) end
local function encoder(e) return by_fields(M.EncoderFields, e) end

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

-- The pins each display takes, as the settings have it: [type] =
-- function(settings) -> { { what, pins }, ... } (a display not here takes
-- none)
M.DisplayPins = {
  ssd1306 = function() return { { "I2C", M.HardwarePins.i2c } } end,
  hd44780 = function(c)
    local h = c.hd44780
    if h.i2c_address then return { { "I2C", M.HardwarePins.i2c } } end
    return { { "the HD44780", { h.pin_enable, h.pin_register_select, h.pin_read_write,
               h.pin_data4, h.pin_data5, h.pin_data6, h.pin_data7 } } }
  end,
  st7789 = function(c)
    return { { "the ST7789", { c.st7789.data, c.st7789.reset, c.st7789.backlight } } }
  end,
}

-- Settings that others can take the place of: the controls, the reset button
-- and the LEDs give way to what has their pins, the display's size to what
-- the display can show (nil: its own). As asked for, for each resolved
-- settings table ([settings] = { [path] = value }), so that they come back
-- when what took their place goes.
local Yielding = { "display.columns", "display.rows", "reset_button.pin", "midi_led.pin", "fault_led.pin",
                   "controls.encoders", "controls.buttons" }
local yielding = {}
for _, path in ipairs(Yielding) do yielding[path] = true end
local asked = setmetatable({}, { __mode = "k" })

-- A setting of settings c as asked for
local function given(c, path)
  if c and yielding[path] and asked[c] then return asked[c][path] end
  return lookup(c or {}, path)
end

-- [setting] = { [place in the list asked for] = place in the one in use }
local places = {}

-- Where control i of "controls.encoders" or "controls.buttons", as asked for, is in the list
-- in use (an encoder's slot); nil: it is left out
function M.place(setting, i) return places[setting] and places[setting][i] end

-- The controls' GPIO pins, the reset button's and the LEDs' must be free:
-- not the hardware's the settings use (serial MIDI, the I2S DAC, I2C, the
-- display, the USB gadget pin) or another's (the reset button's and the
-- MIDI LED's come first). A control with a pin in use is left out, as are
-- the reset button and the LEDs (a warning): the reset button's pull-up or
-- an LED's output on an I2S DAC's clock would silence it. Hardware that
-- shares a pin is warned of.
-- fixed_by: the settings that hardware went by which only a boot starts (the sound
-- device, the SPI bus, the gadget pin), if c has the next boot's
local function controls_pins(c, warnings, fixed_by)
  fixed_by = fixed_by or c
  local used = {}
  local function take(pin, what)
    used[pin] = used[pin] or what
  end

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
  if fixed_by.sound.device == "i2s" then
    fixed("the I2S DAC", hw.i2s)
    if c.sound.quad_dac_8chan then fixed("the I2S DAC", hw.i2s_quad) end
    fixed("I2C", hw.i2c)
  end
  local bus = fixed_by.spi.bus          -- (a display's or a script's: spi.lua)
  if bus and hw["spi" .. bus] then fixed("SPI " .. bus, hw["spi" .. bus]) end
  local display_pins = M.DisplayPins[c.display.type]
  for _, p in ipairs(display_pins and display_pins(c) or {}) do fixed(p[1], p[2]) end
  local gadget = fixed_by.usb.gadget_pin
  if gadget then fixed("usb.gadget_pin", { gadget }) end
  -- (I2C's pins are taken with any I2S DAC, though many have no I2C: a
  -- reset button there, as a Pi's usual one on pin 3, is only warned of)
  for _, setting in ipairs { "reset_button", "midi_led" } do
    local pin = c[setting].pin
    if pin and used[pin] and used[pin] ~= "I2C" then
      warnings[#warnings + 1] = ("%s.pin: pin %d is used by %s (left out)")
        :format(setting, pin, used[pin])
      c[setting].pin = nil
    elseif pin then
      if used[pin] then
        warnings[#warnings + 1] = ("%s.pin: pin %d is also used by %s")
          :format(setting, pin, used[pin])
      end
      take(pin, setting .. ".pin")
    end
  end
  -- (one that is shorted: not driven, pinguard.lua's word on it given already)
  for _, setting in ipairs { "midi_led", "fault_led" } do
    if M.pin_off(c[setting].pin or 0) then c[setting].pin = nil end
  end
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

  local function keep(list, setting, fields)    -- (their pins: M.ButtonFields, ...)
    places[setting] = {}
    if not list then return nil end
    local kept = {}
    for i, item in ipairs(list) do
      local free = true
      for _, f in ipairs(fields) do
        local pin = f[2] == "pin" and item[f[1]]
        if pin and used[pin] then
          warnings[#warnings + 1] = ("%s[%d].%s: pin %d is used by %s (left out)")
            :format(setting, i, f[1], pin, used[pin])
          free = false
          break
        elseif pin and M.pin_off(pin) then      -- (its word on it was given)
          free = false
          break
        end
      end
      if free then
        for _, f in ipairs(fields) do
          local pin = f[2] == "pin" and item[f[1]]
          if pin then take(pin, ("%s[%d].%s"):format(setting, i, f[1])) end
        end
        kept[#kept + 1] = item
        places[setting][i] = #kept
      end
    end
    return kept
  end
  local controls = c.controls
  controls.encoders = keep(controls.encoders, "controls.encoders", M.EncoderFields)
  controls.buttons = keep(controls.buttons, "controls.buttons", M.ButtonFields)
  -- (if nothing else has it. Beside an ST7789, which needs it not, a script may have it)
  local miso = bus and hw["spi" .. bus] and c.display.type ~= "st7789" and hw.spi_miso[bus]
  if miso then take(miso, "SPI " .. bus .. "'s input") end
  M.pins_used = used            -- (gpio.lua refuses them: E11)
end
M.pins_used = {}                -- pin -> what takes it, as the settings have it
M.pins_bad = {}                 -- pin -> why it is not to be driven, until the next start (pinguard.lua)
local left_out = {}             -- pin -> why it is not used until then (M.leave_out): apart, so that
                                -- what is there again is never one that is shorted

-- Why nothing in the settings may have this pin until the next start, or nil
function M.pin_off(pin) return M.pins_bad[pin] or left_out[pin] end

-- Each kind: function(value, row) -> resolved value (and true if it was
-- kept to the range), or nil if it is not one
local check = setmetatable({
  pin = function (v) if is_pin(v) then return v end end,
  i2c = function (v)
    if whole(v) and v >= M.I2CAddresses[1] and v <= M.I2CAddresses[2] then return v end
  end,
  ip = ip,
  thru = function (v)
    if type(v) ~= "table" or #v > limit("ThruRoutes") or next(v) ~= nil and #v == 0 then
      return nil
    end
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
  nrpn_map = function (v)       -- lua/nrpn.lua checks the names
    return map_of(v, function(key, name)
      local high, low = tostring(key):match("^(%d+):(%d+)$")
      local n = high and tonumber(high) <= 127 and tonumber(low) <= 127 and tonumber(high) * 128 + tonumber(low)
        or whole(key) and key or -1
      if n >= 0 and n < 16383 and type(name) == "string" and name ~= "" and not name:match("^action:") then
        return name
      end
    end)
  end,
  cc_map = function (v)         -- lua/midi.lua checks the names
    return map_of(v, function(cc, t)
      if not (whole(cc) and cc >= 0 and cc <= 119) then return nil end
      if type(t) == "string" and t ~= "" then return t end
      if cc >= 1 and button(t, true) then return copy(t) end    -- (CC 0: no button)
    end)
  end,
  route = function (v)          -- fx.route checks the names
    if type(v) ~= "table" or #v > limit("MaxRouteSteps") then return nil end
    local out = {}
    for i, step in ipairs(v) do
      if type(step) ~= "table" then return nil end
      -- (named, or { effect, from, to }: the docs' form was refused, DOC-D3)
      local effect, from, to = step.effect or step[1], step.from or step[2], step.to or step[3]
      if type(effect) ~= "string" or type(from) ~= "string" or type(to) ~= "string" then
        return nil
      end
      out[i] = { effect = effect, from = from, to = to }
    end
    return out
  end,
  panes = function (v)          -- screen.layout checks each pane
    if type(v) ~= "table" or #v > limit("MaxPanes") or not util.is_list(v) then return nil end
    for _, p in ipairs(v) do
      if type(p) ~= "table" then return nil end
    end
    return v
  end,
  buttons = function (v) return list_of(v, button) end,
  encoders = function (v)
    if type(v) ~= "table" or #v > limit("MaxEncoders") then return nil end
    return list_of(v, encoder)
  end,
  pad_bindings = function (v)   -- gamepad.lua checks the actions as they run
    return map_of(v, function(k, t)
      if type(k) ~= "string" or not (k:match("^[%w_]+$") or k:match("^[%w_]+%+[%w_]+$")) then return nil end
      if t == false or type(t) == "string" and t ~= "" then return t end
      if type(t) == "table" and #t > 0 then return copy(t) end
    end)
  end,
  modules = function (v)
    if type(v) ~= "table" then return nil end
    for k, t in pairs(v) do
      if type(k) ~= "string" or type(t) ~= "table" then return nil end
    end
    return v
  end,
}, { __index = kinds.check })
check.core_params = check.modules       -- (what is in it: corespec.configure)

-- A value for a message (a table's address would change every run)
local function describe(v)
  if type(v) == "string" then return ("%q"):format(v) end
  if type(v) == "table" or type(v) == "function" then return "a " .. type(v) end
  return tostring(v)
end

-- What a row's values may be, for a warning
local function expect(s)
  local kind = s[2]
  return kinds.expect(s) or ({
    pin = ("a GPIO pin of the header, 1-%d"):format(M.MostPin),
    i2c = ("an I2C address, 0x%02X-0x%02X"):format(M.I2CAddresses[1], M.I2CAddresses[2]),
    ip = "an IP address (\"a.b.c.d\")",
    thru = ("a list (%d at most) of { from = , to = }"):format(limit("ThruRoutes")),
    cc_map = "{ [CC] = \"setting\", \"tgN.setting\", \"action:NAME\" or { click = \"action\", ... }, ... } (CC 0-119)",
    nrpn_map = "{ [\"MSB:LSB\"] = \"setting\" or \"tgN.setting\", ... } (0:0 to 127:126)",
    route = ("a list (%d at most) of { effect = , from = , to = } (or { effect, from, to })"):format(limit("MaxRouteSteps")),
    panes = ("a list (%d at most) of panes, { name = , kind = , x = , y = , w = , h = , ... }")
            :format(limit("MaxPanes")),
    buttons = "a list of " .. describe_fields(M.ButtonFields) .. " (a trigger at least)",
    encoders = ("a list (%d at most) of "):format(limit("MaxEncoders"))
               .. describe_fields(M.EncoderFields),
    pad_bindings = "{ button = \"action\", \"note:N\", \"cc:N\" or false, [\"held+button\"] = ... }",
    modules = "{ module = { Name = value, ... }, ... }",
    core_params = "{ parameter = { label = , init = , min = , max = , step = , hide = }, ... }",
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

-- The paths of the file's values that are not settings
local function unknown(root, known)
  local found = {}
  local function walk(t, prefix)
    for k, v in pairs(t) do
      local path = prefix .. tostring(k)
      if known[path] == "group" then
        if type(v) == "table" then
          walk(v, path .. ".")
        else
          found[#found + 1] = path
        end
      elseif not known[path] and type(v) ~= "function" then
        found[#found + 1] = path
      end
    end
  end
  walk(root, "")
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

-- What a settings file wrote that is lost, into warnings: names without
-- quotes, which are nil in Lua (unset: { name = true }), and settings in env
-- (new_env's sections; replaced: { name, table } each, those the file had till then) that
-- a section's whole table below them replaced in root
local function lost(root, env, replaced, unset, warnings)
  for name in pairs(unset) do
    name = name:gsub("[^%w%p]", "")             -- (curly quotes are letters of a name to LuaJIT)
    warnings[#warnings + 1] = ("%s: no such name, so nothing is set by it (a text needs quotes: \"%s\")"):format(name, name)
  end
  for name, t in pairs(env) do          -- (a file that returns its table)
    if type(t) == "table" and root[name] ~= t then replaced[#replaced + 1] = { name, t } end
  end
  local olds = {}                       -- [section] = its tables that were replaced
  for _, r in ipairs(replaced) do
    olds[r[1]] = olds[r[1]] or {}
    table.insert(olds[r[1]], r[2])
  end
  for _, s in ipairs(M.schema) do
    local section, path = s[1]:match("^([%w_]+)%.(.+)$")
    for _, old in ipairs(section and olds[section] or {}) do
      local v = type(old) == "table" and lookup(old, path) or nil
      if v ~= nil and not same(v, s[3]) and not same(lookup(root, s[1]), v) then
        warnings[#warnings + 1] = ("%s: set above its section's table, which replaces it: put it at the file's end"):format(s[1])
        break
      end
    end
  end
end

-- Runs a settings file. Returns its table, or nil and an error message
-- (nil, nil if there is no such file), the file's text, and what it wrote
-- that is lost (warnings). text: in place of the file's
local function run(path, platform, text)
  text = text or datafile.read(path)
  if not text then return nil, nil end
  local pf = {}
  for k, v in pairs(platform or {}) do pf[k] = v end
  local env, unset, warnings = new_env(), {}, {}
  local replaced, own = {}, {}
  for _, s in ipairs(M.schema) do own[s[1]] = type(s[3]) == "table" and lookup(env, s[1]) or nil end
  local root, err = datafile.run(text, path, env, {
    replaced = function(name, old) replaced[#replaced + 1] = { name, old } end,
    lib = { platform = pf },
    unset = function(name) unset[tostring(name)] = true end,
  })
  if root then
    lost(root, env, replaced, unset, warnings)
    for path, t in pairs(own) do        -- (a default's table that the file left alone: not given)
      if lookup(root, path) == t and same(t, M.default(path)) then set(root, path, nil) end
    end
  end
  return root, err, text, warnings
end

-- Each display's size in characters when display.columns or .rows is nil:
-- [type] = function(settings) -> { columns, rows }
M.DisplaySizes = {
  none = function () return { 16, 2 } end,
  hd44780 = function () return { 16, 2 } end,
  ssd1306 = function (c)                -- (a 6x8 font, double height)
    return { math.min(20, math.floor(c.ssd1306.width / 6)), math.floor(c.ssd1306.height / 16) }
  end,
  st7789 = function (c)         -- (an 8x16 font, doubled unless small_font)
    local s = c.st7789
    local width = (s.rotation == 90 or s.rotation == 270) and s.height or s.width
    return { math.min(40, math.floor(width / (s.small_font and 8 or 16))), 2 }
  end,
}

-- The most columns and rows a display can have, by display.type (one not
-- here: the settings' ranges)
M.DisplayMost = {
  hd44780 = function() return { 40, 4 } end,
  ssd1306 = function(c) return { 20, math.floor(c.ssd1306.height / 16) } end,
  st7789 = function(c)          -- (its size's columns: M.DisplaySizes)
    local s = c.st7789
    local height = (s.rotation == 90 or s.rotation == 270) and s.width or s.height
    return { M.DisplaySizes.st7789(c)[1], math.max(math.floor(height / (s.small_font and 16 or 32)), 1) }
  end,
}

M.BoardDir = "SD:/boards"
-- The settings of board preset name (a settings file), or nil
local function board_settings(name, platform, warnings)
  if type(name) ~= "string" then return nil end -- (the row's check warns)
  if not name:match("^[%w_%-]+$") then
    warnings[#warnings + 1] = ("board: %q is not a board's name"):format(name)
    return nil
  end
  local path = M.BoardDir .. "/" .. name .. ".lua"
  local root, err = run(path, platform)
  if not root then
    warnings[#warnings + 1] = ("board: %s %s"):format(path, err and "cannot be used: " .. err or "is not there")
    return nil
  end
  for _, p in ipairs(unknown(root, known_paths())) do
    if p ~= "board" then warnings[#warnings + 1] = ("%s: %s: not a setting"):format(path, p) end
  end
  -- (the mode is worked out before the board is read, and the way back from one goes past the file)
  if type(root.boot) == "table" and root.boot.mode ~= nil then
    warnings[#warnings + 1] = path .. ": boot.mode: not a board's to set (put it in minidexed.lua): left out"
    root.boot.mode = nil
  end
  return root
end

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
-- (The table is configschema.lua's, which documents the defaults by it.)
M.ModelDefaults = schema.ModelDefaults

-- The defaults for platform (a model with none: the nearest older one)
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

-- A number that is 0 (off) or least at the least (CKernel and CLuaEngine
-- hold them to it too)
local function off_or(path, least)
  return function(c, platform, warnings)
    local v = lookup(c, path)
    if v > 0 and v < least then
      warnings[#warnings + 1] = ("%s: %s is not 0 (off), or %d or more: %d is used"):format(path, tostring(v), least, least)
      set(c, path, least)
    end
  end
end

-- A choice's place in its row's choices, from 0 (C++'s number for it)
local function place_of(c, path)
  local value = lookup(c, path)
  for i, name in ipairs(M.row(path).choices) do
    if name == value then return i - 1 end
  end
end

-- The settings whose default (when the file leaves them nil) depends on
-- the platform or on other settings, and their checks against the
-- platform: { path, function(settings, platform, warnings, whose) },
-- in order, after every row is read (whose: { [path] = the layer that gave
-- the value })
M.Derived = {
  { "lua.watchdog_stop", off_or("lua.watchdog_stop", 100) },    -- (less stops what is only slow; ms, not s)
  { "lua.watchdog_hardware", off_or("lua.watchdog_hardware", 5) },      -- (less is over before the main loop's next kick)
  { "lua.late_note", off_or("lua.late_note", 20) },             -- (ordinary passes take some ms: each would lose notes)
  -- the hostname as a DNS label (letters, digits, -): DHCP and mDNS take no
  -- other (a space or "!" was kept: D-O11)
  { "network.hostname", function(c, platform, warnings)
    local h = c.network.hostname
    if h == nil or h == "" then c.network.hostname = M.default("network.hostname") return end
    local fixed = h:gsub("%.local$", ""):gsub("[^%w%-]", "-")
    if fixed == "" then fixed = M.default("network.hostname") end
    if fixed ~= h then
      warnings[#warnings + 1] = ("network.hostname: %q has characters a name on the network cannot: %q")
        :format(h, fixed)
      c.network.hostname = fixed
    end
  end },
  { "network.ip_address", function(c, platform, warnings)
    if c.network.dhcp and c.network.ip_address then
      warnings[#warnings + 1] = "network.ip_address: not used, as network.dhcp is true (for a fixed address: network.dhcp = false)"
    end
  end },
  -- the sample rate: the file's, the preset's (resolve), else 48 kHz. HDMI
  -- has only its own (M.HdmiRates: another halted the kernel, at each boot),
  -- and so has a Pi 5's I2S (another gave no sound)
  { "sound.sample_rate", function(c, platform, warnings)
    local sound = c.sound
    if sound.sample_rate == nil then sound.sample_rate = M.SampleRate end
    local rates = sound.device == "hdmi" and M.HdmiRates
      or sound.device == "i2s" and platform.Model == 5 and M.Pi5DacRates
    if not rates then return end
    local nearest = rates[1]
    for _, rate in ipairs(rates) do
      if math.abs(rate - sound.sample_rate) < math.abs(nearest - sound.sample_rate) then nearest = rate end
    end
    if nearest == sound.sample_rate then return end
    warnings[#warnings + 1] = ("sound.sample_rate: %s has no %s Hz: %d is used")
      :format(rates == M.HdmiRates and "HDMI" or "a Pi 5's I2S", tostring(sound.sample_rate), nearest)
    sound.sample_rate = nearest
  end },
  -- any number of TGs from 1 to the platform's most
  { "engine.tone_generators", function(c, platform, warnings)
    local engine = c.engine
    local tgs = engine.tone_generators
    local most = platform.AllToneGenerators
    -- (kept to the range, as the docs say: it fell back to the default, DOC-D7)
    if tgs ~= nil and (tgs < 1 or tgs > most) then
      warnings[#warnings + 1] = (most == 1 and "engine.tone_generators: %s is not 1"   -- (%s: 1e300, F12)
        or "engine.tone_generators: %s is not 1 to %d: %d"):format(tostring(tgs), most, most)
      tgs = tgs < 1 and 1 or most
    end
    engine.tone_generators = tgs or math.min(M.model_defaults(platform).tone_generators, most)
  end },
  -- the oversampling: a power of 2 (else the one below)
  { "engine.oversampling", function(c, platform, warnings)
    local engine = c.engine
    local n = engine.oversampling or 1
    local power = 1
    while power * 2 <= n do power = power * 2 end
    if power ~= n then
      warnings[#warnings + 1] = ("engine.oversampling: %s is not 1, 2, 4, 8, 16 or 32: %d is used"):format(tostring(n), power)
    end
    engine.oversampling = power
  end },
  -- polyphony: the notes per TG (a performance can set a TG's own); by
  -- default fewer for many TGs or oversampled (M.default_polyphony)
  { "engine.polyphony", function(c, platform, warnings)
    local engine = c.engine
    -- (0 is the default, as a performance's polyphony: it gave one note
    -- per TG; more than the most is kept to it: DOC-D7)
    if engine.polyphony == 0 then engine.polyphony = nil end
    if engine.polyphony ~= nil and engine.polyphony > platform.MaxNotes then
      warnings[#warnings + 1] = ("engine.polyphony: %s is more than %d: %d")
        :format(tostring(engine.polyphony), platform.MaxNotes, platform.MaxNotes)
      engine.polyphony = platform.MaxNotes
    end
    engine.polyphony = engine.polyphony or M.default_polyphony(platform, engine.tone_generators, engine.oversampling)
  end },
  -- the 8 channels of four I2S DACs: only a Pi 5 has the lanes, and each
  -- of the 8 TGs goes to its own channel
  { "sound.quad_dac_8chan", function(c, platform, warnings)
    local sound = c.sound
    if not sound.quad_dac_8chan then return end
    local why = platform.Model ~= 5 and "only a Pi 5 has it"
      or sound.device ~= "i2s" and "sound.device is not i2s"
      or c.engine.tone_generators ~= 8 and "it needs 8 tone generators"
    if why then
      warnings[#warnings + 1] = ("sound.quad_dac_8chan: %s: not used"):format(why)
      sound.quad_dac_8chan = false
    end
  end },
  -- the audio chunk: by the device and the core count. One given is held
  -- to a whole number of blocks a channel (a TG renders whole blocks: the
  -- rest of the last was lost, its pitch was off and it clicked), and to
  -- HDMI's 384 (Circle's assert stops the kernel)
  { "sound.chunk_size", function(c, platform, warnings, whose)
    local sound = c.sound
    -- (a preset's is for stereo PWM or I2S: HDMI and the 8 channels keep theirs)
    if whose["sound.chunk_size"] == "preset" and (sound.device == "hdmi" or sound.quad_dac_8chan) then
      sound.chunk_size = nil
    end
    if sound.chunk_size then
      local unit = sound.device == "hdmi" and M.HdmiChunkUnit
        or (platform.BlockFrames or Pi1.BlockFrames) * (not platform.MultiCore and 1 or sound.quad_dac_8chan and 8 or 2)
      local size = math.floor(sound.chunk_size / unit + 0.5) * unit
      size = math.min(math.max(size, unit), math.floor(M.row("sound.chunk_size").max / unit) * unit)
      -- (Circle asserts that the device's queue, two chunks, is a second at
      -- most: the most frames at the least rate are)
      if size ~= sound.chunk_size then
        warnings[#warnings + 1] = ("sound.chunk_size: %d is not a multiple of %d: %d is used")
          :format(sound.chunk_size, unit, size)
        sound.chunk_size = size
      end
      return
    end
    if sound.device == "hdmi" then
      sound.chunk_size = M.HdmiChunkUnit * M.HdmiChunks
    elseif platform.MultiCore then
      sound.chunk_size = sound.quad_dac_8chan and 1024 or 256   -- 128 per channel
    else
      sound.chunk_size = 1024
    end
  end },
  -- HDMI as a second output: only beside pwm or i2s, in stereo, where
  -- Circle has HDMI sound (not a Pi 5) and on more than one core; nil:
  -- wherever it can be, if the screen is on
  { "sound.also_hdmi", function(c, platform, warnings)
    local sound = c.sound
    if sound.also_hdmi == false then return end
    local why = (sound.device == "hdmi" or sound.device == "null") and ("the device is " .. sound.device)
      or sound.quad_dac_8chan and "quad_dac_8chan has no stereo"
      or platform.Model == 5 and "a Pi 5 has no HDMI sound"
      or not platform.MultiCore and "this Pi has one core"
      or not hdmi_rate(sound.sample_rate) and ("HDMI has no %s Hz"):format(tostring(sound.sample_rate))
    if sound.also_hdmi == nil then
      sound.also_hdmi = not why and c.screen.enabled and true or false
    elseif why then
      warnings[#warnings + 1] = ("sound.also_hdmi: %s: not used"):format(why)
      sound.also_hdmi = false
    end
  end },
  -- an ST7789 needs its D/C pin (none: GPIO 0 was taken, and the screen
  -- stayed blank with no word why)
  { "display.type", function(c, platform, warnings)
    if c.display.type == "st7789" and c.st7789.data == nil then
      warnings[#warnings + 1] = "display: an ST7789 needs st7789.data (its D/C pin): no display"
      c.display.type = "none"
    end
  end },
  -- the display's size (M.DisplaySizes)
  { "display.columns", function(c, platform, warnings)
    local display = c.display
    local size = M.DisplaySizes[display.type](c)
    display.columns = display.columns or size[1]
    display.rows = display.rows or size[2]
    -- (more than it can: Circle's HD44780 driver halted, at every boot, and
    -- an SSD1306's wrote rows over others)
    local most = M.DisplayMost[display.type]
    most = most and most(c) or {}
    for i, name in ipairs { "columns", "rows" } do
      local max = most[i]
      if max and display[name] > max then
        warnings[#warnings + 1] = ("display.%s: %d, but this %s has at most %d (%d used)")
          :format(name, display[name], display.type, max, max)
        display[name] = max
      end
    end
  end },
  -- the SPI bus an ST7789 is on
  { "spi.bus", function(c)
    if c.display.type == "st7789" and c.spi.bus == nil then c.spi.bus = 0 end
  end },
  -- boot.mode as C++ takes it: its place in the schema's choices, from 0; and what the mode has
  { "boot.mode_id", function(c)
    c.boot.mode_id = place_of(c, "boot.mode")
    c.boot.has = bootmodes.has(c.boot.mode)
  end },
  -- and engine.type
  { "engine.type_id", function(c) c.engine.type_id = place_of(c, "engine.type") end },
}

-- The settings of the TG preset name (tgpresets.lua) by path, or nil
local function preset_settings(name, warnings)
  if not name then return nil end       -- (false: none, whatever the board has)
  local found, settings = require("tgpresets").find(name)
  if not found then
    warnings[#warnings + 1] = ("engine.preset: %s is not a preset (%s)")
      :format(describe(name), table.concat(require("tgpresets").names(), ", "))
    return nil
  end
  return settings, found
end

---------------------------------------------------------------------------
-- Where a value comes from

-- The settings in a file's table: { [path] = value }
local function flat(root)
  local values = {}
  for _, s in ipairs(M.schema) do values[s[1]] = lookup(root, s[1]) end
  return values
end

-- The files of releases up to lua-1.6 have every setting, most of them as they came: which
-- of those their owner meant, nobody can tell. With a board named, a value that is the
-- default, or the one the release's card has of its own board (M.CardBoard), is taken out
-- of such a file, so that the board's is used. A file is one if it gives M.WholeList
-- settings their defaults
M.WholeList = 100
M.CardBoard = "luaminidexed"
local function without_shipped(file, board, platform)
  local defaults = 0
  for _, s in ipairs(M.schema) do
    if file[s[1]] ~= nil and same(file[s[1]], s[3]) then defaults = defaults + 1 end
  end
  if defaults < M.WholeList then return end
  local card = file.board ~= M.CardBoard and flat(board_settings(M.CardBoard, platform, {})) or {}
  card["engine.preset"] = nil           -- (not the hardware's: it stays)
  for _, s in ipairs(M.schema) do
    local path = s[1]
    local v = file[path]
    if v ~= nil and path ~= "board" and (same(v, s[3]) or same(v, card[path])) then
      if board[path] ~= nil and not same(v, board[path]) then
        log("%s: %s is as the card came: the board's %s is used", path, describe(v), describe(board[path]))
      end
      file[path] = nil
    end
  end
end

-- v as a value of row s, warned of if it had to be changed; nil if it is not one
local function checked(s, v, warnings)
  local path = s[1]
  local value, kept = check[s[2]](v, s)
  if kept == true and s.strict then value = nil end
  if value == nil then
    warnings[#warnings + 1] = ("%s: %s is not %s"):format(path, describe(v), expect(s))
  elseif type(kept) == "string" then            -- (items left out: list_of, cc_map)
    warnings[#warnings + 1] = ("%s: %s left out, not valid (the rest is used); the form: %s")
      :format(path, kept, expect(s))
  elseif kept then
    warnings[#warnings + 1] = ("%s: %s is not %s: %s"):format(path, describe(v), expect(s), describe(value))
  end
  return value
end

-- Whether v, for row s, says "none": false, for a setting that may have no value (one with no
-- default) and is no switch. (nil would be: not given, and a pin of the board's stayed)
local function is_none(s, v) return v == false and s[3] == nil and s[2] ~= "bool" end

-- Row s's value, and whose it is. layers: { { name, { [path] = value } }, ... }, the lowest first
local function value_of(s, layers, warnings)
  for i = #layers, 1, -1 do
    local whose, v = layers[i][1], layers[i][2][s[1]]
    if is_none(s, v) then return nil, whose end
    if v ~= nil then v = checked(s, v, warnings) end
    if v ~= nil then return copy(v), whose end
  end
  return copy(s[3]), "default"
end

-- held: { [path] = value } that no file, board or preset changes
local function resolve(root, platform, warnings, held)
  root = root or {}
  platform = platform or Pi1
  platform_now = platform
  local file = flat(root)
  local board = board_settings(file.board, platform, warnings)
  if board then
    board = flat(board)
    board.board = nil
    without_shipped(file, board, platform)
  end
  local named = file["engine.preset"]
  if named == nil and board then named = board["engine.preset"] end
  local preset, preset_name = preset_settings(named, warnings)
  local layers = { { "board", board or {} }, { "preset", preset or {} }, { "file", file }, { "held", held or {} } }
  local c, whose = {}, {}
  for _, s in ipairs(M.schema) do
    local path, value = s[1]
    value, whose[path] = value_of(s, layers, warnings)
    set(c, path, value)
    if preset and preset[path] ~= nil and file[path] ~= nil and file[path] ~= preset[path] then     -- (noted, not a problem)
      log("%s = %s, not engine.preset %s's %s", path, describe(file[path]), preset_name, describe(preset[path]))
    end
  end

  asked[c] = {}
  for _, path in ipairs(Yielding) do asked[c][path] = copy(lookup(c, path)) end
  for _, d in ipairs(M.Derived) do d[2](c, platform, warnings, whose) end
  controls_pins(c, warnings)

  for _, path in ipairs(unknown(root, known_paths())) do
    warnings[#warnings + 1] = ("%s: not a setting"):format(path)
  end
  return c
end

-- Whether the wiring is looked at for its owner (pinsafe.lua), by settings c
function M.pinsafe_on(c)
  if c.debug.walkthrough then return true end           -- (it begins with that)
  if c.debug.pinsafe ~= nil then return c.debug.pinsafe end
  return c.debug.demo
end

-- Keeps a copy of a settings file that ran (its text), for when a later
-- one does not
local function keep(text, backup)
  if datafile.read(backup) ~= text then
    local ok, err = datafile.write(backup, text)
    if not ok then log.warn("cannot write %s: %s", backup, tostring(err)) end
  end
end

-- The system's settings file that ran is copied to M.LastGood by M.keep:
-- at once, or, for the boot's (C++ loads it before main.lua runs), once
-- the boot is over (main.lua), which saves reading M.LastGood (about
-- 13 ms on a Pi 4) while the boot waits for it
local unkept, booted = nil, false

-- The path of a table in v that contains itself ("modules.x.y"), or nil:
-- such settings cannot be copied or resolved (a stack overflow)
local function cycle(v, path, open)
  if type(v) ~= "table" then return nil end
  if open[v] then return path end
  open[v] = true
  for k, x in pairs(v) do
    local found = cycle(x, path == "" and tostring(k) or path .. "." .. tostring(k), open)
    if found then return found end
  end
  open[v] = nil
  return nil
end

function M.keep()
  booted = true
  local text = unkept
  unkept = nil
  if text then keep(text, M.LastGood) end
end

-- What the sound runs with ({ sample_rate, chunk_size, quad_dac_8chan }): the settings'
-- as the boot had them. Later ones (config.set, a file read by a full reset) are the
-- next boot's
local sound_now = nil

-- An audio chunk: its frames (samples per channel), and the us it plays for: the time to
-- render it in. Of the system's settings (M.current), as it runs now; of other resolved
-- settings, as it would be with them
function M.audio_chunk(cfg)
  local s = cfg == M.current and sound_now or cfg.sound
  local frames = s.chunk_size / (s.quad_dac_8chan and 8 or 2)
  return frames, frames * 1e6 / s.sample_rate
end

-- What this boot's mode holds, [path] = value: nobody sets it while it runs (accept)
local held_now = {}

-- The settings scripts set: [path] = { owner, value, replaced = the one it
-- was set over }, the last of them without an owner: what it was before
local scripted = {}
local for_now = {}              -- [path] = true: set by M.set_for_now

-- This boot's mode: the one asked for, else the settings file's own (own: in a safe
-- boot, which may use other settings), else that of root; nil: none is set, or it is
-- not valid (resolve says so)
local function boot_mode(root, own, platform, warn)
  local function mode_of(t)
    local boot = type(t) == "table" and t.boot
    local mode = type(boot) == "table" and boot.mode
    mode = type(mode) == "string" and mode:lower()
    for _, name in ipairs(bootmodes.names()) do
      if name == mode then return mode end
    end
  end
  -- (a file that was read and has none means normal)
  local mode = platform.BootMode or own and (mode_of(own) or "normal") or mode_of(root)
  if mode and mode ~= "normal" and platform.CanLock == false then
    warn("boot", ("boot.mode %s: not used: the card stays writable. A request to unlock it is kept in "
      .. "RAM through a reboot, and this Pi's was not: reboot to try again"):format(mode))
    mode = "normal"
  end
  return mode
end

-- Loads a settings file. Returns the resolved settings, and an error
-- message or nil. Warnings are logged, and kept in M.warnings; the
-- settings file's (M.File) are problems too (fault.warn: the menu's
-- Problems, without a serial console).
function M.load(path, platform)
  platform = platform or M.platform
  M.platform = platform         -- for later loads (tests)
  local system = path == M.File
  local function warn(file, text)
    if system then
      require("fault").warn(file:match("[^/]*$"), text)
    else
      log.warn("%s: %s", file, text)
    end
  end

  local level = system and platform.SafeLevel or 0
  local root, err, text, gone
  if system then unkept = nil end     -- (an earlier load's: this one replaces it)
  if level >= 3 then
    root, text = {}, nil        -- (every default)
  elseif level >= 1 then
    root = run(M.LastGood, platform)
    if root then
      path = M.LastGood
    else
      root, err, text, gone = run(path, platform)
    end
  else
    root, err, text, gone = run(path, platform)
  end
  if level >= 1 then
    text = nil                  -- (not kept as the last good settings)
    warn(path:match("[^/]*$"), ("a safe boot (level %d): %s"):format(level,
      level >= 3 and "every setting's default" or path == M.LastGood
        and "the last good settings" or "no last good settings: these"))
  end
  if system and text == "" then
    -- 0 bytes is what a write cut short (a card pulled, the power cut)
    -- leaves on FAT: not kept as the last good one, which is used instead
    root, err = nil, "it is empty (0 bytes)"
  end
  local looped = root and cycle(root, "", {})
  if looped then
    root, err = nil, ("%s contains itself"):format(looped)
  end
  local good = root ~= nil
  local used = path
  if not root then
    if err then
      warn(path, "cannot be used: " .. err)
    else
      log("no %s, using the defaults", path)
      local ini = path:gsub("%.lua$", ".ini")
      local f = ini ~= path and io.open(ini, "rb")
      if f then
        f:close()
        warn(ini, "is not read any more: convert it with tools/ini2lua.py")
      end
    end
    if system then
      root = run(M.LastGood, platform)
      if root and cycle(root, "", {}) then root = nil end
      if root then
        used, gone = M.LastGood, nil
        if err then
          log.warn("using %s", M.LastGood)
        else                                    -- (deleted, or renamed by an editor)
          warn(path, "is not there: the last good settings are used (minidexed.last-good.lua)")
        end
      end
    end
  end

  local held, mode_held = {}, {}        -- (what derives from them follows: resolve)
  if system then
    local own = level >= 1 and run(M.File, platform) or nil
    root = root and copy(root) or {}
    local mode = boot_mode(root, own, platform, warn)
    if mode then
      root.boot = type(root.boot) == "table" and root.boot or {}
      root.boot.mode = mode
      held, mode_held = bootmodes.held(mode), bootmodes.held(mode)
    end
    if own then
      -- the reset button's pin is the file's: C++ keeps this boot's for the
      -- next power-on (the last good one's, a pin low for good, made every
      -- boot a safe one, whatever the file said)
      root.reset_button = type(root.reset_button) == "table" and root.reset_button or {}
      root.reset_button.pin = lookup(own, "reset_button.pin")
    end
  end
  if level >= 2 then
    for _, path in ipairs(M.SafeOff) do held[path] = false end
  end
  -- (after a Lua reset: what was found at power on. The pins are not tried again, as
  -- their devices have them)
  local started = system and rawget(_G, "_NATIVE") and rawget(_G, "MINIDEXED_START")
  if started and started ~= 1 then require("pinguard").recall() end
  local warnings = {}
  local c = resolve(root, platform, warnings, held)
  -- At power on, before any device has its pins: the wiring looked at, by those
  -- that need the hardware (not the host's tools). An error there costs nothing
  if started == 1 then
    M.current = c
    local ok, again = pcall(function() return require("pinguard").boot(c) end)
    if not ok then warn("wiring", "pinguard: " .. tostring(again)) end
    if ok and again then c = resolve(root, platform, {}, held) end
    M.current = c
    if level == 0 and M.pinsafe_on(c) then
      local ran, why = pcall(function() require("pinsafe").survey(c) end)
      if not ran then warn("wiring", "pinsafe: " .. tostring(why)) end
    end
  end
  for _, w in ipairs(gone or {}) do warnings[#warnings + 1] = w end
  for _, w in ipairs(warnings) do warn(used, w) end
  M.warnings, M.error = warnings, err

  if system then
    scripted, for_now, held_now = {}, {}, mode_held
    M.current = c       -- the system configuration, for other modules
    M.loaded = copy(c)  -- as the file gave it (M.changes)
    sound_now = platform.Sound or M.loaded.sound
    asked[M.loaded] = copy(asked[c])
    if good and used == path and text and not (gone and gone[1]) then
      unkept = text     -- (only now: it resolved; not one with a slip in it)
      if booted then M.keep() end
    end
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
--                             not valid. value nil: back to the file's; false, for a pin,
--                             an address or another with no default: none.
--                             A script's (hooks.owner_now) goes with it:
--                             when it is unloaded (a System Reset unloads
--                             them all) the setting is what it was, or as
--                             another script set it over or under it. What
--                             boot.mode holds (bootmodes.lua) is refused. One
--                             set since by anyone else (the menus, the
--                             console, a CC) stays.
--   config.get(path)          the value in config.current
--   config.has(capability)    whether boot.mode leaves it on ("scripts": bootmodes.lua)
--   config.default(path)      the default the schema gives (a copy)
--   config.given(path)        what the settings file gives (a copy)
--   config.asked(path)        what is asked for now (a copy), whatever has its place
--   config.set_for_now(path, value)   as config.set, for what was found of the wiring:
--                             config.changes() has it not, so no checkpoint keeps it, and
--                             config.restore() (an undo) leaves it. Until it is set otherwise
--   config.leave_out(pins, why)   what is on these pins left out until the next start, or
--                             (why nil) there again, unless they are shorted
--   config.pin_off(pin)       why nothing may have it until then (shorted, left out), or nil
--   config.append(changes, comment)   { [path] = value } written at the end of the
--                             settings file, checked first: true, or nil and why
--   config.changes()          { [path] = value } of the settings set since
--                             the file was read (checkpoint.lua keeps
--                             them), without what the scripts set
--   config.set_by_scripts()   { [path] = the script } of the settings as a
--                             script set them
--   config.restore(changes)   the settings as changes() gave them, the
--                             others back to the file's (one a script set
--                             stays, and goes back to these with it): a
--                             list of what was not valid
--   config.on_change(paths, fn)   fn(cfg, path) after a setting that
--                             starts with one of paths ("midi.thru",
--                             "reverb") changes: the modules register what
--                             they can apply live (a row live = true needs
--                             none: it is read as it is used), and scripts
--                             what they follow. Every handler that matches
--                             runs, in the order they were added; one that
--                             fails is reported (a script's is removed).
--                             A script's go when it is unloaded.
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
M.row = schema_row              -- a setting's schema row, by path (nil: none)

-- { paths, fn, owner }. Never changed: a change makes a new list, so that
-- a handler may add or remove some while they run
local handlers = {}

function M.on_change(paths, fn)
  if type(paths) == "string" then paths = { paths } end
  local new = { unpack(handlers) }
  new[#new + 1] = { paths, fn, owner = hooks.owner_now(), timed = false }
  handlers = new
end

local function without(drop)
  local new = {}
  for _, h in ipairs(handlers) do
    if not drop(h) then new[#new + 1] = h end
  end
  handlers = new
end

-- path is p, or in p ("reverb.level" in "reverb")
local function matches(h, path)
  for _, p in ipairs(h[1]) do
    if path == p or path:find(p, 1, true) == 1 and path:byte(#p + 1) == 46 then return true end
  end
  return false
end

-- Runs every handler of path; true if one of MiniDexed's own applied it
local function changed(path)
  local applied = false
  local list = handlers
  for _, h in ipairs(list) do
    if matches(h, path) then
      applied = applied or h.owner == nil
      if not hooks.call(h, "config " .. path, h[2], M.current, path) and h.owner then
        without(function(o) return o == h end)
      end
    end
  end
  return applied
end

function M.get(path)
  return lookup(M.current or {}, path)
end

-- Whether this boot has a part of MiniDexed that boot.mode may leave out (bootmodes.lua's
-- names; without settings, or with none of that name, it has)
function M.has(capability)
  local has = lookup(M.current or {}, "boot.has")
  return not has or has[capability] ~= false
end

-- A setting as the settings file has it (a copy), whatever took its place since: a
-- pin that something else has, one a script set
function M.given(path)
  return copy(given(M.loaded, path))
end

-- A setting as it is asked for now (a copy), whatever has taken its place
function M.asked(path)
  return copy(given(M.current, path))
end

-- changes, { [path] = value }, written at the end of the settings file, each on a line
-- (the last one of a setting stands); the file as it was is kept beside it (M.Before).
-- The new text is run and checked first, and not written if it brings a warning that the
-- old one had not: true, or nil and why not
M.Before = "SD:/minidexed.before.lua"
function M.append(changes, comment)
  local text, why = datafile.read(M.File)
  if not text then return nil, why or M.File .. " is not there" end
  local paths, lines = {}, { "", "-- " .. comment }
  for path in pairs(changes) do paths[#paths + 1] = path end
  table.sort(paths)
  for _, path in ipairs(paths) do
    local v = changes[path]
    lines[#lines + 1] = ("%s = %s"):format(path, type(v) == "table" and datafile.serialize(v) or datafile.value_text(v))
  end
  local new = text:gsub("%s*$", "\n") .. table.concat(lines, "\n") .. "\n"
  local root, err = run(M.File, platform_now, new)
  if not root then return nil, "the settings file cannot be added to: " .. tostring(err) end
  local warnings, before, known = {}, {}, {}
  local bad, out = M.pins_bad, left_out
  M.pins_bad, left_out = {}, {}         -- (what is left out now is there at the next start)
  local c = resolve(root, platform_now, warnings)
  resolve(run(M.File, platform_now, text) or {}, platform_now, before)
  M.pins_bad, left_out = bad, out
  for _, w in ipairs(before) do known[w] = true end
  local wrong
  for _, w in ipairs(warnings) do wrong = wrong or not known[w] and w end       -- (two on one pin, say)
  for _, path in ipairs(paths) do
    local v = given(c, path)
    if not wrong and not same(v, changes[path]) and not (v == nil and is_none(M.row(path), changes[path])) then wrong = path .. ": cannot be set at the end of the settings file" end
  end
  controls_pins(M.current, {}, M.loaded)        -- (pins_used is the last resolved settings': these)
  if wrong then return nil, wrong end
  local ok
  ok, why = datafile.write(M.Before, text)
  if ok then ok, why = datafile.write(M.File, new) end
  if not ok then return nil, why end
  for _, path in ipairs(paths) do       -- (the file has them now)
    if yielding[path] then asked[M.loaded][path] = copy(given(c, path)) end
    set(M.loaded, path, copy(given(c, path)))
    for_now[path] = nil
  end
  return true
end

-- A setting's default (a copy), as the schema has it
function M.default(path)
  local s = schema_row(path)
  return s and copy(s[3])
end

-- value for the setting of row s as the file's would be checked, nil the
-- file's: true and the value, or nil and why
local function accept(s, value)
  local path = s[1]
  if value == nil then return true, copy(given(M.loaded, path)) end
  local none = is_none(s, value)
  local looped = type(value) == "table" and cycle(value, path, {})
  if looped then return nil, ("%s contains itself"):format(looped) end
  local v, kept
  if not none then v, kept = check[s[2]](value, s) end
  if v == nil and not none then
    return nil, ("%s: %s is not %s"):format(path, describe(value), expect(s))
  elseif type(kept) == "string" then          -- (as load warns)
    log.warn("%s: %s left out, not valid (the rest is used)", path, kept)
  elseif kept then
    log.warn("%s: %s is not %s: %s", path, describe(value), expect(s), describe(v))
  end
  local hold = held_now[path]
  if hold ~= nil and not same(v, hold) and not (v == nil and is_none(s, hold)) then
    return nil, ("%s: held by boot.mode %s"):format(path, M.get("boot.mode"))
  end
  return true, v
end

-- The settings that give way, worked out again from what was asked for;
-- returns the paths of those that changed
local function yield_again()
  local c, warnings, was = M.current, {}, {}
  for _, path in ipairs(Yielding) do
    was[path] = lookup(c, path)
    set(c, path, copy(asked[c][path]))
  end
  for _, d in ipairs(M.Derived) do
    if d[1] == "display.columns" then d[2](c, platform_now, warnings) end
  end
  controls_pins(c, warnings, M.loaded)
  for _, w in ipairs(warnings) do log.warn("%s", w) end
  local other = {}
  for _, path in ipairs(Yielding) do
    if not same(was[path], lookup(c, path)) then other[#other + 1] = path end
  end
  return other
end

-- Puts a checked value in config.current: true if it applied at once
local function put(path, v)
  local section = path:match("^[^.]+")
  if yielding[path] then asked[M.current][path] = copy(v) else set(M.current, path, v) end
  local others = {}
  if yielding[path] or M.DisplayPins[section] or path == "display.type" then others = yield_again() end
  local applied = changed(path) or schema_row(path).live
  for _, other in ipairs(others) do             -- (the LEDs first: they let their pins go)
    if other ~= path then changed(other) end
  end
  return applied
end

-- What uses these pins (a control, an LED) is left out until the next start: why says so;
-- nil: not any more
function M.leave_out(pins, why)
  for _, pin in ipairs(pins) do left_out[pin] = why end
  for _, path in ipairs(yield_again()) do changed(path) end
end

local function before_scripts(node)
  while node.replaced do node = node.replaced end
  return node
end

-- config.set by owner (nil: not a script)
local function assign(path, value, owner)
  local s = schema_row(path)
  if not s then return nil, ("%s: not a setting"):format(tostring(path)) end
  if not M.current then return nil, "no settings loaded" end
  local ok, v = accept(s, value)
  if not ok then return nil, v end
  if owner then
    local top = scripted[path] or { value = given(M.current, path) }
    if top.owner ~= owner then
      top = { owner = owner, replaced = util.unstack(top, owner) }
      scripted[path] = top
    end
    top.value = v
  else
    scripted[path], for_now[path] = nil, nil
  end
  return put(path, v) and "live" or "reboot"
end

function M.set(path, value)
  return assign(path, value, hooks.owner_now())
end

function M.set_for_now(path, value)
  local how, why = assign(path, value)
  if how then for_now[path] = true end
  return how, why
end

-- A script goes: its handlers, and the settings it set
hooks.on_release("config", function(owner)
  without(function(h) return h.owner == owner end)
  local mine = {}
  for path, top in pairs(scripted) do
    if top.owner == owner then mine[#mine + 1] = path else util.unstack(top, owner) end
  end
  table.sort(mine)
  for _, path in ipairs(mine) do
    local top = util.unstack(scripted[path], owner)
    if top then                 -- (nil: set by a handler of one before it)
      put(path, top.value)      -- (first: if it is stopped, a release again does it)
      top = util.unstack(scripted[path], owner)
      scripted[path] = top and top.owner and top or nil
    end
  end
end)

function M.set_by_scripts()
  local out = {}
  for path, top in pairs(scripted) do out[path] = top.owner end
  return out
end

function M.changes()
  local out = {}
  if not (M.current and M.loaded) then return out end
  for _, s in ipairs(M.schema) do
    local path, now = s[1], nil
    if scripted[path] then now = before_scripts(scripted[path]).value else now = given(M.current, path) end
    if not for_now[path] and not same(now, given(M.loaded, path)) then
      if now == nil then out[path] = false else out[path] = copy(now) end       -- (is_none)
    end
  end
  return out
end

function M.restore(changes)
  local problems = {}
  local function back(path, value)
    local ok, v
    if scripted[path] then
      ok, v = accept(schema_row(path), value)
      if ok then before_scripts(scripted[path]).value = v end
    else
      ok, v = assign(path, value)
    end
    if not ok then problems[#problems + 1] = v end
  end
  for path in pairs(M.changes()) do
    if changes[path] == nil then back(path, nil) end
  end
  for path, v in pairs(changes) do if not for_now[path] then back(path, v) end end
  return problems
end

-- The resolved settings of a table (as a settings file gives it), for tests
-- and scripts: M.resolve(root[, platform]) -> settings, warnings
function M.resolve(root, platform)
  local warnings = {}
  return resolve(root, platform or M.platform, warnings), warnings
end

return M
