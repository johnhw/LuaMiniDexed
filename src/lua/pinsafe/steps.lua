-- steps.lua: what the walkthrough tries, from the settings: each knob, each button,
-- USB and serial MIDI, each LED, the display, the sound; and at the end, whether to
-- keep what was found. What can be seen to work ticks itself off; for the rest the user
-- is asked. What is wired otherwise than the settings say is adapted to where that can
-- be told. walk.lua says what a step is.
--
--   steps.build(env)         the list for walk.new. env, what they reach the Pi through:
--     get(path)              a setting, as asked for now
--     set(path, value)       set, and to be kept if the user says so at the end:
--                            "live", "reboot", or nil and why not
--     set_for_now(path, value)   set as the walkthrough ends, and never kept
--     leave_out(pins)        what is on them off as the walkthrough ends, never kept
--     leave_switch(slot)     an encoder's switch alone, the same
--     unused_dac()           true: a DAC is there, and the sound goes elsewhere
--     state(pin)             what the survey found there ("open", "high", ...)
--     net(slot)              an encoder's detents to the right less those to the left
--     moved(pin), followed(pin), level(pin)   a pin's changes so far, those that came after another
--                            pin's (watch.lua), and its level (1, 0)
--     in_use(setting, i)     false: that encoder or button is left out, as something else has a pin of it
--     spare()                the pins that nothing uses: a list
--     midi(kind)             the messages so far from "usb" or "serial"
--     usb_midi()             how many USB MIDI devices are plugged in
--     errors()               the serial input's damaged bytes; nil: it is the console's
--     block(kind)            that MIDI input ignored until the next start
--     pin(setting)           the pin that "midi_led" or "fault_led" has; nil: none, as it is shorted
--                            or something else has it (get gives the one asked for)
--     led(setting, high)     its pin driven, if it has one; led_back(setting): it is the LED's again
--     play(on)               the scale
--     advice(id)             pinsafe's steps for "knob 1", "dac", ...: a list of lines
--     brief(id)              the same for a small display: a few words, or nil
--     proven(kind, name, x)  it works, so it can answer: "knob" (x: its slot),
--                            "switch" (x: its pin), "button" (x: its pin), "midi"
--     changes()              what is to be kept: { [path] = value }; lines(): as lines for the
--                            settings file
--     unsolved()             the titles of what does not work yet
--     keep(again)            kept in the settings file, and whether this runs again at the
--                            next start: true, or nil and why
--     again()                the whole walkthrough once more
--     locked()               true if the SD card cannot be written
--
-- (No natives: the host test has an env of its own.)

local advice = require "pinsafe.advice"
local header = require "pinsafe.header"
local util = require "util"
local watch = require "pinsafe.watch"

local M = {}

M.Clicks = 4                    -- a knob's to the right, to be sure
M.OtherMoves = 6                -- changes of another knob's pins: that one is being turned
M.RestMs = 250                  -- a knob that has not moved for so long is at rest between clicks
M.VolumeStep = 18               -- the master volume's, louder at each "try again", up to
M.LoudestVolume = 100
M.PauseMs = 1000                -- "once more" is a try of its own: the hand has been still so long
M.WarnMs = 15000                -- nothing seen for so long: the wiring's advice as well

local name, names = header.name, header.names

-- What a small display says, at most small.Width letters a line, and still: docs/lcd_guide.md
-- has each of these words, and what to do (the host test pinsafe looks for them there).
-- text and help are the same in full
M.Briefs = {
  turn = "Turn right >>", good = "Good! Go on >>", found = "Found! Turn >>", fixed = "Fixed! Turn >>",
  left = "Left? Again >>", other = "The other one!", swap = { "The other one?", "Or go on >>" }, this = "This one! >>",
  press = "Now press it", press_again = "Press it again",
  button = "Press it",
  usb = "Play some notes", plug = { "Plug in a", "USB keyboard,", "and play it" },
  serial = "Play some notes", damaged = "Damaged bytes",
  led = { "Is it lit?", "(flashes: No)" }, led_again = { "Lit this way?", "(flashes: No)" },
  display = "Is this clear?", display_again = "Is this better?",
  sound = "Hear a scale?", sound_again = "Hear it now?", dac = "Use the DAC?",
  keep = "Keep all this?", broken = "Not working:", keep_rest = "Keep the rest?",
}
M.Finished = {                  -- the words, and what each does; how it ended, in two lines
  well = { words = { "Keep", "Redo", "No" }, means = { "Keep, all done", "All once more", "Keep nothing" } },
  rest = { words = { "Keep", "Redo", "End" }, means = { "Keep, ask again", "All once more", "Keep, all done" } },
  kept = { "Kept", "All done: play!" }, again = { "Kept so far", "Fix the others" },
  none = { "Nothing kept", "Asks next time" }, failed = { "Could not save", "See the report" },
}
M.Changed = "Works, changed"    -- (the settings were made to fit the wires)

