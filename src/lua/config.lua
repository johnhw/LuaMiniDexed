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
-- (CControlEncoder::MaxEncoders, controls.encoders), MaxPanes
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
-- if there are any, with the settings of "safe = 1" (configschema.lua) turned off (a USB audio interface may
-- have come since they were good; the card is not put in RAM, whatever the mode); 2, those too, with those of "safe = 2" turned off (what could
-- have taken the boot down: the network, the HDMI screen); 3, every
-- setting's default, all of these off too. Nothing is kept as the last good
-- settings then.
--
-- The boot's mode (boot.mode: src/support/bootmode.h): platform.BootMode is
-- the one asked for this boot, over the file's; platform.CanLock false says
-- that this Pi cannot lock its card (then it is normal, with a problem);
-- platform.CardUnfinished that a sync could not be finished (readonly, with a problem). A
-- safe boot takes the mode (and the reset button's pin) from the file itself,
-- not from the settings it uses: a card is not opened by a crash. What each mode
-- is without is bootmodes.lua's table: the settings that need that (configschema.lua) are held (whatever the file,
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
for name, v in pairs(schema) do M[name] = v end         -- (schema, sections, HardwarePins, Displays, model_defaults, ...)

M.File = "SD:/minidexed.lua"
M.LastGood = "SD:/minidexed.last-good.lua"
M.LastGoodBoard = "SD:/board.last-good.lua"     -- the board's settings that went with it, under a line "-- its name"
M.current = nil                 -- set when M.File is loaded

-- A setting's schema row, by path (nil: none)
local by_path = {}
for _, s in ipairs(M.schema) do by_path[s[1]] = s end
function M.row(path) return by_path[path] end

-- { [setting] = value }: the settings that a boot's mode holds, being without what they need (bootmodes.lua)
function M.held(mode)
  local has, out = bootmodes.has(mode), {}
  for _, s in ipairs(M.schema) do
    if s.needs and not has[s.needs] then
      if s.without == nil then out[s[1]] = false else out[s[1]] = s.without end
    end
  end
  return out
end

M.LogLevels = { off = 0, error = 1, warning = 2, notice = 3, debug = 4 }        -- (md_log_level_set)
-- An encoder's resolution: the transitions of its two pins in a detent
-- (CControlEncoder)
M.EncoderResolutions = { full = 4, half = 2, quarter = 1 }
M.I2CAddresses = { 0x03, 0x77 } -- the 7-bit addresses a device may have (i2c.lua too)

-- The platform when none was given (tests on the host): a Pi 1's, and C++'s
-- limits (above) as they are
local Pi1 = { Model = 1, AllToneGenerators = 1, MaxNotes = 64, MultiCore = false,
              ThruRoutes = 32, MaxEncoders = 16, MaxPanes = 16,
              BlockFrames = 64 }

-- The platform the checks go by: the one resolved last
local platform_now = Pi1
local function limit(name) return platform_now[name] end

-- The longest route: each effect in a route once at most (fxparams.lua: C++'s table)
local route_steps = 0
for _, e in ipairs(require "fxparams") do
  if e.routed then route_steps = route_steps + 1 end
end

---------------------------------------------------------------------------
-- Checking values

local log = util.logger("config")
local copy, same, lookup, set = util.copy, util.same, util.lookup, util.put
local whole = kinds.whole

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

-- Settings that others can take the place of: the controls, the reset button
-- and the LEDs give way to what has their pins, the display to a pin it lacks, its size to what
-- it can show (nil: its own). As asked for, for each resolved
-- settings table ([settings] = { [path] = value }), so that they come back
-- when what took their place goes.
local Yielding = { "display.segments", "display.type", "display.columns", "display.rows", "reset_button.pin", "midi_led.pin", "fault_led.pin",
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
  local used, hw = {}, M.HardwarePins           -- used: [pin] = whose
  local function say(text, ...) warnings[#warnings + 1] = text:format(...) end

  -- The hardware, the first to come first
  local i2s, bus = fixed_by.sound.device == "i2s", fixed_by.spi.bus     -- (bus: a display's or a script's: spi.lua)
  local spi = bus and hw["spi" .. bus]
  local hardware = {
    { "serial MIDI", hw.serial_midi }, { "the I2S DAC", i2s and hw.i2s },
    { "the I2S DAC", i2s and c.sound.quad_dac_8chan and hw.i2s_quad }, { "I2C", i2s and hw.i2c },
    { "SPI " .. tostring(bus), spi },
  }
  for _, p in ipairs(M.display_pins(c)) do hardware[#hardware + 1] = p end
  hardware[#hardware + 1] = { "usb.gadget_pin", { fixed_by.usb.gadget_pin } }
  for _, h in ipairs(hardware) do
    local whose, seen = h[1], {}
    for _, pin in ipairs(h[2] or {}) do
      if seen[pin] then
        say("%s: pin %d is given twice", whose, pin)
      elseif used[pin] and used[pin] ~= whose then
        say("%s: pin %d is also used by %s", whose, pin, used[pin])
      end
      seen[pin], used[pin] = true, used[pin] or whose
    end
  end

  -- Whether setting name can have the pin. shares: whose pins it may have too, with a warning
  local function free(name, pin, shares, else_what)
    local by = used[pin]
    if by and by ~= shares then
      say("%s: pin %d is used by %s (%s)", name, pin, by, else_what or "left out")
      return false
    end
    if by then say("%s: pin %d is also used by %s", name, pin, by) end
    return true
  end

  -- (I2C's pins are taken with any I2S DAC, though many have no I2C: a reset button there, as a Pi's
  -- usual one on pin 3, is only warned of. An LED on a pin that is shorted is not driven,
  -- pinguard.lua's word on it given already; the button is an input)
  -- A segment backpack actually drives the bus. Neither a reset on SCL
  -- nor an LED output may share its lines, even with a DAC also present.
  local shares = "I2C"
  if c.display.segments and c.display.segments[1] then shares = nil end
  for _, g in ipairs { { "reset_button", shares = shares, input = true }, { "midi_led", shares = shares },
                       { "fault_led", else_what = "no fault LED" } } do
    local setting, name = c[g[1]], g[1] .. ".pin"
    local pin = setting.pin
    if pin and (not g.input and M.pin_off(pin) or not free(name, pin, g.shares, g.else_what)) then
      setting.pin = nil
    elseif pin then
      used[pin] = used[pin] or name
    end
  end

  for _, list in ipairs { { "encoders", M.EncoderFields }, { "buttons", M.ButtonFields } } do
    local setting, kept = "controls." .. list[1], {}
    places[setting] = {}
    for i, item in ipairs(c.controls[list[1]] or {}) do
      local pins, ok = {}, true
      for _, f in ipairs(list[2]) do
        local pin = f[2] == "pin" and item[f[1]]
        if pin and ok then
          pins[pin] = ("%s[%d].%s"):format(setting, i, f[1])
          ok = free(pins[pin], pin) and not M.pin_off(pin)      -- (its word on that was given)
        end
      end
      if ok then
        for pin, name in pairs(pins) do used[pin] = name end
        kept[#kept + 1] = item
        places[setting][i] = #kept
      end
    end
    if c.controls[list[1]] then c.controls[list[1]] = kept end
  end
  -- (if nothing else has it. Beside an ST7789, which needs it not, a script may have it)
  local miso = spi and c.display.type ~= "st7789" and hw.spi_miso[bus]
  if miso then used[miso] = used[miso] or "SPI " .. bus .. "'s input" end
  M.pins_used = used            -- (gpio.lua refuses them: E11)
end
M.pins_used = {}                -- pin -> what takes it, as the settings have it
M.pins_bad = {}                 -- pin -> why it is not to be driven, until the next start (pinguard.lua)
local left_out = {}             -- pin -> why it is not used until then (M.leave_out): apart, so that
                                -- what is there again is never one that is shorted

-- Why nothing in the settings may have this pin until the next start, or nil
function M.pin_off(pin) return M.pins_bad[pin] or left_out[pin] end

-- The settings' own kinds: { function(value, row) -> resolved value (and true if it was kept to the
-- range, or what was left out of it), or nil if it is not one; what the values may be, for a
-- warning }. The others are in kinds.lua
local Kinds = {
  pin = { function (v) if is_pin(v) then return v end end, ("a GPIO pin of the header, 1-%d"):format(M.MostPin) },
  i2c = { function (v)
    if whole(v) and v >= M.I2CAddresses[1] and v <= M.I2CAddresses[2] then return v end
  end, ("an I2C address, 0x%02X-0x%02X"):format(M.I2CAddresses[1], M.I2CAddresses[2]) },
  ip = { ip, "an IP address (\"a.b.c.d\")" },
  thru = { function (v)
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
  end, function() return ("a list (%d at most) of { from = , to = }"):format(limit("ThruRoutes")) end },
  nrpn_map = { function (v)       -- lua/nrpn.lua checks the names
    return map_of(v, function(key, name)
      local high, low = tostring(key):match("^(%d+):(%d+)$")
      local n = high and tonumber(high) <= 127 and tonumber(low) <= 127 and tonumber(high) * 128 + tonumber(low)
        or whole(key) and key or -1
      if n >= 0 and n < 16383 and type(name) == "string" and name ~= "" and not name:match("^action:") then
        return name
      end
    end)
  end, "{ [\"MSB:LSB\"] = \"setting\" or \"tgN.setting\", ... } (0:0 to 127:126)" },
  control_map = { function (v)    -- lua/controllers.lua checks the targets
    return map_of(v, function(name, path)
      if type(name) == "string" and type(path) == "string" and path ~= "" then return path end
      if type(name) == "string" and path == false then return false end
    end)
  end, "{ knob1 = \"macro1\", fader1 = \"tg1.volume\", ... } (false: nothing)" },
  cc_map = { function (v)         -- lua/midi.lua checks the names
    return map_of(v, function(cc, t)
      if not (whole(cc) and cc >= 0 and cc <= 119) then return nil end
      if type(t) == "string" and t ~= "" then return t end
      if cc >= 1 and button(t, true) then return copy(t) end    -- (CC 0: no button)
    end)
  end, "{ [CC] = \"setting\", \"tgN.setting\", \"action:NAME\" or { click = \"action\", ... }, ... } (CC 0-119)" },
  route = { function (v)          -- fx.route checks the names
    if type(v) ~= "table" or #v > route_steps then return nil end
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
  end, function()
    return ("a list (%d at most) of { effect = , from = , to = } (or { effect, from, to })"):format(route_steps)
  end },
  segments = { function (v)
    if require("segments.board").valid(v) then return v end
  end, "a list of HT16K33 displays with distinct addresses (docs/segments.md)" },
  panes = { function (v)          -- screen.layout checks each pane
    if type(v) ~= "table" or #v > limit("MaxPanes") or not util.is_list(v) then return nil end
    for _, p in ipairs(v) do
      if type(p) ~= "table" then return nil end
    end
    return v
  end, function()
    return ("a list (%d at most) of panes, { name = , kind = , x = , y = , w = , h = , ... }"):format(limit("MaxPanes"))
  end },
  buttons = { function (v) return list_of(v, button) end, "a list of " .. describe_fields(M.ButtonFields) .. " (a trigger at least)" },
  encoders = { function (v)
    if type(v) ~= "table" or #v > limit("MaxEncoders") then return nil end
    return list_of(v, encoder)
  end, function()
    return ("a list (%d at most) of "):format(limit("MaxEncoders")) .. describe_fields(M.EncoderFields)
  end },
  pad_bindings = { function (v)   -- gamepad.lua checks the actions as they run
    return map_of(v, function(k, t)
      if type(k) ~= "string" or not (k:match("^[%w_]+$") or k:match("^[%w_]+%+[%w_]+$")) then return nil end
      if t == false or type(t) == "string" and t ~= "" then return t end
      if type(t) == "table" and #t > 0 then return copy(t) end
    end)
  end, "{ control = \"action\", \"note:N\", \"chord:N+N\", \"cc:N\", \"bend\", \"aftertouch\" or false, [\"held+button\"] = ... }" },
  modules = { function (v)
    if type(v) ~= "table" then return nil end
    for k, t in pairs(v) do
      if type(k) ~= "string" or type(t) ~= "table" then return nil end
    end
    return v
  end, "{ module = { Name = value, ... }, ... }" },
}
Kinds.core_params = { Kinds.modules[1],          -- (what is in it: corespec.configure)
  "{ parameter = { label = , init = , min = , max = , step = , hide = }, ... }" }

local function check(s, v)
  local kind = Kinds[s[2]]
  return (kind and kind[1] or kinds.check[s[2]])(v, s)
end

-- What a row's values may be, for a warning
local function expect(s)
  local kind = Kinds[s[2]]
  if not kind then return kinds.expect(s) end
  return type(kind[2]) == "function" and kind[2]() or kind[2]
end

-- A value for a message (a table's address would change every run)
local function describe(v)
  if type(v) == "string" then return ("%q"):format(v) end
  if type(v) == "table" or type(v) == "function" then return "a " .. type(v) end
  return tostring(v)
end

-- A choice's place in its row's choices, from 0 (C++'s number for it)
local function place_of(c, path)
  local value = lookup(c, path)
  for i, name in ipairs(M.row(path).choices) do
    if name == value then return i - 1 end
  end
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

M.BoardDir = "SD:/boards"
local board_text                -- the board's settings last read, for M.LastGoodBoard: its name and its file's text
-- The settings of board preset name (a settings file), or nil. With its file gone, or broken, as an update may
-- leave it, those that it had last: without, there is no display to say so, and the sound is on another output.
-- And its text for M.LastGoodBoard, if its file was read
local function board_settings(name, platform, warnings)
  if type(name) ~= "string" then return nil end -- (the row's check warns)
  if not name:match("^[%w_%-]+$") then
    warnings[#warnings + 1] = ("board: %q is not a board's name"):format(name)
    return nil
  end
  local path = M.BoardDir .. "/" .. name .. ".lua"
  local root, err, text = run(path, platform)
  if not root then
    text = nil
    local kept = datafile.read(M.LastGoodBoard)
    if kept and kept:match("^%-%- ([^\n]*)\n") == name then root = run(path, platform, kept) end
    warnings[#warnings + 1] = ("board: %s %s%s"):format(path, err and "cannot be used: " .. err or "is not there",
      root and ": as it was last (board.last-good.lua)" or "")
    if not root then return nil end
  end
  for _, p in ipairs(unknown(root, known_paths())) do
    if p ~= "board" then warnings[#warnings + 1] = ("%s: %s: not a setting"):format(path, p) end
  end
  -- (the mode is worked out before the board is read, and the way back from one goes past the file)
  if type(root.boot) == "table" and root.boot.mode ~= nil then
    warnings[#warnings + 1] = path .. ": boot.mode: not a board's to set (put it in minidexed.lua): left out"
    root.boot.mode = nil
  end
  return root, text and ("-- %s\n%s"):format(name, text)
end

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

-- v as a value of row s, warned of if it had to be changed; nil if it is not one. strict:
-- one out of range is not
local function checked(s, v, warnings, strict)
  local path = s[1]
  local value, kept, not_what = check(s, v)
  if kept == true and strict then value = nil end
  if value == nil then
    warnings[#warnings + 1] = ("%s: %s is not %s"):format(path, describe(v), expect(s))
  elseif type(kept) == "string" then            -- (items left out: list_of, cc_map)
    warnings[#warnings + 1] = ("%s: %s left out, not valid (the rest is used); the form: %s")
      :format(path, kept, expect(s))
  elseif kept then
    warnings[#warnings + 1] = ("%s: %s is not %s"):format(path, describe(v),
      not_what or expect(s) .. ": " .. describe(value))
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
    if v ~= nil then v = checked(s, v, warnings, s.strict) end
    if v ~= nil then return copy(v), whose end
  end
  return copy(s[3]), "default"
end

-- The rows whose value depends on the Pi or on other settings, in the order they are settled:
-- M.First's, then as they are in the schema
local settled
local function rows_to_settle()
  if settled then return settled end
  settled = {}
  local first = {}
  for i, path in ipairs(M.First) do settled[i], first[path] = M.row(path), true end
  for _, s in ipairs(M.schema) do
    if (s.fix or s.init or s.unless) and not first[s[1]] then settled[#settled + 1] = s end
  end
  return settled
end

-- What row s has for v, by its fix, init and unless (configschema.lua says what they are)
local function settle(s, v, c, platform, warnings, whose)
  local function say(text) warnings[#warnings + 1] = ("%s: %s"):format(s[1], text) end
  if v ~= nil and s.fix then
    local text
    v, text = s.fix(v, c, platform, whose or {})
    if text then say(text) end
  end
  local given = v
  if v == nil and s.init then v = s.init(c, platform) end
  local why = v and s.unless and s.unless(c, platform)
  if why then
    if given then say(why) end
    if s[2] == "bool" then v = false else v = copy(s[3]) end
  end
  return v
end

-- held: { [path] = value } that no file, board or preset changes
local function resolve(root, platform, warnings, held)
  root = root or {}
  platform_now = copy(Pi1)
  for name, v in pairs(platform or {}) do platform_now[name] = v end
  platform = platform_now
  local file = flat(root)
  local board
  board, board_text = board_settings(file.board, platform, warnings)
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
  for _, s in ipairs(rows_to_settle()) do
    set(c, s[1], settle(s, lookup(c, s[1]), c, platform, warnings, whose))
  end
  -- The modes as C++ takes them, their places in the choices from 0; and what boot.mode has
  c.boot.mode_id, c.engine.type_id = place_of(c, "boot.mode"), place_of(c, "engine.type")
  c.boot.has = bootmodes.has(c.boot.mode)
  controls_pins(c, warnings)

  for _, path in ipairs(unknown(root, known_paths())) do
    warnings[#warnings + 1] = ("%s: not a setting"):format(path)
  end
  return c, whose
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
  local text, board = unkept, board_text
  unkept = nil
  if not text then return end
  local function both()
    keep(text, M.LastGood)
    if board then keep(board, M.LastGoodBoard) end
  end
  local jobs = package.loaded.jobs      -- (not in the host's tools)
  if not jobs then return both() end
  -- (a minute, or ten, into the playing: beside the main loop)
  jobs.add { kind = "write", where = M.LastGood:match("[^/]*$"), fn = function()
    require("files").beside(both)
    return true
  end }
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
  local frames = s.chunk_size / schema.channels(M.platform, s.quad_dac_8chan)
  return frames, frames * 1e6 / s.sample_rate
end

-- What this boot's mode holds, [path] = value: nobody sets it while it runs (accept)
local held_now = {}

-- What was set over the settings file's since it was read: [path] = { { value = , owner = a
-- script's name, now = true (M.set_for_now's) }, ... }, the last on top. One that is nobody's is
-- the first, as it takes the scripts' away
local over = {}
local origin = {}               -- [path] = the layer its value comes from (value_of), else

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
  -- (half written, C++ locks it whatever the mode is: ramcard.h)
  if platform.CardUnfinished then
    warn("boot", "a sync to the SD card was cut, and could not be finished: the card is read-only (boot.mode readonly), "
      .. "so that nothing gets worse. The next start tries again. If it stays so, copy your files over FTP, look for errors on "
      .. "the card with a computer, and delete its data/sync.dat")
    if not mode or mode == "normal" then mode = "readonly" end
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
      held, mode_held = M.held(mode), M.held(mode)
    end
    if own then
      -- the reset button's pin is the file's: C++ keeps this boot's for the
      -- next power-on (the last good one's, a pin low for good, made every
      -- boot a safe one, whatever the file said)
      root.reset_button = type(root.reset_button) == "table" and root.reset_button or {}
      root.reset_button.pin = lookup(own, "reset_button.pin")
    end
  end
  for _, s in ipairs(M.schema) do
    if s.safe and level >= s.safe then held[s[1]] = false end
  end
  -- (after a Lua reset: what was found at power on. The pins are not tried again, as
  -- their devices have them)
  local started = system and rawget(_G, "_NATIVE") and rawget(_G, "MINIDEXED_START")
  if started and started ~= 1 then require("pinguard").recall() end
  local warnings = {}
  local c, whose = resolve(root, platform, warnings, held)
  -- At power on, before any device has its pins: the wiring looked at, by those
  -- that need the hardware (not the host's tools). An error there costs nothing
  if started == 1 then
    M.current = c
    local ok, again = pcall(function() return require("pinguard").boot(c) end)
    if not ok then warn("wiring", "pinguard: " .. tostring(again)) end
    if ok and again then c = resolve(root, platform, {}, held) end
    M.current = c
    if level == 0 and c.debug.pinsafe then
      local ran, why = pcall(function() require("pinsafe.early").survey(c) end)
      if not ran then warn("wiring", "pinsafe: " .. tostring(why)) end
    end
  end
  for _, w in ipairs(gone or {}) do warnings[#warnings + 1] = w end
  for _, w in ipairs(warnings) do warn(used, w) end
  M.warnings, M.error = warnings, err

  if system then
    over, origin, held_now = {}, whose, mode_held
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
--   config.start_with(path, value)   as config.set, before the modules take their settings (asleft.lua,
--                             in main.lua's boot): none is told. True (also where boot.mode holds
--                             another), or nil and why
--   config.get(path)          the value in config.current
--   config.has(capability)    whether boot.mode leaves it on ("scripts": bootmodes.lua)
--   config.held(mode)         { [setting] = value }: the settings that this mode holds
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
--   config.whose(path)        whose the value is, in words: "the board's", "the script x's"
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
-- STEPS: 1 the file as it is kept beside it, 2 the new one written, 3 what is loaded changed; cut after 1: the old one; retry: from 1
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
    if over[path] and over[path][1].now then table.remove(over[path], 1) end
    if over[path] and not over[path][1] then over[path] = nil end
    origin[path] = "file"
  end
  return true
end

-- A setting's default (a copy), as the schema has it
function M.default(path)
  local s = M.row(path)
  return s and copy(s[3])
end

-- value for the setting of row s as the file's would be checked, nil the
-- file's: true and the value, or nil and why
local function accept(s, value)
  local path = s[1]
  if value == nil then return true, copy(given(M.loaded, path)) end
  local v, warnings = nil, {}
  local looped = type(value) == "table" and cycle(value, path, {})
  if looped then return nil, ("%s contains itself"):format(looped) end
  -- (a copy: the caller may go on writing in its own, and what is written there is not checked)
  value = copy(value)
  if not is_none(s, value) then
    v = checked(s, value, warnings)
    if v == nil then return nil, warnings[1] end
  end
  if not yielding[path] then v = settle(s, v, M.current, platform_now, warnings) end    -- (else yield_again)
  for _, w in ipairs(warnings) do log.warn("%s", w) end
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
  for _, path in ipairs(Yielding) do set(c, path, settle(M.row(path), lookup(c, path), c, platform_now, warnings)) end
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
  if yielding[path] or M.Displays[section] then others = yield_again() end
  local applied = changed(path) or M.row(path).live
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

-- list (one of over's, or nil) without owner's
local function without_owner(list, owner)
  local out = {}
  for _, e in ipairs(list or {}) do
    if e.owner ~= owner then out[#out + 1] = e end
  end
  return out
end

-- config.set by owner (nil: not a script); now: set_for_now
local function assign(path, value, owner, now)
  local s = M.row(path)
  if not s then return nil, ("%s: not a setting"):format(tostring(path)) end
  if not M.current then return nil, "no settings loaded" end
  local ok, v = accept(s, value)
  if not ok then return nil, v end
  local list = owner and without_owner(over[path], owner) or {}
  if owner or value ~= nil then list[#list + 1] = { value = v, owner = owner, now = now } end
  over[path] = list[1] and list
  return put(path, v) and "live" or "reboot"
end

function M.set(path, value) return assign(path, value, hooks.owner_now()) end
function M.start_with(path, value)
  local s = M.row(path)
  if not s then return nil, ("%s: not a setting"):format(tostring(path)) end
  if held_now[path] ~= nil then return true end
  local ok, v = accept(s, value)
  if not ok then return nil, v end
  over[path] = { { value = v } }
  if yielding[path] then
    asked[M.current][path] = copy(v)
    yield_again()
  else set(M.current, path, copy(v)) end
  return true
end
function M.set_for_now(path, value) return assign(path, value, nil, true) end

-- A script goes: its handlers, and the settings it set
hooks.on_release("config", function(owner)
  without(function(h) return h.owner == owner end)
  local mine = {}
  for path, list in pairs(over) do
    if list[#list].owner == owner then mine[#mine + 1] = path else over[path] = without_owner(list, owner) end
  end
  table.sort(mine)
  for _, path in ipairs(mine) do
    local rest = without_owner(over[path], owner)
    if over[path] then          -- (nil: set by a handler of one before it)
      -- (first: if it is stopped, a release again does it)
      if rest[1] then put(path, rest[#rest].value) else put(path, copy(given(M.loaded, path))) end
      rest = without_owner(over[path], owner)
      over[path] = rest[1] and rest
    end
  end
end)

function M.set_by_scripts()
  local out = {}
  for path, list in pairs(over) do out[path] = list[#list].owner end
  return out
end

local Whose = { default = "the default", board = "the board's", preset = "engine.preset's",
                file = "the settings file's", held = "held: boot.mode, or a safe boot" }
function M.whose(path)
  local list = over[path]
  if not list then return Whose[origin[path]] or "the default" end
  local owner = list[#list].owner
  return owner and ("the script %s's"):format(owner) or "set since the start"
end

function M.changes()
  local out = {}
  for path, list in pairs(over) do
    local e = list[1]
    if not e.owner and not e.now and not same(e.value, given(M.loaded, path)) then
      if e.value == nil then out[path] = false else out[path] = copy(e.value) end       -- (is_none)
    end
  end
  return out
end

function M.restore(changes)
  local problems = {}
  local function back(path, value)
    local ok, v
    local list = over[path]
    if list and list[#list].owner then          -- (under what the scripts have set)
      ok, v = accept(M.row(path), value)
      if ok and not list[1].owner then table.remove(list, 1) end
      if ok and value ~= nil then table.insert(list, 1, { value = v }) end
    else
      ok, v = assign(path, value)
    end
    if not ok then problems[#problems + 1] = v end
  end
  for path in pairs(M.changes()) do
    if changes[path] == nil then back(path, nil) end
  end
  for path, v in pairs(changes) do
    if not (over[path] and over[path][1].now) then back(path, v) end
  end
  return problems
end

-- The resolved settings of a table (as a settings file gives it), for tests
-- and scripts: M.resolve(root[, platform]) -> settings, warnings
function M.resolve(root, platform)
  local warnings = {}
  return resolve(root, platform or M.platform, warnings), warnings
end

return M
