-- steps.lua: what the walkthrough tries, from the settings: each knob, each button,
-- USB and serial MIDI, each LED, the display, the sound; and at the end, whether to
-- keep what was found. What can be seen to work ticks itself off; for the rest the user
-- is asked. What is wired otherwise than the settings say is adapted to where that can
-- be told. walk.lua says what a step is.
--
--   steps.build(env)         the list for walk.new. env, what they reach the Pi through:
--     get(path)              a setting, as asked for now
--     segment_addresses()    the addresses that answered in the survey
--     segment_test(i, on)    start or end the segment pattern on display i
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
--     knobs()                the knobs that turned on such pins: { { clock, data, switch }, ... }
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
    s.since, s.seen_net, s.shown = now, s.net, nil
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
      -- (it does nothing, and a knob turns on pins that nothing uses: there it is)
      for _, x in ipairs(net == 0 and env.knobs() or {}) do
        if self.since_mark(x.clock) >= 2 and self.since_mark(x.data) >= 2 then
          change(x)
          self.elsewhere, self.adapted = true, true
          say("found", ("Found it, on %s. Go on turning it to the right."):format(names { x.clock, x.data }))
          mark(now)
          return "active"
        end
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
      if k.switch and env.moved(k.switch) - self.switch >= 2 and env.level(k.switch) == 1 then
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
      advice.Wires.knob(k) })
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
-- What the parts' steps have in common; each is then a row

-- One that is seen to work: s.pins (its GPIOs) and s.id (its finding, advice.lua), s.wires (a line);
-- begin(s) as it starts, seen(s) as walk.lua's check
local function seen_step(env, s)
  function s:start(now)
    self.since, self.stray = now, strays(env)
    if self.begin then self:begin() end
  end
  s.check = s.seen
  if s.id then
    function s:help(now) return with_advice(env, self, not self.damaged and now or nil, self.id, { self.wires }) end
    function s:hints(now) return hints(env, self, now, self.pins, self.id) end
    function s:again(now) self:start(now) self.shown = true end
  end
  if s.midi then
    function s:off() env.block(self.midi) return "ignored until the next start" end
  else
    s.off = s.off or function(self) env.leave_out(self.pins) end
  end
  return s
end

