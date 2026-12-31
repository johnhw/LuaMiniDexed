-- advice.lua (pinsafe-test.lua runs it): circuits wired rightly and wrongly, and
-- what is said of each; the knobs turned by hand.
return function(check, circuit, survey)
  local advice = require "pinsafe.advice"
  local report = require "pinsafe.report"
  local header = require "pinsafe.header"
  local watch = require "pinsafe.watch"

  -- The release's settings, what they use, and changes to them
  local function settings(change)
    local cfg = {
      display = { type = "hd44780" }, hd44780 = { i2c_address = 0x27, pin_data4 = 22, pin_data5 = 23, pin_data6 = 24,
        pin_data7 = 25, pin_enable = 17, pin_register_select = 4 }, ssd1306 = { i2c_address = 0x3C },
      sound = { device = "i2s" },
      controls = { encoders = { { clock = 5, data = 6, switch = 13, turn = "menu" },
                                { clock = 12, data = 16, switch = 26, turn = "volume:4" } }, buttons = {} },
    }
    if change then change(cfg) end
    local used = { [2] = "I2C", [3] = "I2C", [14] = "serial MIDI", [15] = "serial MIDI" }
    if cfg.sound.device == "i2s" then for _, p in ipairs { 18, 19, 20, 21 } do used[p] = "the I2S DAC" end end
    if cfg.display.type == "hd44780" and not cfg.hd44780.i2c_address then
      for k, p in pairs(cfg.hd44780) do if k:find("^pin") then used[p] = "the HD44780" end end
    end
    for i, e in ipairs(cfg.controls.encoders) do
      used[e.clock], used[e.data] = ("controls.encoders[%d].clock"):format(i), ("controls.encoders[%d].data"):format(i)
      if e.switch then used[e.switch] = ("controls.encoders[%d].switch"):format(i) end
    end
    for i, b in ipairs(cfg.controls.buttons) do used[b.pin] = ("controls.buttons[%d].pin"):format(i) end
    return cfg, used
  end

  -- The findings on circuit c, after hands(c, w) moved something
  local function found(c, change, more, hands)
    local cfg, used = settings(change)
    local opts = { used = used, elsewhere = function(found) return advice.missing(cfg, found) end }
    local r = survey.run(c.io, opts)
    survey.leave(c.io, r, opts)
    for p, whose in pairs(used) do if whose:find("^controls") then c.io.pull(p, 1) end end
    c.io.wait(20000)
    local spare, controls = {}, {}
    for g = 4, 27 do
      if not used[g] then spare[g] = true elseif used[g]:find("^controls") then controls[g] = true end
    end
    local w = watch.new(spare, controls, c.io.levels())
    if hands then hands(c, w) end
    local facts = { cfg = cfg, used = used, bad = {}, survey = r, moved = w.moved, followed = w.followed, turned = {}, pressed = w.pressed, knob = w.knobs[1] }
    for k, v in pairs(more or {}) do facts[k] = v end
    local by_id = {}
    for _, f in ipairs(advice.wiring(facts)) do
      check("found once: " .. f.id, by_id[f.id], nil)
      by_id[f.id] = f
      if f.level == "bad" or f.level == "check" then
        check(f.id .. ": says what to do", f.fix ~= nil and #f.fix > 0 or f.use ~= nil, true)
        check(f.id .. ": short enough for an LCD", #(f.short or f.text) <= 48, true)
      end
    end
    return by_id, facts, w
  end
  local function is(name, by_id, id, level, text)
    local f = by_id[id]
    check(name .. ": level", f and f.level, level)
    if text then
      local all = f and f.text .. " " .. table.concat(f.fix or {}, " ") or ""
      check(("%s: says %q"):format(name, text), all:find(text, 1, true) ~= nil, true)
      if f and not all:find(text, 1, true) then print("  it says: " .. all) end
    end
  end

  -- A knob's contacts closed and opened a detent at a time: clock leads
  local function turn(c, w, a, b, detents)
    local t = 1e6
    for _ = 1, detents do
      for _, s in ipairs { { 0, 1 }, { 0, 0 }, { 1, 0 }, { 1, 1 } } do
        local keep = #c.resistors
        if a and s[1] == 0 then c:wire(a, "ground", 0) end
        if b and s[2] == 0 then c:wire(b, "ground", 0) end
        c:solve(1000)
        t = t + 20000
        w:step(c.io.levels(), t)
        for i = #c.resistors, keep + 1, -1 do c.resistors[i] = nil end
      end
    end
    return t
  end
  local function press(c, w, pin, t)
    c:wire(pin, "ground", 0)
    c:solve(1000)
    w:step(c.io.levels(), t + 1e6)
    c.resistors[#c.resistors] = nil
    c:solve(1000)
    w:step(c.io.levels(), t + 1.2e6)
  end

  local function new() return circuit.new { threshold = 1.3 } end
  local function right(c)       -- everything as it should be
    return c:device(2, 3, 0x27):ky040(5, 6, 13, "3.3V", "ground"):ky040(12, 16, 26, "3.3V", "ground")
  end

  local f = found(right(new()))
  is("all right: display", f, "display", "ok", "answers at 0x27")
  is("all right: knob 1", f, "knob 1", "check", "seems to be there")
  is("all right: knob 2", f, "knob 2", "check", "seems to be there")
  is("all right: the DAC cannot be asked", f, "dac", "info", "PCM5102A")
  for id, x in pairs(f) do check("all right: nothing is wrong: " .. id, x.level ~= "bad", true) end

  -- Knobs that the guard switched off (pinguard.lua), one after some clicks
  f = found(right(new()), nil, { signal = { true, 19 }, turned = { [2] = true } })
  is("GND on the DAC's clock", f, "knob 2", "bad", "GND wire is most likely on GPIO 19 (pin 35)")
  is("GND on the DAC's clock: whose", f, "knob 2", "bad", "the I2S DAC")
  is("a signal, not known whose", f, "knob 1", "bad", "thousands of changes a second")
  is("a signal, and it turned since", found(right(new()), nil, { signal = { true }, turned = { true } }), "knob 1", "ok", "it turns")

  f = found(new())
  is("nothing wired: display", f, "display", "check", "no LCD answers at 0x27")
  is("nothing wired: knob", f, "knob 1", "check", "nothing has come from it yet")
  for id, x in pairs(f) do check("nothing wired: nothing is wrong: " .. id, x.level ~= "bad", true) end

  local function pair(c)
    c.display.type = "none"
    c.display.segments = { { digits = 8 } }
  end
  f = found(new():device(2, 3, 0x70), pair)
  is("left display", f, "segments 0x70", "ok", "answers")
  is("right display", f, "segments 0x71", "bad", "no answer")
  is("backpack swapped", found(new():device(3, 2, 0x70), pair), "segments 0x70", "bad", "swapped")
  f = found(new():device(17, 27, 0x71), pair)
  is("backpack elsewhere", f, "segments 0x71", "bad", "GPIO 17")
  check("does not replace the main display", f.display, nil)
  f = found(new():device(2, 3, 0x70), function(c) pair(c) c.sound.dac_i2c_address = 0x70 end)
  is("address collision", f, "segments 0x70", "bad", "DAC")

  -- the display
  f = found(new():device(2, 3, 0x3F))
  is("LCD at another address", f, "display", "bad", "0x3F")
  check("LCD at another address: the setting", report.settings(f.display.use)[2], "hd44780.i2c_address = 0x3F")
  f = found(new():device(2, 3, 0x3C))
  check("an OLED, not an LCD", table.concat(report.settings(f.display.use), "; "), 'display.type = "ssd1306"; ssd1306.i2c_address = 0x3C')
  f = found(new():device(2, 3, 0x27), function(c) c.display.type = "none" end)
  is("a display not in the settings", f, "display", "bad", "the settings have no display")
  is("SDA and SCL swapped", found(new():device(3, 2, 0x27)), "display", "bad", "wrong way round")
  f = found(new():device(17, 27, 0x27))
  is("the display on other pins", f, "display", "bad", "its SDA is on GPIO 17 (pin 11) and its SCL on GPIO 27 (pin 13)")
  f = found(new():wire(2, "ground", 0):device(2, 3, 0x27))
  is("SDA to ground", f, "i2c", "bad", "SDA is held low")
  check("SDA to ground: nothing more of the display", f.display, nil)
  local function none(c) c.display.type = "none" end
  is("no display set, one on other pins", found(new():device(17, 27, 0x27), none), "display", "bad", "its SDA is on GPIO 17")
  is("no display set, one swapped", found(new():device(3, 2, 0x3C), none), "display", "bad", "the wrong way round")
  is("a DAC's I2C on other pins", found(new():device(2, 3, 0x27):device(17, 27, 0x4C)), "dac wires", "check", "GPIO 17")
  local noisy = new()
  noisy.everything = true
  is("a bus that cannot be right", found(noisy), "i2c", "bad", "does not work")
  is("a DAC and other devices", found(right(new()):device(2, 3, 0x4C, { pulls = false })), "dac", "ok", "PCM512x")
  f = found(new():device(2, 3, 0x4D), function(c) c.sound.device = "pwm" end)
  is("a DAC not used", f, "dac", "check", "the sound goes to pwm")

  -- the DAC's wires
  is("BCK to ground", found(right(new()):wire(18, "ground", 0)), "dac 18", "bad", "shorted to ground")
  is("LCK touches DIN", found(right(new()):wire(19, 21, 0)), "dac link", "bad", "touch each other")

  -- the knobs
  is("a knob's + and GND swapped", found(new():ky040(5, 6, 13, "ground", "3.3V")), "knob 1", "bad", "+ and GND wires are swapped")
  is("a knob's + not connected", found(new():ky040(5, 6, 13, nil, "ground")), "knob 1", "check", "joined")
  is("a switch held to ground", found(right(new()):wire(13, "ground", 0)), "knob 1", "bad", "held to ground")
  is("a wire on the supply", found(new():wire(5, "5V", 0)), "knob 1", "bad", "Switch off at once")
  is("data and switch swapped, at rest", found(new():ky040(5, 13, 6, "3.3V", "ground")), "knob 1", "check", "look swapped")
  is("a signal on it", found(new():signal(6)), "knob 1", "bad", "a signal is on GPIO 6")
  is("it touches another pin", found(new():wire(5, 22, 0)), "knob 1", "bad", "GPIO 5 (pin 29) touches GPIO 22 (pin 15)")
  is("a wire one hole off", found(new():wire(19, "3.3V", 10e3), function(c) c.sound.device = "pwm" end), "knob 1", "check", "one hole off")
  is("turned: it works", found(right(new()), nil, { turned = { true } }), "knob 1", "ok", "Press it")
  is("turned and pressed", found(right(new()), nil, { turned = { true }, pressed = { [13] = true } }), "knob 1", "ok", "its switch works")
  is("only one wire moves", found(new(), nil, nil, function(c, w) turn(c, w, 5, nil, 6) end), "knob 1", "bad",
    "only GPIO 5 (pin 29) moves")
  is("only one wire in its hole", found(new(), nil, nil, function(c, w) turn(c, w, 5, 9, 6) end), "knob 1", "bad",
    "Move the wire on GPIO 9 (pin 21) to GPIO 6 (pin 31)")
  is("data and switch swapped, turned", found(new(), nil, nil, function(c, w) turn(c, w, 5, 13, 6) end), "knob 1", "bad",
    "two of its wires are swapped")

  -- the header's pins counted, not the GPIO numbers: 5, 6, 13 are GPIO 3, ground and GPIO 27
  f = found(new(), nil, nil, function(c, w) press(c, w, 27, 1e6) end)
  is("pins counted", f, "knob 1", "check", "GPIO 13 is not pin 13 of the header, but pin 33")
  is("pins counted: it moves", f, "moving", "check", "GPIO 27")

  -- a knob on pins that nothing uses
  local w
  local _
  f, _, w = found(new(), nil, nil, function(c, w) press(c, w, 24, turn(c, w, 22, 23, 5)) end)
  check("a knob elsewhere: its pins", w.knobs[1] and table.concat(w.knobs[1], " "), "22 23 24")
  is("a knob elsewhere", f, "new knob", "check", "clock = 22, data = 23, switch = 24")
  -- a loose data wire, turned, and pressed as the guide says to: the switch did not turn with it
  local loose = found(new(), nil, nil, function(c, w)
    for _ = 1, 4 do
      for _, l in ipairs { 0, 1 } do c.now = (c.now or 0) + 50000 w:step(l * 2 ^ 5 + 2 ^ 6 + 2 ^ 13, c.now) end
    end
    for _ = 1, 2 do
      for _, l in ipairs { 0, 1 } do c.now = c.now + 50000 w:step(2 ^ 5 + 2 ^ 6 + l * 2 ^ 13, c.now) end
    end
  end)
  is("a loose data wire, and two presses", loose, "knob 1", "bad", "only GPIO 5 (pin 29) moves, and GPIO 6 (pin 31) does not")
  f = found(new(), nil, { taken = { w.knobs[1] } })
  is("a knob elsewhere, taken for knob 1", f, "knob 1", "bad", "clock = 22, data = 23, switch = 24")
  _, _, w = found(new(), nil, nil, function(c, w) press(c, w, 22, 1e6) press(c, w, 23, 3e6) press(c, w, 22, 6e6) end)
  check("two buttons are no knob", #w.knobs, 0)
  _, _, w = found(new(), nil, nil, function(c, w) press(c, w, 24, turn(c, w, 22, 23, 5)) turn(c, w, 9, 10, 5) end)
  check("two knobs elsewhere", #w.knobs == 2 and table.concat(w.knobs[1], " ") .. ", " .. table.concat(w.knobs[2], " "), "22 23 24, 9 10")
  _, _, w = found(new(), nil, nil, function(c, w) turn(c, w, 5, 6, 10) end)
  check("a knob where it should be is no other", #w.knobs, 0)
  check("and both wires moved", w.moved[5] > 6 and w.moved[6] > 6, true)

  -- buttons
  local function one_button(c) c.controls.buttons = { { pin = 27, click = "panic" } } end
  is("a button not pressed", found(new(), one_button), "button 27", "check", "not pressed yet")
  is("a button's legs", found(new():wire(27, "ground", 0), one_button), "button 27", "bad", "four legs")
  is("a button to the supply", found(new():wire(27, "3.3V", 0), one_button), "button 27", "bad", "tied to the supply")
  is("a button pressed", found(new(), one_button, nil, function(c, w) press(c, w, 27, 1e6) end), "button 27", "ok", "works")

  -- an LCD on GPIO pins: its own pull-ups (to 5 V, weak)
  local function parallel(c) c.hd44780.i2c_address = nil end
  local function lcd(c, without)
    for _, p in ipairs { 22, 23, 24, 25, 4 } do if p ~= without then c:wire(p, "5V", 30e3) end end
    return c
  end
  is("a parallel LCD", found(lcd(new()), parallel), "display", "ok", "it has power")
  is("a parallel LCD, D6 loose", found(lcd(new(), 24), parallel), "display", "bad", "D6 (GPIO 24 (pin 18))")
  is("a parallel LCD not there", found(new(), parallel), "display", "check", "no LCD is seen")
  is("a parallel LCD, D4 shorted", found(new(), parallel, { bad = { [22] = "shorted to ground" } }), "display", "bad", "shorted to ground")
  is("a shorted LED", found(new(), nil, { bad = { [24] = "shorted to ground" }, led_pins = { [24] = "midi_led.pin" } }),
    "midi_led.pin", "bad", "resistor")
  local function on_24(c) c.midi_led = { pin = 24 } end
  local led = { led_pins = { [24] = "midi_led.pin" } }
  is("an LED on a pin a board uses", found(new():wire(24, "3.3V", 10e3), on_24, led), "midi_led.pin", "check", "midi_led.pin = 23")
  check("an LED to ground", found(new():wire(24, "ground", 5e3), on_24, led)["midi_led.pin"], nil)
  check("no LED there", found(new(), on_24, led)["midi_led.pin"], nil)

  -- serial MIDI
  is("MIDI in: a circuit", found(new():wire(15, "3.3V", 1000)), "midi in", "check", "play something")
  is("MIDI in: none", found(new()), "midi in", "info", "no MIDI input circuit")
  is("MIDI in: held low", found(new():wire(15, "ground", 200)), "midi in", "bad", "held low")
  is("MIDI in on the output's pin", found(new():wire(14, "3.3V", 1000)), "midi in", "check", "which is the output")
  is("MIDI in: it plays", found(new(), nil, { serial = { bytes = 90, errors = 0 } }), "midi in", "ok", "MIDI comes in")
  is("MIDI in: damaged", found(new(), nil, { serial = { bytes = 20, errors = 30 } }), "midi in", "bad", "damaged")

  -- the header
  check("header: GPIO 5", header.name(5), "GPIO 5 (pin 29)")
  local pins = 0
  for pin = 1, 40 do
    if header.gpio_at[pin] then
      pins = pins + 1
      check("header: back again", header.pin_of[header.gpio_at[pin]], pin)
    else
      check("header: a supply", type(header.supply[pin]), "string")
    end
  end
  check("header: 28 GPIOs", pins, 28)
end
