-- walkthrough.lua (pinsafe-test.lua runs it): the walkthrough from end to end with
-- made-up users: one whose Pi is wired rightly, one whose wires are swapped, one who
-- answers with a knob, one who is not there.
return function(check)
  local steps = require "pinsafe.steps"
  local walk = require "pinsafe.walk"
  local answers = require "pinsafe.answers"
  local blink = require "pinsafe.blink"

  -- A Pi: its settings, and what a user's hands do to it. change: other settings
  local function pi(change)
    local p = { now = 0, moved = {}, followed = {}, level = {}, net = { 0, 0, 0 }, midi = { usb = 0, serial = 0 }, usb = 1, errors = 0,
                log = {}, later = {}, kept = {}, state = {}, a = answers.new(), leds = {} }
    p.file = { ["controls.encoders"] = { { clock = 5, data = 6, switch = 13, turn = "menu" } }, ["controls.buttons"] = {},
               ["display.type"] = "none", ["sound.device"] = "i2s", ["sound.master_volume"] = 27 }
    for k, v in pairs(change or {}) do p.file[k] = v end
    p.set = {}
    for k, v in pairs(p.file) do p.set[k] = v end
    local env = {}
    function env.get(path) return p.set[path] end
    function env.set(path, v) p.set[path], p.kept[path] = v, true return path == "sound.device" and "reboot" or "live" end
    function env.set_for_now(path, v) p.later[path] = v end
    function env.leave_out(pins) p.later[#p.later + 1] = table.concat(pins, " ") end
    function env.leave_switch(slot) p.later.switch = slot end
    function env.unused_dac() return p.unused_dac end
    function env.state(pin) return p.state[pin] or "open" end
    function env.net(slot) return p.net[slot] end
    function env.moved(pin) return p.moved[pin] or 0 end
    function env.followed(pin) return p.followed[pin] or 0 end
    function env.in_use(setting, i) return not (p.left_out and p.left_out[setting .. i]) end
    function env.spare()
      local out, used = {}, {}
      for _, e in ipairs(p.set["controls.encoders"]) do used[e.clock], used[e.data], used[e.switch or 0] = true, true, true end
      for _, b in ipairs(p.set["controls.buttons"]) do used[b.pin] = true end
      for _, g in ipairs { 9, 17, 22, 23, 24, 27 } do if not used[g] then out[#out + 1] = g end end
      return out
    end
    function env.knobs() return p.knobs or {} end
    function env.level(pin) return p.level[pin] or 1 end
    function env.midi(kind) return p.midi[kind] end
    function env.usb_midi() return p.usb end
    function env.errors() return p.errors end
    function env.block(kind) p.blocked = kind end
    function env.pin(setting) return not p.no_pin and p.set[setting .. ".pin"] or nil end
    function env.led(setting, high) p.leds[p.set[setting .. ".pin"]] = high p.leds[#p.leds + 1] = high end
    function env.led_back(setting) p.back = setting end
    function env.play(on) p.playing = on end
    function env.advice(id) return { "advice on " .. id } end
    function env.brief(id) return "about " .. id end
    function env.proven(kind, name) p.log[#p.log + 1] = kind end
    function env.changes()
      local out = {}
      for path in pairs(p.kept) do if p.set[path] ~= p.file[path] then out[path] = p.set[path] end end
      return out
    end
    function env.lines() return {} end
    function env.locked() return p.locked end
    function env.unsolved()
      local out = {}
      for _, r in ipairs(p.w.results) do if r.state == "off" or r.state == "unsure" then out[#out + 1] = r.title end end
      return out
    end
    function env.keep(again) p.saved, p.again = env.changes(), again return true end
    function env.again() p.restart = true end
    p.w = walk.new(steps.build(env), { can_answer = function() return p.can ~= false end })
    return p
  end
  local function run(p, ms)     -- (20 ms a pass, as guide.lua)
    for _ = 1, ms / 20 do
      p.now = p.now + 20
      p.w:tick(p.now)
    end
  end
  local function answer(p, what) run(p, walk.GraceMs + 40) p.w:answer(what, p.now) end
  local function step(p) local s = p.w:step() return s and s.title end
  local function moves(p, pin, level)
    p.moved[pin], p.level[pin] = (p.moved[pin] or 0) + 1, level
    if p.latest ~= pin then p.followed[pin], p.latest = (p.followed[pin] or 0) + 1, pin end
  end
  -- n clicks: the pins that move, and the way the settings now have it count
  local function turn(p, slot, n, clock, data, way)
    for _ = 1, n do
      for _, x in ipairs { { clock, 0 }, { data, 0 }, { clock, 1 }, { data, 1 } } do
        moves(p, x[1], x[2])
        run(p, 20)
      end
      local e = p.set["controls.encoders"][slot]
      if e.clock == clock and e.data == data then p.net[slot] = p.net[slot] + way
      elseif e.clock == data and e.data == clock then p.net[slot] = p.net[slot] - way end
      run(p, 320)
    end
  end
  local function press(p, pin)
    moves(p, pin, 0)
    run(p, 100)
    moves(p, pin, 1)
    run(p, 40)
  end
  local function pause(p) run(p, steps.PauseMs + 100) end
  local function next_step(p) run(p, walk.NoteMs + 60) end
  local function result(p, title)
    for _, r in ipairs(p.w.results) do if r.title == title then return r.state, r.text or "" end end
  end
  local function has(what, text, part)
    check(what .. (": says %q"):format(part), tostring(text):find(part, 1, true) ~= nil, true)
    if not tostring(text):find(part, 1, true) then print("  it says: " .. tostring(text)) end
  end

  -- All as it should be
  local p = pi { ["midi_led.pin"] = 24, ["display.type"] = "hd44780" }
  run(p, 100)
  check("first, the knob", step(p), "Menu knob")
  has("the knob: what to do", p.w:view(p.now).text, "to the right")
  has("the knob: where its wires go", table.concat(p.w:view(p.now).help, " "), "clock (CLK, or A) on GPIO 5 (pin 29)")
  turn(p, 1, 2, 5, 6, 1)
  check("two clicks are not enough", p.w:step().phase, "turn")
  turn(p, 1, 3, 5, 6, 1)
  check("turned: now the press", p.w:step().phase, "press")
  press(p, 13)
  check("the knob works", (result(p, "Menu knob")), "works")
  next_step(p)
  check("then the display, which the rest may be read on", step(p), "Display")
  answer(p, "yes")
  next_step(p)
  check("then USB MIDI", step(p), "USB MIDI")
  p.midi.usb = 1
  run(p, 40)
  check("USB MIDI works", (result(p, "USB MIDI")), "works")
  next_step(p)
  check("then the MIDI socket", step(p), "MIDI IN socket")
  has("the socket: its pin", table.concat(p.w:view(p.now).help, " "), "GPIO 15 (pin 10)")
  run(p, walk.OptionalMs + 100)
  check("no socket: passed over sooner", (result(p, "MIDI IN socket")), "skipped")
  next_step(p)
  check("then the LED", step(p), "MIDI LED")
  has("the LED: its pin", table.concat(p.w:view(p.now).help, " "), "GPIO 24 (pin 18)")
  run(p, 1000)
  local lit, dark = 0, 0
  for _ = 1, 100 do run(p, 20) if p.leds[24] then lit = lit + 1 else dark = dark + 1 end end
  check("the LED is mostly lit", lit > 3 * dark and dark > 5, true)
  answer(p, "yes")
  check("the LED is the MIDI LED again", p.back, "midi_led")
  next_step(p)
  check("then the sound", step(p), "Sound")
  check("it plays", p.playing, true)
  answer(p, "yes")
  check("and stops", p.playing, false)
  next_step(p)
  check("last, to keep it", step(p), "Finished")
  answer(p, "yes")
  check("kept, with nothing changed", p.saved and next(p.saved), nil)
  next_step(p)
  check("done", p.w.ended, "done")
  check("nothing was switched off", next(p.later), nil)
  check("what could answer", table.concat(p.log, " "), "knob switch midi")

  -- Clock and data swapped: it counts to the left, is taken the other way round, and asked again
  p = pi()
  run(p, 40)
  turn(p, 1, 4, 6, 5, 1)
  local e = p.set["controls.encoders"][1]
  check("swapped wires: nothing is changed at once", e.clock .. " " .. e.data, "5 6")
  has("swapped wires: asked again", p.w:view(p.now).text, "Once more, to be sure")
  pause(p)
  turn(p, 1, 4, 6, 5, 1)
  e = p.set["controls.encoders"][1]
  check("swapped wires: changed round", e.clock .. " " .. e.data, "6 5")
  check("swapped wires: it turns", p.w:step().phase, "press")
  press(p, 13)
  has("swapped wires", select(2, result(p, "Menu knob")), "changed round")
  check("the settings' own table is as it was", p.file["controls.encoders"][1].clock, 5)

  -- The scale answered by MIDI: the first note of the answer ends it, so "try again" starts it again
  p = pi { ["controls.encoders"] = {} }
  p.can = true
  run(p, 40)
  while step(p) ~= "Sound" do answer(p, "off") next_step(p) end
  check("the scale plays", p.playing, true)
  p.playing = false                     -- (demo.lua's own, at a note on)
  answer(p, "again")
  check("louder, and it plays again", p.playing and p.set["sound.master_volume"] > 27, true)

  -- A loose data wire, turned and pressed as docs/wiring.md says: no wires are swapped
  p = pi()
  run(p, 40)
  for _ = 1, 3 do
    for _ = 1, 3 do moves(p, 5, 0) run(p, 100) moves(p, 5, 1) run(p, 100) end
    press(p, 13)
  end
  local loose = p.set["controls.encoders"][1]
  check("a loose data wire and presses: the pins stay", loose.clock .. " " .. loose.data .. " " .. loose.switch, "5 6 13")

  -- An encoder with a pin that something else has: passed over, and the next is asked of
  p = pi { ["controls.encoders"] = { { clock = 18, data = 19, turn = "menu" }, { clock = 5, data = 6, turn = "volume:4" } } }
  p.left_out = { ["controls.encoders1"] = true }
  run(p, 40)
  check("an encoder left out is passed over", step(p), "Volume knob")
  check("and is not working yet", (result(p, "Menu knob")), "off")

  -- Wired rightly, but turned to the left at first
  p = pi()
  run(p, 40)
  turn(p, 1, 9, 5, 6, -1)               -- (one long turn is one try)
  check("a long turn to the left: nothing is changed", p.set["controls.encoders"][1].clock, 5)
  pause(p)
  turn(p, 1, 4, 5, 6, 1)
  e = p.set["controls.encoders"][1]
  check("turned to the left, then the right: left as wired", e.clock .. " " .. e.data, "5 6")
  check("and it turns", p.w:step().phase, "press")

  -- Data and switch swapped: the switch's pin turns with the clock
  p = pi()
  run(p, 40)
  turn(p, 1, 3, 5, 13, 1)
  e = p.set["controls.encoders"][1]
  check("data and switch swapped: taken so", e.clock .. " " .. e.data .. " " .. e.switch, "5 13 6")
  turn(p, 1, 4, 5, 13, 1)
  press(p, 6)
  check("data and switch swapped: it works", (result(p, "Menu knob")), "works")

  -- On other pins, that nothing uses; its switch too. One found before is not taken until it turns
  p = pi()
  p.knobs = { { clock = 22, data = 23 } }
  run(p, 40)
  check("elsewhere: not before it turns", p.set["controls.encoders"][1].clock, 5)
  moves(p, 22, 1) moves(p, 23, 1) moves(p, 22, 1) moves(p, 23, 1)
  run(p, 40)
  e = p.set["controls.encoders"][1]
  check("elsewhere: used there", e.clock .. " " .. e.data .. " " .. e.switch, "22 23 13")
  has("elsewhere: said", p.w:view(p.now).text, "Found it, on GPIO 22 (pin 15) and GPIO 23 (pin 16)")
  turn(p, 1, 4, 22, 23, 1)
  press(p, 24)
  check("elsewhere: its switch's pin", p.set["controls.encoders"][1].switch, 24)
  check("elsewhere: its switch found", (result(p, "Menu knob")), "works")

  -- One wire in another hole: used there; and the switch's, and a button's
  p = pi { ["controls.buttons"] = { { pin = 27, click = "panic" } } }
  run(p, 40)
  turn(p, 1, 3, 5, 9, 1)
  e = p.set["controls.encoders"][1]
  check("the data wire elsewhere", e.clock .. " " .. e.data, "5 9")
  turn(p, 1, 4, 5, 9, 1)
  press(p, 17)
  check("the switch's wire elsewhere", p.set["controls.encoders"][1].switch, 17)
  check("it works", (result(p, "Menu knob")), "works")
  next_step(p)
  press(p, 22)
  check("a button's wire elsewhere", p.set["controls.buttons"][1].pin, 22)
  check("the button works", (result(p, "Button 1")), "works")

  -- Two knobs, and the other one is turned: said; turned again: that one it is
  local function two() return pi { ["controls.encoders"] = { { clock = 5, data = 6, switch = 13, turn = "menu" },
                                                             { clock = 12, data = 16, switch = 26, turn = "volume:4" } } } end
  p = two()
  run(p, 40)
  turn(p, 2, 4, 12, 16, 1)
  has("the other knob: said", p.w:view(p.now).text, "The settings have that one as the volume knob")
  pause(p)
  turn(p, 1, 5, 5, 6, 1)
  check("then the right one", p.w:step().phase, "press")
  press(p, 26)
  has("the other's press: said", p.w:view(p.now).text, "That pressed the volume knob")
  pause(p)
  press(p, 13)
  check("then its own", (result(p, "Menu knob")), "works")
  next_step(p)
  turn(p, 1, 4, 5, 6, 1)
  has("the one that was tried: said", p.w:view(p.now).text, "That was the menu knob, which works")
  pause(p)
  turn(p, 1, 4, 5, 6, 1)
  check("the one that was tried stays what it is", p.set["controls.encoders"][1].clock, 5)
  p = two()
  run(p, 40)
  turn(p, 2, 4, 12, 16, 1)
  pause(p)
  turn(p, 2, 4, 12, 16, 1)
  e = p.set["controls.encoders"]
  check("the other knob twice: they change places", ("%s %s %s, %s, %s %s %s, %s"):format(e[1].clock, e[1].data, e[1].switch, e[1].turn,
    e[2].clock, e[2].data, e[2].switch, e[2].turn), "12 16 26, menu, 5 6 13, volume:4")
  turn(p, 1, 5, 12, 16, 1)
  press(p, 26)
  check("and it works", (result(p, "Menu knob")), "works")

  -- The same, and that knob has a wire astray as well: they change places, and then the wire
  p = two()
  run(p, 40)
  turn(p, 2, 4, 12, 26, 1)
  has("the other knob, with a wire astray: said", p.w:view(p.now).text, "The settings have that one as the volume knob")
  pause(p)
  turn(p, 2, 4, 12, 26, 1)
  turn(p, 1, 3, 12, 26, 1)
  turn(p, 1, 4, 12, 26, 1)
  e = p.set["controls.encoders"][1]
  check("then it is the one asked of, and its wire is found", e.clock .. " " .. e.data .. " " .. e.switch, "12 26 16")

  -- Pins trade places: no two wires of a knob are ever on one pin
  local watch = require "pinsafe.watch"
  local function wires(e) return ("%s %s %s"):format(e.clock, e.data, tostring(e.switch)) end
  local knob = { clock = 5, data = 6, switch = 13 }
  check("rewired: a free pin", wires(watch.rewired(knob, { data = 9 })), "5 9 13")
  check("rewired: its own switch's", wires(watch.rewired(knob, { data = 13 })), "5 13 6")
  check("rewired: two at once", wires(watch.rewired(knob, { clock = 13, data = 5 })), "13 5 6")
  check("rewired: round", wires(watch.rewired(knob, { clock = 6, data = 5 })), "6 5 13")
  check("rewired: three", wires(watch.rewired(knob, { clock = 6, data = 13, switch = 5 })), "6 13 5")
  check("rewired: a switch on its clock", wires(watch.rewired(knob, { switch = 5 })), "13 6 5")
  check("rewired: the first is as it was", wires(knob), "5 6 13")
  local crossed = watch.take({ { clock = 5, data = 6, switch = 13 }, { clock = 12, data = 16, switch = 26 } }, 1, { data = 16 })
  check("taken from another knob: they exchange", wires(crossed[1]) .. ", " .. wires(crossed[2]), "5 16 13, 12 6 26")

  -- The wires of two knobs crossed: one's data on the other's pin, and the other way round
  p = two()
  run(p, 40)
  turn(p, 1, 3, 5, 16, 1)
  e = p.set["controls.encoders"]
  check("crossed wires: exchanged", wires(e[1]) .. ", " .. wires(e[2]), "5 16 13, 12 6 26")
  turn(p, 1, 4, 5, 16, 1)
  check("crossed wires: it turns", p.w:step().phase, "press")

  -- A knob that rests with both pins low at every other click
  p = pi()
  run(p, 40)
  for i = 1, 8 do
    local l = i % 2 == 0 and 1 or 0
    p.level[5], p.moved[5] = l, (p.moved[5] or 0) + 1
    run(p, 20)
    p.level[6], p.moved[6] = l, (p.moved[6] or 0) + 1
    if l == 1 then p.net[1] = p.net[1] + 1 end
    run(p, 400)
  end
  check("two clicks a step: set so", p.set["controls.encoders"][1].resolution, "half")
  p = pi()
  run(p, 40)
  turn(p, 1, 5, 5, 6, 1)
  check("four changes a click: left so", p.set["controls.encoders"][1].resolution, nil)

  -- Switched off, tried again, and no switch
  p = pi { ["controls.encoders"] = { { clock = 5, data = 6, switch = 13, turn = "menu" }, { clock = 12, data = 16, switch = 26, turn = "volume:4" } } }
  run(p, 40)
  answer(p, "yes")
  check("yes to a knob that was not seen to turn: not taken", step(p), "Menu knob")
  answer(p, "again")
  has("again: the advice as well", table.concat(p.w:view(p.now).help, " "), "advice on knob 1")
  answer(p, "off")
  check("off", (result(p, "Menu knob")), "off")
  check("off: at the end, its pins", p.later[1], "5 6 13")
  next_step(p)
  check("the next knob", step(p), "Volume knob")
  turn(p, 2, 4, 12, 16, 1)
  answer(p, "off")
  check("off, once it turned: the switch alone", p.later.switch, 2)

  -- An LED lit when its pin is low; an OLED of another height; a quiet output
  p = pi { ["controls.encoders"] = {}, ["midi_led.pin"] = 24, ["display.type"] = "ssd1306", ["ssd1306.height"] = 32,
           ["ssd1306.controller"] = "ssd1306" }
  p.usb = 0
  run(p, 40)
  run(p, walk.OptionalMs + 100) next_step(p)
  run(p, walk.OptionalMs + 100) next_step(p)
  check("nothing plugged in: no one is missed", p.w.ended, nil)
  check("the LED", step(p), "MIDI LED")
  answer(p, "again")
  run(p, 40)
  answer(p, "yes")
  check("the LED the other way round", p.set["midi_led.active_low"], true)
  next_step(p)
  answer(p, "again")
  check("the OLED: another way", p.set["ssd1306.height"] .. p.set["ssd1306.controller"], "64sh1106")
  answer(p, "again")
  check("the OLED: the last way", p.set["ssd1306.height"] .. p.set["ssd1306.controller"], "64ssd1306")
  answer(p, "yes")
  next_step(p)
  answer(p, "again")
  answer(p, "again")
  check("louder each time", p.set["sound.master_volume"], 63)
  for _ = 1, 9 do answer(p, "again") end
  check("but not for ever", p.set["sound.master_volume"], steps.LoudestVolume)
  answer(p, "yes")
  next_step(p)
  answer(p, "yes")
  check("kept: the LED, the OLED, the volume", p.saved["midi_led.active_low"] and p.saved["ssd1306.height"] == 64
    and p.saved["sound.master_volume"] == 100, true)

  -- Turned up, tried otherwise, and neither heard nor read: nothing of that is kept
  p = pi { ["controls.encoders"] = {}, ["display.type"] = "ssd1306", ["ssd1306.height"] = 32, ["ssd1306.controller"] = "ssd1306" }
  p.usb = 0
  run(p, 40) run(p, walk.OptionalMs + 100) next_step(p) run(p, walk.OptionalMs + 100) next_step(p)
  check("not read: the display", step(p), "Display")
  answer(p, "again") answer(p, "off")
  check("not read: its settings are as they were", p.set["ssd1306.height"] .. p.set["ssd1306.controller"], "32ssd1306")
  next_step(p)
  for _ = 1, 4 do answer(p, "again") end
  check("not heard: loud", p.set["sound.master_volume"], 99)
  answer(p, "off")
  check("not heard: as it was", p.set["sound.master_volume"], 27)
  next_step(p)
  has("the end names them", table.concat(p.w:view(p.now).brief, " "), "Not working: Display Sound Keep the rest?")
  answer(p, "off")
  check("the end: what a small display says", type(p.w.note.brief) == "table" and p.w.note.brief[1], "Kept")

  -- With a knob the display is asked of next; with nothing that can answer, later
  p = pi { ["display.type"] = "hd44780" }
  p.can = false
  run(p, walk.WaitMs + 1000)
  check("the first step waits longer: the guide has to be found", step(p), "Menu knob")
  run(p, walk.FirstMs - walk.WaitMs) next_step(p)
  check("nothing can answer yet: not the display", step(p), "USB MIDI")
  p.can = true
  p.midi.usb = 1
  run(p, 40) next_step(p)
  p.midi.serial = 1
  run(p, 40) next_step(p)
  check("but then, before the other questions", step(p), "Display")
  check("and all are there still", p.w:view(p.now).count, 6)

  -- An answer that comes as the next step begins was meant for the last
  p = pi { ["controls.encoders"] = {} }
  run(p, 40)
  p.midi.usb = 1
  run(p, 20 + walk.NoteMs + 40)
  check("the next step", step(p), "MIDI IN socket")
  p.w:answer("off", p.now)
  check("too soon to be meant for it", step(p), "MIDI IN socket")
  check("not answered", (result(p, "MIDI IN socket")), nil)

  -- Something that does not work: named, and it runs again for it
  local function to_the_end(p)
    run(p, 40)
    answer(p, "off") next_step(p)               -- (the knob)
    p.midi.usb = p.midi.usb + 1 run(p, 40) next_step(p)
    p.midi.serial = p.midi.serial + 1 run(p, 40) next_step(p)
    answer(p, "yes") next_step(p)               -- (the sound)
  end
  p = pi()
  to_the_end(p)
  has("something left", p.w:view(p.now).text, "Not working yet: Menu knob")
  answer(p, "yes")
  check("something left: it runs again", p.again, true)
  p = pi()
  to_the_end(p)
  answer(p, "off")
  check("something left, and enough: kept, a normal start", p.saved ~= nil and p.again, false)

  -- A DAC that the settings do not use
  p = pi { ["controls.encoders"] = {}, ["sound.device"] = "pwm" }
  p.unused_dac, p.usb = true, 0
  run(p, 40) run(p, walk.OptionalMs + 100) next_step(p) run(p, walk.OptionalMs + 100) next_step(p)
  has("a DAC not used", p.w:view(p.now).text, "Use the DAC")
  check("a DAC not used: nothing plays yet", p.playing, nil)
  answer(p, "yes")
  check("a DAC not used: set", p.set["sound.device"], "i2s")

  -- No one there; and no way to answer
  p = pi { ["controls.encoders"] = { { clock = 5, data = 6, turn = "menu" }, { clock = 12, data = 16, turn = "volume:4" } },
           ["controls.buttons"] = { { pin = 27, click = "panic" } } }
  run(p, walk.FirstMs + 3 * walk.WaitMs)
  check("no one there: it ends", p.w.ended, "nobody")
  check("no one there: nothing is switched off", next(p.later), nil)
  p = pi { ["controls.encoders"] = {}, ["midi_led.pin"] = 24 }
  p.can, p.usb = false, 0
  run(p, 2 * walk.OptionalMs + 2 * walk.NoteMs + 200)
  check("no way to answer: the LED", step(p), "MIDI LED")
  run(p, walk.NoAnswerMs + 100)
  check("no way to answer: not for long", (result(p, "MIDI LED")), "unsure")
  p.w:stop("ended")
  check("ended", p.w:tick(p.now), false)

  -- Damaged bytes at the socket; the console on its pins
  p = pi { ["controls.encoders"] = {} }
  p.midi.usb = 0
  run(p, 40)
  answer(p, "off")
  check("USB MIDI off", p.blocked, "usb")
  local none = pi { ["controls.encoders"] = {} }
  none.usb = 0
  run(none, 40)
  answer(none, "off")
  check("USB MIDI off, and none is there: that is all", (result(none, "USB MIDI")) .. " " .. tostring(none.blocked), "skipped nil")
  next_step(p)
  p.errors = 9
  run(p, 40)
  has("damaged bytes", p.w:view(p.now).text, "damaged")
  p = pi { ["controls.encoders"] = {} }
  p.errors = nil
  run(p, 40)
  answer(p, "off")
  next_step(p)
  check("the console on its pins: not asked", step(p), "Sound")

  -- The answers
  local a = answers.new()
  a:begin()
  check("keys", ("%s %s %s %s"):format(a:key("y"), a:key("\n"), a:key("N"), a:key("d")), "yes yes again off")
  check("another key", a:key("x"), nil)
  check("keys beside them", a:key("s") or a:key("o") or a:key("t") or a:key("m"), nil)
  check("words", ("%s %s %s %s"):format(a:word("yes"), a:word(" n "), a:word("skip"), tostring(a:word("what"))), "yes again off nil")
  local function thrice(n, t) return tostring(a:note(n, t) or a:note(n, t + 400) or a:note(n, t + 800)) end
  check("a note before a keyboard is proven", thrice(60, 0), "nil")
  a.midi = true
  check("notes", ("%s %s %s %s"):format(thrice(60, 1e4), thrice(38, 2e4), thrice(100, 3e4), thrice(61, 4e4)), "yes again off nil")
  local some
  for i, n in ipairs { 60, 60, 62, 64, 62, 60, 60, 64, 60, 62, 62, 60 } do some = some or a:note(n, 5e4 + i * 300) end
  check("a tune is no answer", some, nil)
  a:note(60, 9e4) a:note(60, 9.1e4)
  check("nor one key now and then", a:note(60, 9.4e4), nil)
  local function click(t, ms) local r1 = a:switch(0, t) local r2 = a:switch(1, t + ms) return r1 or r2 or a:switch(1, t + ms + 500) end
  a.button = "Button 1"
  a:switch(1, 0)
  check("a button: once", click(1000, 100), "yes")
  a:switch(0, 5000) a:switch(1, 5100) a:switch(0, 5200)
  check("a button: twice", a:switch(1, 5300) or a:switch(1, 6000), "again")
  a:switch(0, 9000)
  check("a button: held", a:switch(0, 10100), "off")
  a = answers.new()
  a.knob, a.knob_switch = "Menu knob", true
  a:begin()
  a:switch(1, 0)
  a:turn(1, 10) a:turn(1, 20) a:turn(1, 30) a:turn(-1, 40)
  check("a knob: turned to a choice, pressed", click(1000, 100), "again")
  a.knob_switch = nil
  a:turn(1, 3000)
  check("a knob with no switch: not at once", a:tick(4000), nil)
  check("a knob with no switch: left alone", a:tick(3000 + answers.DwellMs), "off")
  check("a knob with no switch: once", a:tick(20000), nil)
  a:begin()
  check("nothing is taken that was not chosen", a:tick(90000), nil)

  -- Held, where there is no question: passed over
  a = answers.new()
  a:begin()
  check("held since before: nothing", a:hold(0, 0) or a:hold(0, 5000), false)
  a:hold(1, 5100)
  check("pressed for a moment: nothing", a:hold(0, 5200) or a:hold(0, 6000) or a:hold(1, 6100), false)
  a:hold(0, 7000)
  check("held", a:hold(0, 7000 + answers.HoldMs), true)
  check("once", a:hold(0, 20000), false)

  -- The green LED: n blinks and a pause
  local function blinks(sign, n, ms)
    local count, was = 0, false
    for t = 0, ms - 1, 10 do
      local l = blink.lit(sign, t, n)
      if l and not was then count = count + 1 end
      was = l
    end
    return count
  end
  check("LED: three things wrong", blinks("wrong", 3, 3 * 600 + 1600), 3)
  check("LED: well", blinks("well", nil, 2000), 2)
  check("LED: asks", blinks("ask", nil, 4000), 4)
end