-- One that is asked of, with a list of ways to try: s.tries, { { [path] = value }, ... }; "try again" takes the
-- next (after the last: the first; the last again if s.once). It begins at the one the settings have. Yes keeps
-- the one it is at (s.works, a text); any other end puts back what was
local function asked_step(env, s)
  local tries = s.tries
  s.asks = true
  local function set(t) for path, v in pairs(t) do env.set(path, v) end end
  function s:start()
    self.tried, self.read, self.was, self.first = 0, false, {}, self.first
    for path in pairs(tries[1] or {}) do self.was[path] = env.get(path) end
    for i, t in ipairs(tries) do if util.same(t, self.was) then self.first = self.first or i end end
    self.at = self.first or #tries
    if self.begin then self:begin() end
  end
  function s:again()
    self.tried = self.tried + 1
    self.at = self.once and math.min(self.at + 1, #tries) or self.at % #tries + 1
    set(tries[self.at])
    if self.next then self:next() end
  end
  function s:yes()
    self.read = true
    if self.tried > 0 and self.at ~= self.first then return self.works, M.Changed end
    return self.as_it_was
  end
  function s:finish()
    if not self.read and self.tried > 0 and self.at ~= self.first then set(self.was) end
    if self.done then self:done() end
  end
  return s
end

---------------------------------------------------------------------------
-- The rows

local function button_step(env, i, b)
  local base
  return seen_step(env, { title = "Button " .. i, pin = b.pin, pins = { b.pin }, id = "button " .. b.pin,
    brief = M.Briefs.button, text = "Press it, and let go.",
    wires = advice.Wires.button(b.pin),
    skip = function() if not env.in_use("controls.buttons", i) then return LeftOut, "off" end end,
    begin = function() base = env.moved(b.pin) end,
    seen = function(s)
      local g = env.moved(b.pin) == base and s.stray(2) or b.pin
      if env.level(g) ~= 1 or g == b.pin and env.moved(g) - base < 2 then return end
      env.proven("button", s.title, g)
      if g == b.pin then return "works", "it works" end
      local list = util.copy(env.get("controls.buttons"))
      list[i].pin = g
      env.set("controls.buttons", list)
      b, s.pin, s.pins = list[i], g, { g }
      return "works", "it works, on " .. name(g), M.Changed
    end })
end

local function notes_come(env, s)
  if env.midi(s.midi) > s.base then
    env.proven("midi", s.small or s.title)
    return "works", "notes come in"
  end
end

local function usb_step(env)
  local function there() return env.usb_midi() > 0 end
  return seen_step(env, { title = "USB MIDI", midi = "usb",
    optional = function() return not there() end,
    begin = function(s) s.base = env.midi("usb") end,
    seen = function(s) return notes_come(env, s) end,
    text = function() return there() and "A USB MIDI device is there. Play some notes on it."
      or "Plug your MIDI keyboard into one of the Pi's USB sockets, and play some notes." end,
    brief = function() return there() and M.Briefs.usb or M.Briefs.plug end,
    help = { "Any of the Pi's large USB sockets. Some leads only charge: if nothing comes, try another." } })
end

local function serial_step(env)
  return seen_step(env, { title = "MIDI IN socket", small = "MIDI IN", midi = "serial", pins = { 15 }, id = "midi in",
    wires = advice.Wires.midi_in(),
    skip = function() if env.errors() == nil then return "the serial console has its pins" end end,
    optional = function() return env.state(15) == "open" and env.state(14) ~= "high" end,
    begin = function(s) s.base, s.bad = env.midi("serial"), env.errors() or 0 end,
    seen = function(s)
      if (env.errors() or 0) > s.bad and env.midi("serial") == s.base then
        s.bad, s.damaged = env.errors(), true
        return "active"
      end
      return notes_come(env, s)
    end,
    text = function(s) return s.damaged and "Something comes in, but damaged. Look at the circuit, and play again."
      or "Join your keyboard's MIDI OUT to the MIDI IN socket (the round one), and play some notes." end,
    brief = function(s) return s.damaged and M.Briefs.damaged or M.Briefs.serial end })
end

-- An LED: lit, but for a short gap each second, so that its polarity shows
local function led_step(env, setting, title)
  local pin, low = env.get(setting .. ".pin"), setting .. ".active_low"
  local was = env.get(low) == true
  return asked_step(env, { title = title, tries = { { [low] = was }, { [low] = not was } }, first = 1,
    works = "it works, the other way round", as_it_was = "it works",
    skip = function()
      if not env.pin(setting) then return "its pin is shorted, or something else has it: see the report", "off" end
    end,
    tick = function(s, now)
      local lit = now % 1000 < 850
      if lit ~= s.lit then
        s.lit = lit
        env.led(setting, lit ~= s.tries[s.at][low])
      end
    end,
    next = function(s) s.lit = nil end,
    done = function() env.led_back(setting) end,
    text = function(s) return s.at == 2 and "Taken the other way round. Is it lit now, going out for a moment each second?"
      or "Is it lit, going out for a moment each second? (Dark, with short flashes, is a no.)" end,
    brief = function(s)
      if s.tried == 0 then return { title .. ":", unpack(M.Briefs.led) } end
      return { M.Briefs.led_again[1], M.Briefs.led_again[2], "GPIO " .. pin }
    end,
    help = { advice.Wires.led(pin),
             "Dark whatever you try: turn the LED round, then look at the resistor." },
    off = function() env.leave_out { pin } end })
end

-- The display: what can be tried of each kind if it cannot be read (an LCD: opened again)
M.Tries = {
  hd44780 = { { ["display.type"] = "hd44780" } },
  ssd1306 = { { ["ssd1306.height"] = 64, ["ssd1306.controller"] = "ssd1306" },
              { ["ssd1306.height"] = 32, ["ssd1306.controller"] = "ssd1306" },
              { ["ssd1306.height"] = 64, ["ssd1306.controller"] = "sh1106" } },
  st7789 = { { ["st7789.rotation"] = 0 }, { ["st7789.rotation"] = 90 }, { ["st7789.rotation"] = 180 }, { ["st7789.rotation"] = 270 } },
}
local Said = { hd44780 = "LCD", ssd1306 = "OLED", st7789 = "screen" }

local function display_step(env)
  local kind = env.get("display.type")
  return asked_step(env, { title = "Display", early = true, tries = M.Tries[kind] or {},
    works = "it can be read, driven another way",
    skip = function() return kind == "none" and "none is set up, and none was found" or nil end,
    brief = function(s) return s.tried > 0 and M.Briefs.display_again or M.Briefs.display end,
    text = function(s)
      return ("Can you read this on the small %s, clearly and the right way up?%s"):format(Said[kind] or "display",
        s.tried > 0 and #s.tries > 1 and " (Another way of driving it: " .. s.tried .. ")" or "")
    end,
    help = function()
      local lines = {}
      if kind == "hd44780" then
        lines[1] = "Lit, but empty or with a row of blocks: turn the small screw on the board behind it (the contrast)."
      end
      for _, l in ipairs(env.advice("display")) do if l ~= lines[1] then lines[#lines + 1] = l end end
      return lines
    end,
    off = function() env.set_for_now("display.type", "none") end })
end

-- The sound: louder at each try. A DAC that is not used is asked of first
local Outputs = { i2s = "the DAC", pwm = "the Pi's headphone socket", hdmi = "the monitor's speakers" }
local SoundHelp = {
  i2s = { "The DAC: " .. advice.Wires.dac(), advice.Wires.pcm5102, "Is the amplifier on, and turned up?" },
  pwm = { "Headphones or an amplifier in the Pi's own socket. A Pi 5, 400 and Zero have none." },
  hdmi = { "The monitor's own volume, and whether it has speakers." },
}
local function sound_step(env)
  local device, volume = env.get("sound.device"), env.get("sound.master_volume")
  local tries = { { ["sound.master_volume"] = volume } }
  while volume < M.LoudestVolume do
    volume = math.min(volume + M.VolumeStep, M.LoudestVolume)
    tries[#tries + 1] = { ["sound.master_volume"] = volume }
  end
  local s = asked_step(env, { title = "Sound", tries = tries, once = true,
    skip = function() if not Outputs[device] then return "sound.device is " .. tostring(device) end end,
    begin = function(s)
      s.use_dac = device ~= "i2s" and env.unused_dac()
      if not s.use_dac then env.play(true) end
    end,
    next = function() env.play(true) end,       -- (again: a note, as an answer is, has ended it)
    done = function() env.play(false) end,
    brief = function(s)
      if s.use_dac then return M.Briefs.dac end
      if s.tried == 0 then return M.Briefs.sound end
      return device == "i2s" and { M.Briefs.sound_again, ("GPIO %d %d %d"):format(header.DAC.bck, header.DAC.lck, header.DAC.din) } or M.Briefs.sound_again
    end,
    text = function(s)
      if s.use_dac then
        return ("A DAC is there, but the sound goes to %s. Use the DAC, from the next start?"):format(Outputs[device])
      end
      return ("Do you hear a slow scale from %s?%s"):format(Outputs[device], s.at > 1 and " (Louder now.)" or "")
    end,
    help = function()
      local lines = { unpack(SoundHelp[device]) }
      if device == "i2s" then for _, l in ipairs(env.advice("dac")) do lines[#lines + 1] = l end end
      return lines
    end,
    off = function() return "no sound heard: see the report for its wires", "No sound yet" end })
  local louder = s.again
  function s:yes()
    if not self.use_dac then self.read = true return end
    env.set("sound.device", "i2s")
    return "to the DAC, from the next start"
  end
  function s:again()
    if not self.use_dac then return louder(self) end
    self.use_dac = false                -- (then what it has is tried)
    env.play(true)
  end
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

-- An address is not proof of a display. Only "yes" allows the first
-- write. Until the pattern is confirmed, stopping restores the old list.
local function segment_step(env, address, index)
  local path = "display.segments"
  local title = ("LED 0x%02X"):format(address)
  local step = { title = title, asks = true, optional = true }
  function step:start()
    self.old, self.keep = env.get(path), false
    self.index, self.alpha, self.level, self.digits = index, false, 5, 4
    if index then self.ok = env.segment_test(index, true) end
  end
  function step:text()
    if not self.index then return "Is this an HT16K33 display? Yes starts the test." end
    if index and not self.ok then return "Display could not start. Check the wiring report." end
    if index then return "All segments, then digits in order from 1?" end
    return ("%d %s, brightness %d. All segments, then %s? Again changes the setting."):format(
      self.digits, self.alpha and "alphanumeric" or "seven-segment", self.level,
      ("1234"):sub(1, self.digits))
  end
  function step:brief()
    if not self.index then return { title, "HT16K33?" } end
    if index then return { title, "Digits in turn?" } end
    return { ("%d %s %d"):format(self.digits, self.alpha and "alpha" or "7-seg", self.level),
             "Digits in turn?" }
  end
  function step:preview()
    local list = util.copy(self.old or {})
    self.index = index or #list + 1
    list[self.index] = { address = address, kind = self.alpha and "alpha" or "seven",
                          brightness = self.level, digits = self.digits }
    if not env.set(path, list) or not env.segment_test(self.index, true) then
      self.index = nil
      env.set(path, self.old)
      return false
    end
    return true
  end
  function step:yes()
    if index and not self.ok then return false end
    if not self.index then
      self:preview()
      return false
    end
    self.keep = true
    return "Display checked"
  end
  function step:again()
    if not self.index then return end
    if index then self.ok = env.segment_test(index, true) return end
    self.alpha = not self.alpha
    if not self.alpha then
      self.digits = self.digits == 2 and 4 or 2
      if self.digits == 4 then self.level = self.level == 5 and 12 or self.level == 12 and 1 or 5 end
    end
    self:preview()
  end
  function step:finish()
    if self.index then
      env.segment_test(self.index, false)
      if not index and not self.keep then env.set(path, self.old) end
    end
  end
  return step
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
  if env.segment_addresses then
    local used = {}
    for i, s in ipairs(env.get("display.segments") or {}) do
      local layout = require("segments.board").layout(s)
      for _, a in ipairs(layout.addresses) do used[a] = true end
      add(segment_step(env, layout.addresses[1], i))
    end
    for _, a in ipairs(env.segment_addresses()) do
      if a >= 0x70 and a <= 0x77 and not used[a] and a ~= env.get("sound.dac_i2c_address")
          and a ~= env.get("hd44780.i2c_address") and a ~= env.get("ssd1306.i2c_address") then
        add(segment_step(env, a))
      end
    end
  end
  add(sound_step(env))
  add(keep_step(env))
  return list
end

return M