-- What moved on the pins nothing uses since they were noted: a wire in the wrong hole
-- shows itself so. stray(least): the one that moved the most, at least so often
local function strays(env)
  local base = {}
  for _, g in ipairs(env.spare()) do base[g] = env.moved(g) end
  return function(least)
    local best, most
    for g, was in pairs(base) do
      local n = env.moved(g) - was
      if n >= least and (not most or n > most) then best, most = g, n end
    end
    return best
  end
end

-- A small display's further lines, once nothing has come for a while: the pins as the
-- settings have them, and what is found of the wiring
local function hints(env, step, now, pins, id)
  if not (step.shown or now - step.since >= M.WarnMs) then return nil end
  local out = { "GPIO " .. table.concat(pins, " ") }
  out[2] = env.brief(id)
  return out
end

-- lines (the wires), and once nothing has come for a while (or at once, now is nil) what is found of them
local function with_advice(env, step, now, id, lines)
  if step.shown or not now or now - step.since >= M.WarnMs then
    for _, l in ipairs(env.advice(id)) do lines[#lines + 1] = l end
  end
  return lines
end

local LeftOut = "something else has a pin of it: see the report"

---------------------------------------------------------------------------
-- A knob: to the right, then pressed

-- (tried: { [slot] = true }, the knobs that have been seen to work: they stay what they are)
local function knob_step(env, slot, first, tried)
  local s = { title = advice.knob_name(first, slot), slot = slot }
  local function e() return (env.get("controls.encoders") or {})[slot] or first end
  local function change(fields)
    local list = util.copy(env.get("controls.encoders") or {})
    if not list[slot] then return end
    env.set("controls.encoders", watch.take(list, slot, fields))
  end

  local function say(brief, text) s.briefly, s.said = M.Briefs[brief], text end

  local function mark(now)      -- (counted from here)
    local k = e()
    s.net = env.net(slot)
    local function since(count)
      local was = {}
      for g = 4, 27 do was[g] = count(g) end
      return function(g) return count(g) - (was[g] or 0) end
    end
    s.since_mark, s.followed = since(env.moved), since(env.followed)
    s.switch = k.switch and env.moved(k.switch) or 0
    s.pins, s.since, s.seen_net, s.shown = { k.clock, k.data, k.switch }, now, s.net, nil
    s.rests, s.rest_of, s.rest_at = { [0] = 0, 0, 0, 0 }, nil, now
    s.stray = strays(env)
    s.others = {}
    for o, x in ipairs(env.get("controls.encoders") or {}) do
      if o ~= slot then s.others[o] = { net = env.net(o), switch = x.switch and env.moved(x.switch) or 0 } end
    end
  end
  function s:skip() if not env.in_use("controls.encoders", slot) then return LeftOut, "off" end end
  function s:start(now)
    self.phase, self.left, self.mistaken, self.pause = "turn", false, {}, nil
    say()
    mark(now)
  end

  -- Another knob than the one asked of was turned, or pressed: said the first time; the
  -- second time it is this one, and the two change places (their pins; or their switches'),
  -- unless that one has been tried
  local function other_knob(now, wires, moved)
    local list = env.get("controls.encoders") or {}
    for o, was in pairs(s.others) do
      local x, k = list[o], list[slot]
      if x and k and moved(o, x, was) then
        local its = advice.knob_name(x, o)
        s.mistaken[o] = (s.mistaken[o] or 0) + 1
        if s.mistaken[o] >= 2 and not tried[o] then
          list = util.copy(list)
          for _, wire in ipairs(wires) do list[slot][wire], list[o][wire] = x[wire], k[wire] end
          env.set("controls.encoders", list)
          s.mistaken[o] = 0
          mark(now)
          if #wires == 1 then say("press_again", "Their switches are changed round, then. Press it once more.")
          else say("this", ("This one is the %s, then. Go on turning it to the right."):format(s.title:lower())) end
          s.adapted = true
          return true
        end
        mark(now)
        s.pause = now
        if tried[o] then
          say("other", ("That was the %s, which works. Now the other one; or D, if there is no other."):format(its:lower()))
        elseif #wires == 1 then
          say("other", ("That pressed the %s. Press the one that you have just turned."):format(its:lower()))
        else
          say("swap", ("The settings have that one as the %s. Turn the other one; or go on with it, and it is the %s."):format(
            its:lower(), s.title:lower()))
        end
        return true
      end
    end
  end
  -- (by its pins, while none of this one's moves: with a wire astray it counts no clicks)
  local function other_turned(o, x, was)
    if math.abs(env.net(o) - was.net) >= M.Clicks then return true end
    local k = e()
    return s.since_mark(k.clock) + s.since_mark(k.data) == 0 and s.since_mark(x.clock) + s.since_mark(x.data) >= M.OtherMoves
  end
  local function other_pressed(_, x, was)
    return x.switch and env.moved(x.switch) - was.switch >= 2 and env.level(x.switch) == 1
  end

  -- Where the knob stops between clicks says how many changes a click is: both pins high
  -- each time, four; high and low in turn, two; anywhere, one
  local function rest(k, now)
    local at = env.level(k.clock) * 2 + env.level(k.data)
    if at ~= s.rest_of then s.rest_of, s.rest_at, s.rested = at, now, false
    elseif not s.rested and now - s.rest_at >= M.RestMs then
      s.rests[at], s.rested = s.rests[at] + 1, true
    end
  end
  local function resolution(k)
    local r = s.rests
    local all = r[0] + r[1] + r[2] + r[3]
    local is = all >= 4 and (r[1] + r[2] >= 2 and "quarter" or r[0] >= 2 and "half") or nil
    if is and (k.resolution or "full"):lower() == "full" then
      change { resolution = is }
      s.adapted = true
      return (" (%s clicks for each step of most knobs: set so)"):format(is == "half" and "two" or "four")
    end
    return ""
  end

  -- After a message that asks for another try: what the hand was doing goes on for a while,
  -- and is no answer to it. True until it was still
  local function pausing(now)
    if not s.pause then return false end
    local all = 0
    for g = 4, 27 do all = all + env.moved(g) end
    if all ~= s.all then s.all, s.pause = all, now end
    if now - s.pause < M.PauseMs then return true end
    s.pause = nil
    mark(now)
    return false
  end

  function s:check(now)
    if pausing(now) then return end
    local k = e()
    if self.phase == "turn" then
      if k.clock ~= self.pins[1] or k.data ~= self.pins[2] then        -- (found elsewhere: pinsafe.lua)
        say("found", ("Found it, on %s. Go on turning it to the right."):format(names { k.clock, k.data }))
        self.elsewhere, self.adapted = true, true
        mark(now)
        return "active"
      end
      rest(k, now)
      local net = env.net(slot) - self.net
      if net >= M.Clicks or (net <= -M.Clicks and self.left) then
        self.swapped = net < 0
        if self.swapped then
          change { clock = k.data, data = k.clock }
          self.adapted = true
        end
        self.found = (self.swapped and ("it turned the wrong way: %s changed round"):format("clock and data")
          or self.elsewhere and ("it works, on %s"):format(names { k.clock, k.data }) or "it turns") .. resolution(k)
        env.proven("knob", self.title, slot)
        tried[slot] = true
        if not k.switch then return "works", self.found, self.adapted and M.Changed end
        self.phase, self.mistaken = "press", {}
        say()
        mark(now)
        return "active"
      elseif net <= -M.Clicks then
        -- (turned to the left, or its two wires swapped: the second time tells)
        self.left = true
        self.pause = now
        say("left", "That counted to the left. Once more, to be sure: to the right, clockwise as you look at the knob.")
        mark(now)
        return "active"
      end
      -- (one wire in another hole, its own switch's, one that nothing uses or another knob's
      -- not tried yet: that pin turns with the one that is right)
      local holes = env.spare()
      for o, x in ipairs(env.get("controls.encoders") or {}) do
        if o ~= slot and not tried[o] then
          for _, g in ipairs { x.clock, x.data, x.switch } do holes[#holes + 1] = g end
        end
      end
      local fields, what = watch.misfit(k, self.since_mark, self.followed, holes)
      if fields then
        change(fields)
        self.elsewhere, self.adapted = self.elsewhere or what == "elsewhere", true
        say("fixed", what == "swapped" and "Two of its wires are swapped, and are taken as they are. Go on turning it to the right."
          or ("One of its wires is on %s: it is used there. Go on turning it to the right."):format(name(fields.data or fields.clock)))
        mark(now)
        return "active"
      end
      if net == 0 and other_knob(now, { "clock", "data", "switch" }, other_turned) then return "active" end
      if env.net(slot) ~= self.seen_net then
        if net > 0 then say("good", "Good. Go on, to the right.") end
        self.seen_net = env.net(slot)
        return "active"
      end
    else
      if k.switch and (k.switch ~= self.pins[3] and self.pins[3] ~= nil
                       or env.moved(k.switch) - self.switch >= 2 and env.level(k.switch) == 1) then
        env.proven("switch", self.title, k.switch)
        return "works", self.found .. ", and its switch works", self.adapted and M.Changed
      end
      if other_knob(now, { "switch" }, other_pressed) then return "active" end
      -- (pressed, on a pin nothing uses: down and up again, and not turned)
      local turned = env.moved(k.clock) + env.moved(k.data)
      if turned ~= self.turned then self.turned, self.turned_at = turned, now end
      local g = now - self.turned_at >= M.RestMs and self.stray(2)
      if g and env.level(g) == 1 then
        change { switch = g }
        env.proven("switch", self.title, g)
        return "works", ("%s, and its switch works, on %s"):format(self.found, name(g)), M.Changed
      end
    end
  end

  function s:text()
    if self.phase == "press" then return self.said or "It turns. Now press it, and let go." end
    return self.said or "Turn it to the right (clockwise), a click at a time, five clicks or so."
  end
  function s:brief() return self.briefly or self.phase == "press" and M.Briefs.press or M.Briefs.turn end
  function s:hints(now)
    local k = e()
    return hints(env, self, now, self.phase == "press" and { k.switch } or { k.clock, k.data, k.switch }, "knob " .. slot)
  end
  function s:help(now)
    local k = e()
    return with_advice(env, self, now, "knob " .. slot, {
      ("Its wires: clock (CLK) on %s, data (DT) on %s%s; + to 3.3 V, GND to ground."):format(name(k.clock),
        name(k.data), k.switch and ", switch (SW) on " .. name(k.switch) or "") })
  end
  function s:yes()
    if self.phase == "turn" then return false end       -- (it must be seen to turn: what it does is asked of it later)
    return self.found .. "; its switch was not seen"
  end
  function s:again(now)
    self:start(now)
    self.shown = true
  end
  function s:off()
    local k = e()
    if self.phase == "press" then
      -- (the switch alone: a list with this encoder's pins and what its turning does)
      env.leave_switch(slot)
      return self.found .. "; its switch is off until the next start", "Turns, no press"
    end
    env.leave_out { k.clock, k.data, k.switch }
  end
  function s:silent()
    if self.phase == "press" then return self.found .. "; its switch was not pressed", "Turns, no press" end
  end
  return s
end

---------------------------------------------------------------------------
-- A button

local function button_step(env, i, b)
  local s = { title = "Button " .. i, pin = b.pin, brief = M.Briefs.button }
  function s:skip() if not env.in_use("controls.buttons", i) then return LeftOut, "off" end end
  function s:start(now) self.base, self.since, self.stray = env.moved(b.pin), now, strays(env) end
  function s:check()
    if env.moved(b.pin) - self.base >= 2 and env.level(b.pin) == 1 then
      env.proven("button", self.title, b.pin)
      return "works", "it works"
    end
    local g = env.moved(b.pin) == self.base and self.stray(2)
    if g and env.level(g) == 1 then
      local list = util.copy(env.get("controls.buttons"))
      list[i].pin = g
      env.set("controls.buttons", list)
      env.proven("button", self.title, g)
      b, s.pin = list[i], g
      return "works", "it works, on " .. name(g), M.Changed
    end
  end
  function s:text() return "Press it, and let go." end
  function s:hints(now) return hints(env, self, now, { b.pin }, "button " .. b.pin) end
  function s:help(now)
    return with_advice(env, self, now, "button " .. b.pin,
      { ("One side of it to %s, the other to ground."):format(name(b.pin)) })
  end
  function s:again(now) self:start(now) self.shown = true end
  function s:off() env.leave_out { b.pin } end
  return s
end

---------------------------------------------------------------------------
-- MIDI in

local function usb_step(env)
  local s = { title = "USB MIDI" }
  function s:start() self.base = env.midi("usb") end
  function s:optional() return env.usb_midi() == 0 end
  function s:check()
    if env.midi("usb") > self.base then
      env.proven("midi", "USB MIDI")
      return "works", "notes come in"
    end
  end
  function s:text()
    return env.usb_midi() > 0 and "A USB MIDI device is there. Play some notes on it."
      or "Plug your MIDI keyboard into one of the Pi's USB sockets, and play some notes."
  end
  function s:brief() return env.usb_midi() > 0 and M.Briefs.usb or M.Briefs.plug end
  s.help = { "Any of the Pi's large USB sockets. Some leads only charge: if nothing comes, try another." }
  function s:off() env.block("usb") return "ignored until the next start" end
  return s
end

local function serial_step(env)
  local s = { title = "MIDI IN socket", small = "MIDI IN" }
  function s:skip() if env.errors() == nil then return "the serial console has its pins" end end
  function s:start(now) self.base, self.bad, self.since = env.midi("serial"), env.errors() or 0, now end
  function s:optional() return env.state(15) == "open" and env.state(14) ~= "high" end
  function s:check()
    if env.midi("serial") > self.base then
      env.proven("midi", "MIDI IN")
      return "works", "notes come in"
    end
    if (env.errors() or 0) > self.bad then
      self.bad, self.damaged = env.errors(), true
      return "active"
    end
  end
  function s:text()
    if self.damaged then return "Something comes in, but damaged. Look at the circuit, and play again." end
    return "Join your keyboard's MIDI OUT to the MIDI IN socket (the round one), and play some notes."
  end
  function s:help(now)
    return with_advice(env, self, not self.damaged and now or nil, "midi in",
      { ("Its circuit (an optocoupler) gives its output to %s."):format(name(15)) })
  end
  function s:brief() return self.damaged and M.Briefs.damaged or M.Briefs.serial end
  function s:hints(now) return hints(env, self, now, { 15 }, "midi in") end
  function s:again(now) self:start(now) self.shown = true end
  function s:off() env.block("serial") return "ignored until the next start" end
  return s
end

---------------------------------------------------------------------------
-- An LED: lit, but for a short gap each second, so that its polarity shows

local function led_step(env, setting, title)
  local s = { title = title, asks = true }
  local pin = env.get(setting .. ".pin")
  local was = env.get(setting .. ".active_low") == true
  function s:skip()
    if not env.pin(setting) then return "its pin is shorted, or something else has it: see the report", "off" end
  end
  function s:start() self.low, self.tried = was, false end
  function s:tick(now)
    local lit = now % 1000 < 850
    if lit ~= self.lit then
      self.lit = lit
      env.led(setting, lit ~= self.low)
    end
  end
  function s:finish() env.led_back(setting) end
  function s:text()
    return self.low ~= was and "Taken the other way round. Is it lit now, going out for a moment each second?"
      or "Is it lit, going out for a moment each second? (Dark, with short flashes, is a no.)"
  end
  function s:brief()
    if not self.tried then return { title .. ":", unpack(M.Briefs.led) } end
    return { M.Briefs.led_again[1], M.Briefs.led_again[2], "GPIO " .. pin }
  end
  s.help = { ("%s, a resistor (330 Ohm), the LED's long leg; its short leg to ground."):format(name(pin)),
             "Dark whatever you try: turn the LED round, then look at the resistor." }
  function s:again() self.low, self.lit, self.tried = not self.low, nil, true end
  function s:yes()
    if self.low ~= was then
      env.set(setting .. ".active_low", self.low)
      return "it works, the other way round", M.Changed
    end
    return "it works"
  end
  function s:off() env.leave_out { pin } end
  return s
end

---------------------------------------------------------------------------
-- The display: what can be tried of each kind if it cannot be read

M.Tries = {
  ssd1306 = { { ["ssd1306.height"] = 64, ["ssd1306.controller"] = "ssd1306" },
              { ["ssd1306.height"] = 32, ["ssd1306.controller"] = "ssd1306" },
              { ["ssd1306.height"] = 64, ["ssd1306.controller"] = "sh1106" } },
  st7789 = { { ["st7789.rotation"] = 0 }, { ["st7789.rotation"] = 90 }, { ["st7789.rotation"] = 180 }, { ["st7789.rotation"] = 270 } },
}
local Said = { hd44780 = "LCD", ssd1306 = "OLED", st7789 = "screen" }

local function display_step(env)
  local s = { title = "Display", asks = true, early = true }
  local kind = env.get("display.type")
  local tries = M.Tries[kind] or {}
  function s:skip() return kind == "none" and "none is set up, and none was found" or nil end
  function s:start()
    self.tried, self.read, self.was = 0, false, {}
    for path in pairs(tries[1] or {}) do self.was[path] = env.get(path) end
    for i, t in ipairs(tries) do                -- (from the one it has)
      local same = true
      for path, v in pairs(t) do same = same and env.get(path) == v end
      if same then self.at = i end
    end
    self.at = self.at or #tries
  end
  function s:yes()
    self.read = true
    if self.tried > 0 and #tries > 0 then return "it can be read, driven another way", M.Changed end
  end
  -- (not one of them could be read, or no one said: the settings have what they had)
  function s:finish()
    if self.read or self.tried == 0 then return end
    for path in pairs(tries[1] or {}) do env.set(path, self.was[path]) end
  end
  function s:brief() return self.tried > 0 and M.Briefs.display_again or M.Briefs.display end
  function s:text()
    return ("Can you read this on the small %s, clearly and the right way up?%s"):format(Said[kind] or "display",
      self.tried > 0 and #tries > 0 and " (Another way of driving it: " .. self.tried .. ")" or "")
  end
  function s:help()
    local lines = {}
    if kind == "hd44780" then
      lines[1] = "Lit, but empty or with a row of blocks: turn the small screw on the board behind it (the contrast)."
    end
    for _, l in ipairs(env.advice("display")) do if l ~= lines[1] then lines[#lines + 1] = l end end
    return lines
  end
  function s:again()
    self.tried = self.tried + 1
    if #tries == 0 then return env.set("display.type", kind) end        -- (opened again)
    self.at = self.at % #tries + 1
    for path, v in pairs(tries[self.at]) do env.set(path, v) end
  end
  function s:off()
    env.set_for_now("display.type", "none")
  end
  return s
end

---------------------------------------------------------------------------
-- The sound

local Outputs = { i2s = "the DAC", pwm = "the Pi's headphone socket", hdmi = "the monitor's speakers" }

local function sound_step(env)
  local s = { title = "Sound", asks = true }
  local device = env.get("sound.device")
  function s:skip() if not Outputs[device] then return "sound.device is " .. tostring(device) end end
  function s:start()
    self.volume = env.get("sound.master_volume")
    self.first_volume, self.heard = self.volume, false
    self.use_dac = device ~= "i2s" and env.unused_dac()
    if not self.use_dac then env.play(true) end
  end
  -- (turned up and not heard, as its wire is off: once that is mended it must not be so loud)
  function s:finish()
    env.play(false)
    if not self.heard and self.volume ~= self.first_volume then env.set("sound.master_volume", self.first_volume) end
  end
  function s:brief()
    if self.use_dac then return M.Briefs.dac end
    if not self.again_said then return M.Briefs.sound end
    return device == "i2s" and { M.Briefs.sound_again, "GPIO 18 19 21" } or M.Briefs.sound_again
  end
  function s:yes()
    self.heard = true
    if not self.use_dac then return end
    env.set("sound.device", "i2s")
    return "to the DAC, from the next start"
  end
  function s:text()
    if self.use_dac then
      return ("A DAC is there, but the sound goes to %s. Use the DAC, from the next start?"):format(Outputs[device])
    end
    return ("Do you hear a slow scale from %s?%s"):format(Outputs[device], self.louder and " (Louder now.)" or "")
  end
  function s:help()
    if device == "i2s" then
      return { ("The DAC: BCK to %s, LCK to %s, DIN to %s, GND to ground, VIN to 5 V (pin 2)."):format(name(18), name(19), name(21)),
               "A PCM5102A: its SCK to ground. Is the amplifier on, and turned up?",
               unpack(env.advice("dac")) }
    elseif device == "pwm" then
      return { "Headphones or an amplifier in the Pi's own socket. A Pi 5, 400 and Zero have none." }
    end
    return { "The monitor's own volume, and whether it has speakers." }
  end
  function s:again()
    if self.use_dac then                -- (then what it has is tried)
      self.use_dac = false
      env.play(true)
      return
    end
    self.again_said = true
    if self.volume < M.LoudestVolume then
      self.volume, self.louder = math.min(self.volume + M.VolumeStep, M.LoudestVolume), true
      env.set("sound.master_volume", self.volume)
    end
    env.play(true)              -- (again: a note, as an answer is, has ended it)
  end
  function s:off() return "no sound heard: see the report for its wires", "No sound yet" end
  return s
end

---------------------------------------------------------------------------
-- The end: keep it? What does not work yet is named, and nothing found is lost by any answer

local function keep_step(env)
  local s = { title = "Finished", asks = true, quiet = true }
  local Well = { yes = "Yes, and start normally from now on", again = "No, go through it all again",
                 off = "No, keep nothing, and ask again at the next start" }
  local Not = { yes = "Yes, and run this again at the next start, for the rest", again = "No, go through it all again now",
                off = "Yes, but start normally from now on: leave the rest" }
  function s:skip() return env.locked() and "the SD card is read-only: nothing is kept" or nil end
  function s:start()
    self.rest = env.unsolved()
    self.labels = #self.rest > 0 and Not or Well
    local small = #self.rest > 0 and M.Finished.rest or M.Finished.well
    self.words, self.means = small.words, small.means
  end
  function s:brief()
    if #self.rest == 0 then return M.Briefs.keep end
    local lines = { M.Briefs.broken, unpack(self.rest) }
    lines[#lines + 1] = M.Briefs.keep_rest
    return lines
  end
  function s:text()
    local found = next(env.changes())
    if #self.rest > 0 then
      return ("Not working yet: %s. Keep what does work%s?"):format(table.concat(self.rest, ", "), found and ", as it was found" or "")
    end
    return found and "All of it works. Keep it so on the SD card?" or "All of it works. Start normally from now on?"
  end
  function s:help()
    local lines = env.lines()
    if #self.rest > 0 then
      table.insert(lines, 1, "WIRING-REPORT.txt on the SD card says what to look at. Switch off, put it right, and start again.")
      table.insert(lines, 2, "You do not have one of these? Then nothing is wrong: start normally.")
    end
    return lines
  end
  local function keep(again)
    local ok, why = env.keep(again)
    if not ok then return "could not be kept: " .. tostring(why) .. ". The report has the lines to copy", M.Finished.failed end
    if again then return "kept; this runs again at the next start", M.Finished.again end
    return "kept: from now on it starts normally", M.Finished.kept
  end
  function s:yes() return keep(#self.rest > 0) end
  function s:again() env.again() end
  function s:off()
    if #self.rest > 0 then return keep(false) end
    return "not kept: it all runs again at the next start", M.Finished.none
  end
  function s:silent() return "nothing was kept: it runs again at the next start", M.Finished.none end
  return s
end

function M.build(env)
  local list = {}
  local function add(step) list[#list + 1] = step end
  local tried = {}
  for slot, e in ipairs(env.get("controls.encoders") or {}) do add(knob_step(env, slot, e, tried)) end
  for i, b in ipairs(env.get("controls.buttons") or {}) do add(button_step(env, i, b)) end
  local has_controls = #list > 0
  if has_controls then add(display_step(env)) end       -- (early: it may be all that the rest is read on)
  add(usb_step(env))
  add(serial_step(env))
  if env.get("midi_led.pin") then add(led_step(env, "midi_led", "MIDI LED")) end
  if env.get("fault_led.pin") then add(led_step(env, "fault_led", "Fault LED")) end
  if not has_controls then add(display_step(env)) end
  add(sound_step(env))
  add(keep_step(env))
  return list
end

return M
