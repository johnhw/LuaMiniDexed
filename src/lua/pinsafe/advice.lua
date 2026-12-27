-- advice.lua: what the survey of the header, and what moved on it since, say
-- about the wiring the settings expect: each thing that is wrong, or cannot be
-- told, with what to do about it. Only data in and out: no natives, so that the
-- host test gives it made-up circuits.
--
--   advice.wiring(facts)    a list of findings. facts:
--       cfg       the settings (config.current)
--       used      { [gpio] = whose }: config.pins_used
--       bad       { [gpio] = why }: config.pins_bad
--       led_pins  { [gpio] = "midi_led.pin" or "fault_led.pin" }
--       survey    survey.run's result
--       moved     { [gpio] = changes seen since }: by hand, mostly
--       followed  { [gpio] = those that came after another pin's } (watch.lua)
--       encoders  the encoders, as the settings file has them (nil: cfg's), and left_out
--                 { [slot] = true }: those that something else has a pin of
--       turned    { [slot] = true }: encoders that gave a detent
--       pressed   { [gpio] = true }: buttons and switches pressed
--       taken     { [slot] = { clock, data [, switch], used } }: knobs that turned on pins
--                 nothing used, and are that slot's; used: it has them for now
--       knob      one more such, with no slot left for it
--       serial    { bytes =, errors = }: the serial MIDI input's, or nil
--       dac       true: a DAC answered on I2C as the sound started
--
-- A finding:
--   id      its name, the same each time ("display", "knob 1", ...)
--   level   "bad" (it cannot work so), "check" (it may not: look, or try it),
--           "ok" (it was seen to work) or "info"
--   area    what it is about: "Display", "Menu knob"
--   text    what was found
--   fix     what to do, a list of steps (nil: nothing)
--   short   the text for a small display, if text is long
--   ask     true: short only asks to try it, which the walkthrough does already
--   told    true: something else has made a problem of it already (pinguard.lua,
--           config.lua): not one again
--   use     { [setting] = value }: what would fit this wiring (pinsafe.lua uses a
--           display's for now, and the report has them as lines to copy)

local header = require "pinsafe.header"
local watch = require "pinsafe.watch"

local M = {}

local name, names = header.name, header.names

-- What an I2C address is, mostly: { first, last, what, display = display.type }
M.I2CKinds = {
  { 0x1A, 0x1B, "a WM8960 or WM8731 sound chip", dac = true },
  { 0x20, 0x27, "an LCD's backpack (PCF8574)", display = "hd44780" },
  { 0x3C, 0x3D, "an OLED (SSD1306 or SH1106)", display = "ssd1306" },
  { 0x38, 0x3F, "an LCD's backpack (PCF8574A)", display = "hd44780" },
  { 0x48, 0x4B, "an ADC or a temperature sensor" },
  { 0x4C, 0x4F, "a PCM512x DAC", dac = true },
  { 0x50, 0x57, "a memory chip" },
  { 0x68, 0x69, "a clock chip" },
}
function M.i2c_kind(address)
  for _, k in ipairs(M.I2CKinds) do
    if address >= k[1] and address <= k[2] then return k end
  end
  return { address, address, "a device" }
end

-- The addresses to look for on other pins: a display's if none is on the bus, whether
-- the settings have one or not, and a DAC's if none is there. found: what is on the bus
function M.missing(cfg, found)
  local list, seen, display, dac = {}, {}, false, false
  local function add(a)
    if a and not seen[a] then seen[a] = true list[#list + 1] = a end
  end
  for _, a in ipairs(found) do
    local k = M.i2c_kind(a)
    display, dac = display or k.display ~= nil, dac or k.dac == true
  end
  if not display then
    if cfg.display.type == "hd44780" then add(cfg.hd44780.i2c_address) end
    if cfg.display.type == "ssd1306" then add(cfg.ssd1306.i2c_address) end
    for _, a in ipairs { 0x27, 0x3F, 0x3C, 0x3D, 0x20, 0x26, 0x38 } do add(a) end
  end
  if not dac then
    for _, a in ipairs { 0x4C, 0x4D, 0x4E, 0x4F } do add(a) end
  end
  return list
end

local Ground = "ground (pin 6, 9 or 14, say)"
local Supply = "3.3 V (pin 1 or 17)"
local DisplayNames = { hd44780 = "LCD", ssd1306 = "OLED", st7789 = "SPI display" }

local function hex(a) return ("0x%02X"):format(a) end

---------------------------------------------------------------------------
-- I2C, and what is on it

local function i2c_address(cfg)
  local kind = cfg.display.type
  return kind == "hd44780" and cfg.hd44780.i2c_address or kind == "ssd1306" and cfg.ssd1306.i2c_address or nil
end

-- The settings for a display of a kind at an address
local function display_settings(kind, address)
  return { ["display.type"] = kind, [kind .. ".i2c_address"] = address }
end

local function find_display(list)
  for _, a in ipairs(list) do
    local k = M.i2c_kind(a)
    if k.display then return a, k end
  end
end

local function i2c(facts, add)
  local bus, cfg = facts.survey.i2c, facts.cfg
  if not bus then return end
  local wanted = i2c_address(cfg)
  if bus.sda_low or bus.scl_low then
    local which = bus.sda_low and bus.scl_low and "SDA and SCL are both" or bus.sda_low and "SDA is" or "SCL is"
    add { id = "i2c", level = "bad", told = true, area = "I2C",
      text = ("%s held low, so nothing on I2C can answer (%s)"):format(which,
        bus.sda_low and bus.scl_low and names { 2, 3 } or name(bus.sda_low and 2 or 3)),
      short = which .. " held low",
      fix = { "Switch off. Take the wires off " .. names { 2, 3 } .. ", and start again: this message should go.",
              "Put them back one at a time: a wire that touches ground, or a display with nothing on its VCC pin, "
              .. "does this." } }
    return
  end
  if bus.faulty then
    add { id = "i2c", level = "bad", area = "I2C",
      text = ("the bus (%s) does not work: every address seems to answer, or the clock is held. It was left alone")
        :format(names { 2, 3 }), short = "the bus does not work",
      fix = { "Take the wires off " .. names { 2, 3 } .. ", and put the devices back one at a time.",
              "Long wires do it too: 20 cm at most." } }
    return
  end
  if bus.freed then
    add { id = "i2c", level = "info", area = "I2C",
      text = "a device still held the bus from before the restart: it was freed" }
  end

  local away, dac_away
  for _, e in ipairs(bus.elsewhere) do
    if M.i2c_kind(e.address).dac then dac_away = dac_away or e else away = away or e end
  end
  if dac_away then
    add { id = "dac wires", level = "check", area = "Sound",
      text = ("a DAC's I2C is on the wrong pins: its SDA is on %s and its SCL on %s"):format(
        name(dac_away.sda), name(dac_away.scl)), short = "the DAC's SDA and SCL",
      fix = { ("Move its SDA to %s and its SCL to %s."):format(name(2), name(3)) } }
  end
  if wanted then
    local what = DisplayNames[cfg.display.type]
    local there = false
    for _, a in ipairs(bus.found) do there = there or a == wanted end
    local other, kind = find_display(bus.found)
    local swapped = find_display(bus.swapped)
    if there then
      add { id = "display", level = "ok", area = "Display",
        text = ("the %s answers at %s"):format(what, hex(wanted)),
        fix = cfg.display.type == "hd44780" and { "If it is lit but shows nothing, or a row of blocks, turn the "
          .. "small screw on the board behind it (the contrast)." } or nil }
    elseif other then
      add { id = "display", level = "bad", area = "Display",
        text = ("the settings say %s at %s, but %s answers at %s"):format(
          cfg.display.type == "hd44780" and "an LCD" or "an OLED", hex(wanted), kind[3], hex(other)),
        short = ("it is at %s not %s"):format(hex(other), hex(wanted)),
        use = display_settings(kind.display, other),
        fix = { "Put these lines at the end of minidexed.lua on the SD card." } }
    elseif swapped then
      add { id = "display", level = "bad", area = "Display",
        text = ("SDA and SCL are the wrong way round (the display answers at %s when they are swapped)")
          :format(hex(swapped)),
        short = "SDA and SCL are swapped",
        fix = { ("Swap the two wires: the display's SDA goes to %s, its SCL to %s."):format(name(2), name(3)) } }
    elseif away then
      add { id = "display", level = "bad", area = "Display",
        text = ("the display is on the wrong pins: its SDA is on %s and its SCL on %s"):format(
          name(away.sda), name(away.scl)),
        short = ("on GPIO %d and %d, not 2 and 3"):format(away.sda, away.scl),
        fix = { ("Move its SDA to %s and its SCL to %s."):format(name(2), name(3)) } }
    else
      add { id = "display", level = "check", area = "Display",
        text = ("no %s answers at %s, nor any other display"):format(what, hex(wanted)),
        short = "no display answers",
        fix = { ("Its VCC to a supply, its GND to %s, its SDA to %s, its SCL to %s: is each wire in, and in the "
                 .. "right hole?"):format(Ground, name(2), name(3)),
                "Is it lit? If not, it has no power: look at VCC and GND.",
                "An LCD with 16 pins and no small board behind it is not on I2C: hd44780.i2c_address = nil, and its "
                .. "own pins.",
                "No display? Then this is as it should be." } }
    end
    local a = there and wanted or other
    if a and M.i2c_kind(a).display == "hd44780" then
      add { id = "lcd volts", level = "info", area = "Display",
        text = "a backpack powered from 5 V pulls SDA and SCL up to 5 V, which the Pi's pins are not made for: power "
          .. "it from 3.3 V, or take its pull-up resistors off" }
    end
  else
    local other, kind = find_display(bus.found)
    if other and cfg.display.type == "none" then
      add { id = "display", level = "bad", area = "Display",
        text = ("%s answers at %s, but the settings have no display"):format(kind[3], hex(other)),
        short = ("one is at %s, not in the settings"):format(hex(other)),
        use = display_settings(kind.display, other),
        fix = { "Put these lines at the end of minidexed.lua on the SD card." } }
    elseif cfg.display.type == "none" and find_display(bus.swapped) then
      add { id = "display", level = "bad", area = "Display",
        text = "a display is there, with SDA and SCL the wrong way round", short = "SDA and SCL are swapped",
        fix = { ("Swap the two wires: its SDA goes to %s, its SCL to %s."):format(name(2), name(3)) } }
    elseif cfg.display.type == "none" and away then
      add { id = "display", level = "bad", area = "Display",
        text = ("a display is on the wrong pins: its SDA is on %s and its SCL on %s"):format(name(away.sda), name(away.scl)),
        short = ("on GPIO %d and %d, not 2 and 3"):format(away.sda, away.scl),
        fix = { ("Move its SDA to %s and its SCL to %s."):format(name(2), name(3)) } }
    end
  end

  local rest = {}
  for _, a in ipairs(bus.found) do
    -- (not one that has a finding of its own)
    if a ~= wanted and a ~= find_display(bus.found) and not M.i2c_kind(a).dac then rest[#rest + 1] = ("%s (%s)"):format(hex(a), M.i2c_kind(a)[3]) end
  end
  if #rest > 0 then
    add { id = "i2c others", level = "info", area = "I2C", text = "also there: " .. table.concat(rest, ", ") }
  end
end

---------------------------------------------------------------------------
-- The sound

local DACPins = { [18] = "BCK (the bit clock)", [19] = "LCK (the word clock, also LRCK or WS)", [21] = "DIN (the data)" }

-- pin tied to the supply or ground
local function tied(pins, pin)
  local p = pins[pin]
  if p and p.hard and (p.state == "high" or p.state == "low") then
    return p.state == "low" and "ground" or "the supply"
  end
end

local function linked(pins, a, b)
  for _, other in ipairs(pins[a] and pins[a].linked or {}) do
    if other == b then return true end
  end
  return false
end

local function sound(facts, add)
  local cfg, pins, bus = facts.cfg, facts.survey.pins, facts.survey.i2c
  local dac
  for _, a in ipairs(bus and bus.found or {}) do
    if M.i2c_kind(a).dac then dac = a end
  end
  if cfg.sound.device ~= "i2s" then
    if dac then
      add { id = "dac", level = "check", area = "Sound",
        text = ("%s answers at %s, but the sound goes to %s"):format(M.i2c_kind(dac)[3], hex(dac), cfg.sound.device),
        short = "a DAC is there, not used", use = { ["sound.device"] = "i2s" },
        fix = { "To play through it, put this line at the end of minidexed.lua on the SD card." } }
    end
    return
  end
  local fault = false
  for _, pin in ipairs { 18, 19, 21 } do
    local to = tied(pins, pin)
    if to then
      fault = true
      add { id = "dac " .. pin, level = "bad", told = facts.bad[pin] ~= nil, area = "Sound",
        text = ("the DAC's %s, %s, is shorted to %s: no sound"):format(DACPins[pin], name(pin), to),
        short = ("GPIO %d is shorted to %s"):format(pin, to),
        fix = { "Switch off, and look for a wire or a blob of solder that touches the pin next to it.",
                ("The DAC's %s goes to %s and nowhere else."):format(DACPins[pin], name(pin)) } }
    end
  end
  for _, two in ipairs { { 18, 19 }, { 19, 21 }, { 18, 21 } } do
    if linked(pins, two[1], two[2]) then
      fault = true
      add { id = "dac link", level = "bad", area = "Sound",
        text = ("the DAC's wires on %s touch each other: no sound"):format(names(two)),
        short = ("GPIO %d and %d touch"):format(two[1], two[2]),
        fix = { "Switch off, and look for solder or a stray strand between the two, at the Pi and at the DAC." } }
    end
  end
  if fault then return end
  if facts.dac or dac then
    add { id = "dac", level = "ok", area = "Sound",
      text = dac and ("%s answers at %s"):format(M.i2c_kind(dac)[3], hex(dac)) or "the DAC answers on I2C" }
  else
    add { id = "dac", level = "info", area = "Sound",
      text = "the sound goes to a DAC on I2S. Most (a PCM5102A) cannot be asked if they are there: do you hear the "
        .. "demo's scale?",
      fix = { ("No sound: its BCK to %s, its LCK to %s, its DIN to %s, its GND to %s, its VIN to 5 V (pin 2 or 4)."):format(
                name(18), name(19), name(21), Ground),
              "A PCM5102A board: its SCK pin to ground (a wire, or the solder bridge beside it).",
              "No DAC? The Pi's own headphone socket is sound.device = \"pwm\" in minidexed.lua, a monitor's "
              .. "speakers \"hdmi\"." } }
  end
end

---------------------------------------------------------------------------
-- The knobs and buttons

-- A pin near gpio, or where a user who counted the header's pins put its wire,
-- that nothing uses and that something is on: { gpio, how }
local function misplaced(facts, gpio)
  local function busy(g)
    local p = g and facts.survey.pins[g]
    return p and not facts.used[g] and p.state ~= "skipped"
      and (p.state ~= "open" or (facts.moved[g] or 0) >= 2)
  end
  local counted = header.gpio_at[gpio]
  if busy(counted) then return counted, "counted" end
  for _, g in ipairs(header.neighbours(gpio)) do
    if busy(g) then return g, "beside" end
  end
end

local function add_misplaced(facts, fix, gpios)
  for _, g in ipairs(gpios) do
    local other, how = misplaced(facts, g)
    if how == "counted" then
      table.insert(fix, 1, ("GPIO %d is not pin %d of the header, but pin %d. Something is on pin %d (which is GPIO "
        .. "%d): is it this wire? The numbers in the settings are GPIO numbers."):format(g, g, header.pin_of[g], g, other))
      return true
    elseif how == "beside" then
      fix[#fix + 1] = ("Something is on %s, next to %s, and nothing uses it: is the wire one hole off?")
        :format(name(other), name(g))
      return true
    end
  end
end

function M.knob_name(e, slot)
  local turn = type(e.turn) == "table" and e.turn[1] or e.turn
  turn = tostring(turn or "")
  if turn == "menu" then return "Menu knob" end
  if turn:find("^volume") then return "Volume knob" end
  return "Knob " .. slot
end

local function encoder(facts, add, e, slot)
  local pins, moved = facts.survey.pins, facts.moved
  local area, id = M.knob_name(e, slot), "knob " .. slot
  local c, d, s = pins[e.clock], pins[e.data], e.switch and pins[e.switch]
  if not c or not d or c.state == "skipped" or d.state == "skipped" then return end
  local both = names { e.clock, e.data }
  local where = ("clock on %s, data on %s%s"):format(name(e.clock), name(e.data),
    e.switch and ", switch on " .. name(e.switch) or "")
  local wires = ("Its wires: %s, + to %s, GND to %s."):format(where:gsub("^clock", "clock (CLK, or A)")
    :gsub("data on", "data (DT, or B) on"):gsub("switch on", "switch (SW) on"), Supply, Ground)
  local pressed = e.switch and facts.pressed[e.switch]
  local function say(level, text, short, fix, use)
    add { id = id, level = level, area = area, text = text, short = short, fix = fix, use = use,
          ask = short ~= nil and short:find("turn it") ~= nil }
  end

  -- what it did since says more than what it looks like at rest
  -- (not once the settings file has it)
  local k = facts.taken and facts.taken[slot]
  local same = k and (k[1] == e.clock and k[2] == e.data or k[1] == e.data and k[2] == e.clock)
  if k and not same then
    say("bad", ("it is wired to %s, not to %s as the settings have it"):format(names { k[1], k[2] }, both),
      ("on GPIO %d and %d, not %d and %d"):format(k[1], k[2], e.clock, e.data),
      { (k.used and "It works for now. To keep it so, change" or "Change") .. " its pins in controls.encoders in minidexed.lua: "
        .. ("clock = %d, data = %d%s."):format(k[1], k[2], k[3] and ", switch = " .. k[3] or ""),
        "Or move its wires. " .. wires })
    return
  end
  if facts.turned[slot] then
    if e.switch and not pressed then
      say("ok", "it turns. Press it, to test its switch", "now press it", {
        "If a press does nothing, look at the wire on " .. name(e.switch) .. " (SW).",
        "If it turns the wrong way round, swap the clock and data wires." })
    else
      say("ok", e.switch and "it turns, and its switch works" or "it turns", "it works",
        { "If it turns the wrong way round, swap the clock and data wires." })
    end
    return
  end
  local mc, md, ms = moved[e.clock] or 0, moved[e.data] or 0, e.switch and moved[e.switch] or 0
  if (mc >= watch.Turned and md == 0) or (md >= watch.Turned and mc == 0) then
    local quiet, live = mc == 0 and e.clock or e.data, mc == 0 and e.data or e.clock
    local spare = {}
    for g = 4, 27 do if not facts.used[g] then spare[#spare + 1] = g end end
    local fields, what = watch.misfit(e, function(g) return moved[g] or 0 end,
      function(g) return (facts.followed or moved)[g] or 0 end, spare)
    if what == "swapped" then
      say("bad", ("two of its wires are swapped: as it turns, %s moves in place of %s"):format(name(e.switch), name(quiet)),
        ("swap GPIO %d and %d"):format(quiet, e.switch),
        { ("Swap the wires on %s."):format(names { quiet, e.switch }) })
    else
      local on = fields and (fields.clock or fields.data)      -- (a pin nothing uses that moves with it: there it is)
      say("bad", ("as it turns only %s moves, and %s does not%s"):format(name(live), name(quiet),
        on and (", but %s does"):format(name(on)) or ""),
        on and ("a wire is on GPIO %d not %d"):format(on, quiet) or ("GPIO %d does not move"):format(quiet),
        { on and ("Move the wire on %s to %s."):format(name(on), name(quiet))
          or ("The wire on %s is loose, broken or in the wrong hole."):format(name(quiet)), wires })
    end
    return
  end

  -- at rest
  for _, pin in ipairs { e.clock, e.data, e.switch } do
    if tied(pins, pin) == "the supply" then
      say("bad", ("%s is tied to the supply"):format(name(pin)), ("GPIO %d is on the supply"):format(pin),
        { "Switch off at once: if that is 5 V it can break the Pi.",
          ("Only the knob's + goes to a supply, and that to %s."):format(Supply), wires })
      return
    end
  end
  for _, pin in ipairs { e.clock, e.data, e.switch } do
    if pins[pin].state == "busy" then
      say("bad", ("a signal is on %s"):format(name(pin)), ("a signal is on GPIO %d"):format(pin),
        { "The wire touches another that carries a signal, or it is long, and its other end is loose.", wires })
      return
    end
  end
  if c.state == "low" and d.state == "low" and not c.hard and not d.hard then
    say("bad", "its + and GND wires are swapped", "+ and GND are swapped",
      { ("Swap the two: + goes to %s, GND to %s."):format(Supply, Ground) })
    return
  end
  if s and s.state == "high" and (c.state == "open") ~= (d.state == "open") then
    local open = c.state == "open" and e.clock or e.data
    say("check", ("the wires on %s look swapped"):format(names { open, e.switch }),
      ("swap GPIO %d and %d?"):format(open, e.switch),
      { "Turn it: if it does nothing, swap those two.", wires })
    return
  end
  if c.state == "low" and d.state == "low" then
    say("check", ("%s are both held to ground: it may rest so between two clicks, or a wire touches ground")
      :format(both), "turn it a click", { "Turn it one click. If nothing happens:", wires })
    return
  end
  if s and s.state == "low" and not pressed and ms < 2 then
    say("bad", ("its switch, %s, is held to ground: pressed since the start, or shorted. It is ignored until it is let go")
      :format(name(e.switch)), "its switch is held", { "Is something pressing it? If not: " .. wires })
    return
  end
  for _, pin in ipairs { e.clock, e.data, e.switch } do
    for _, other in ipairs(pins[pin].linked or {}) do
      if other ~= e.clock and other ~= e.data and other ~= e.switch then
        say("bad", ("%s touches %s"):format(name(pin), name(other)), ("GPIO %d touches %d"):format(pin, other),
          { "Look for solder or a stray strand between the two." })
        return
      end
    end
  end
  if linked(pins, e.clock, e.data) then
    say("check", "its clock and data wires are joined: its + is not connected, or its GND (the middle pin of a knob "
      .. "with no board) is not, or the two wires touch", "is its GND or + loose?",
      { "Turn it: if the menus or the volume move, all is well.", wires })
    return
  end
  if c.state ~= "open" and d.state ~= "open" then
    say("check", "it seems to be there, and has power. Turn it, and press it", "there: now turn it",
      { "If nothing happens, its GND wire may be loose, or its clock or data in the wrong hole.", wires })
    return
  end
  if c.state == "low" or d.state == "low" then
    local low = c.state == "low" and e.clock or e.data
    say("check", ("%s is held low and its other wire is not: it rests between two clicks, or one wire is wrong")
      :format(name(low)), "turn it a click", { "Turn it one click. If nothing happens:", wires })
    return
  end
  local fix = { "Turn it, and press it: this changes at once if it works.", wires,
                "No knob there? Then this is as it should be." }
  add_misplaced(facts, fix, { e.clock, e.data, e.switch })
  say("check", "nothing has come from it yet", "not seen yet: turn it", fix)
end

local function button(facts, add, b, i)
  local pin = b.pin
  local p = facts.survey.pins[pin]
  if not p or p.state == "skipped" then return end
  local area, id = "Button " .. i, "button " .. pin
  local to_ground = ("One side of it goes to %s, the other to %s, and to no supply."):format(name(pin), Ground)
  if facts.pressed[pin] then
    add { id = id, level = "ok", area = area, text = "it works" }
  elseif tied(facts.survey.pins, pin) == "the supply" then
    add { id = id, level = "bad", area = area, text = name(pin) .. " is tied to the supply",
      short = ("GPIO %d is on the supply"):format(pin),
      fix = { "Switch off at once: if that is 5 V it can break the Pi.", to_ground } }
  elseif p.state == "low" and (facts.moved[pin] or 0) < 2 then
    add { id = id, level = "bad", area = area,
      text = name(pin) .. " is held to ground: pressed since the start, or shorted. It is ignored until it is let go",
      short = "held down, or shorted",
      fix = { "A button with four legs: its legs are joined in pairs. Use two that are across from each other "
              .. "(diagonally).", to_ground } }
  elseif p.state == "busy" then
    add { id = id, level = "bad", area = area, text = "a signal is on " .. name(pin),
      short = ("a signal is on GPIO %d"):format(pin), fix = { "Its wire touches another that carries a signal.", to_ground } }
  else
    local fix = { "Press it: this changes at once if it works.", to_ground, "No button there? Then this is as it should be." }
    add_misplaced(facts, fix, { pin })
    add { id = id, level = "check", area = area, text = "it was not pressed yet", short = "not seen yet: press it", ask = true, fix = fix }
  end
end

local function controls(facts, add)
  for slot, e in ipairs(facts.encoders or facts.cfg.controls.encoders or {}) do
    -- (one left out: the start's warning says why)
    if not (facts.left_out and facts.left_out[slot]) then encoder(facts, add, e, slot) end
  end
  for i, b in ipairs(facts.cfg.controls.buttons or {}) do button(facts, add, b, i) end
  local k = facts.knob
  if k then
    add { id = "new knob", level = "check", area = "Knob",
      text = ("a knob turns on %s, and nothing uses it"):format(names { k[1], k[2] }),
      short = ("one is on GPIO %d and %d"):format(k[1], k[2]),
      fix = { "To use it, add it to controls.encoders in minidexed.lua: "
        .. ("{ clock = %d, data = %d, %sturn = \"volume:4\" }"):format(k[1], k[2], k[3] and "switch = " .. k[3] .. ", " or "") } }
  end
end

---------------------------------------------------------------------------
-- An LCD on GPIO pins, the LEDs, serial MIDI

-- An HD44780 with power pulls its data lines and RS up itself (not E)
local function parallel_lcd(facts, add)
  local cfg, pins = facts.cfg, facts.survey.pins
  local h = cfg.hd44780
  if cfg.display.type ~= "hd44780" or h.i2c_address then return end
  local lines = { { h.pin_data4, "D4" }, { h.pin_data5, "D5" }, { h.pin_data6, "D6" }, { h.pin_data7, "D7" },
                  { h.pin_register_select, "RS" } }
  local up, open = 0, {}
  for _, l in ipairs(lines) do
    local p = pins[l[1]]
    if facts.bad[l[1]] then
      add { id = "display", level = "bad", area = "Display", told = true,
        text = ("the LCD's %s, %s, is %s: the display is off, so as not to harm the Pi"):format(l[2], name(l[1]), facts.bad[l[1]]),
        short = ("%s (GPIO %d) is shorted"):format(l[2], l[1]),
        fix = { "Switch off, and look for solder or a stray strand between that pin and the ones beside it." } }
      return
    end
    if p and p.state == "high" then up = up + 1 elseif p and p.state == "open" then open[#open + 1] = l end
  end
  if up == #lines then
    add { id = "display", level = "ok", area = "Display", text = "the LCD's data wires are in, and it has power",
      fix = { "If it shows nothing, or a row of blocks: its contrast (pin 3, V0, to a 10 kOhm trimmer or to ground), "
              .. ("its R/W (pin 5) to ground, its E (pin 6) to %s."):format(name(h.pin_enable)) } }
  elseif up >= 2 and #open > 0 then
    local which = {}
    for i, l in ipairs(open) do which[i] = ("%s (%s)"):format(l[2], name(l[1])) end
    add { id = "display", level = "bad", area = "Display",
      text = "the LCD's wire is loose, or in the wrong hole: " .. table.concat(which, ", "),
      short = ("%s is loose"):format(open[1][2]), fix = { "Look at both ends of it." } }
  else
    add { id = "display", level = "check", area = "Display", text = "no LCD is seen on its GPIO pins",
      short = "no LCD is seen",
      fix = { "Its VDD (pin 2) to 5 V and its VSS (pin 1) to ground: without power it is not seen.",
              ("D4 to D7 (its pins 11 to 14) to %s; RS (pin 4) to %s; E (pin 6) to %s; R/W (pin 5) to ground."):format(
                names { h.pin_data4, h.pin_data5, h.pin_data6, h.pin_data7 }, name(h.pin_register_select), name(h.pin_enable)),
              "An LCD with a small board of 4 pins behind it is on I2C: hd44780.i2c_address = 0x27." } }
  end
end

local function leds(facts, add)
  for pin, why in pairs(facts.bad) do
    local whose = facts.led_pins and facts.led_pins[pin]
    if whose then
      add { id = whose, level = "bad", area = "LED", told = true,
        text = ("%s, %s, is %s: it is not driven, so as not to harm the Pi"):format(name(pin), whose, why),
        short = ("GPIO %d is shorted"):format(pin),
        fix = { ("An LED needs a resistor (330 Ohm) in line: %s, the resistor, the LED's long leg, its short leg to %s.")
                :format(name(pin), Ground) } }
    end
  end
  -- (an LED to ground, through its resistor, may hold its pin low, and one to the supply
  -- high: the other way round it is something else)
  for pin, whose in pairs(facts.led_pins or {}) do
    local p, led = facts.survey.pins[pin], facts.cfg[whose:match("^[%w_]+")]
    if p and not facts.bad[pin] and p.state == (led.active_low and "low" or "high") then
      local free
      for _, g in ipairs { 24, 23, 25, 22, 27, 17, 4 } do
        if not free and not facts.used[g] and facts.survey.pins[g].state == "open" then free = g end
      end
      add { id = whose, level = "check", area = "LED",
        text = ("%s, %s, is held %s by something else: a board on the header may use it"):format(name(pin), whose, p.state),
        short = ("GPIO %d is in use"):format(pin),
        fix = { free and ("Put the LED on a pin that nothing is on, %s say: %s = %d in minidexed.lua."):format(name(free), whose, free)
                or "Put the LED on a pin that nothing is on." } }
    end
  end
end

local function serial_midi(facts, add)
  local pins, s = facts.survey.pins, facts.serial
  local rx, tx = pins[15], pins[14]
  if not rx or rx.state == "skipped" then return end
  local circuit = "The input needs an optocoupler (6N138, H11L1) with its output pulled up to 3.3 V, not 5 V."
  if s and s.errors >= 5 and s.errors * 4 >= s.bytes then
    add { id = "midi in", level = "bad", area = "MIDI IN",
      text = ("what comes in on %s is damaged (%d errors)"):format(name(15), s.errors), short = "damaged bytes",
      fix = { "The two wires from the MIDI socket (its pins 4 and 5) may be swapped, or the optocoupler's output "
              .. "upside down.", circuit } }
  elseif s and s.bytes > 0 then
    add { id = "midi in", level = "ok", area = "MIDI IN", text = "MIDI comes in on " .. name(15) }
  elseif rx.state == "low" then
    add { id = "midi in", level = "bad", area = "MIDI IN",
      text = name(15) .. " is held low: a MIDI input rests high", short = "GPIO 15 is held low",
      fix = { "The optocoupler has no power, is the wrong way round, or its output is shorted to ground.", circuit } }
  elseif rx.state == "high" then
    add { id = "midi in", level = "check", area = "MIDI IN",
      text = "an input circuit seems to be on " .. name(15) .. ", and nothing came in yet: play something",
      short = "nothing yet: play", ask = true,
      fix = { "The keyboard's MIDI OUT goes to this IN.",
              "Nothing comes: swap the two wires from the MIDI socket (its pins 4 and 5)." } }
  elseif tx and tx.state == "high" then
    add { id = "midi in", level = "check", area = "MIDI IN",
      text = ("a MIDI input's circuit seems to be on %s, which is the output"):format(name(14)),
      short = "GPIO 14 and 15 swapped?",
      fix = { ("The input's wire goes to %s, the output's to %s."):format(name(15), name(14)) } }
  else
    add { id = "midi in", level = "info", area = "MIDI IN",
      text = "no MIDI input circuit on " .. name(15) .. " (USB keyboards do not need one)" }
  end
end

---------------------------------------------------------------------------
-- What is on pins that nothing uses

local function strays(facts, add)
  local held, moving = {}, {}
  local knobs = {}
  for _, k in pairs(facts.taken or {}) do for _, g in ipairs(k) do knobs[g] = true end end
  for _, g in ipairs(facts.knob or {}) do knobs[g] = true end
  for g = 4, 27 do
    local p = facts.survey.pins[g]
    if p and p.state ~= "skipped" and not facts.used[g] and not knobs[g] then
      if (facts.moved[g] or 0) >= 2 then moving[#moving + 1] = g
      elseif p.state ~= "open" then held[#held + 1] = g end
    end
  end
  if #moving > 0 then
    add { id = "moving", level = "check", area = "Other pins",
      text = ("something moves on %s, and nothing uses %s"):format(names(moving), #moving == 1 and "it" or "them"),
      short = ("GPIO %d moves, unused"):format(moving[1]),
      fix = { "A button or knob there is not in the settings, or its wire is in the wrong hole.",
              "To use a button: controls.buttons = { { pin = " .. moving[1] .. ", click = \"select\" } } in minidexed.lua." } }
  end
  if #held > 0 then
    add { id = "held", level = "info", area = "Other pins",
      text = ("something is on %s, and nothing uses %s"):format(names(held), #held == 1 and "it" or "them") }
  end
  for g = 4, 27 do
    for _, other in ipairs(facts.survey.pins[g] and facts.survey.pins[g].linked or {}) do
      if other > g and not facts.used[g] and not facts.used[other] then
        add { id = "touch " .. g, level = "info", area = "Other pins", text = names { g, other } .. " are joined" }
      end
    end
  end
end

function M.wiring(facts)
  local list = {}
  local function add(f) list[#list + 1] = f end
  i2c(facts, add)
  parallel_lcd(facts, add)
  sound(facts, add)
  controls(facts, add)
  leds(facts, add)
  serial_midi(facts, add)
  strays(facts, add)
  return list
end

return M
