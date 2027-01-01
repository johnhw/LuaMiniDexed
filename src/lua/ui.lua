-- ui.lua: the controls: buttons and rotary encoders, each bound to actions
-- (actions.lua) by the controls settings (minidexed.lua):
--   * controls.encoders: rotary encoders (CControlEncoder, up to
--     config.platform.MaxEncoders). Each
--     detent runs the turn action with its steps (+1 clockwise, -1); while
--     the switch is held, the press_turn action instead (and the switch's
--     own triggers do not fire for that press). The switch is a button.
--   * controls.buttons: GPIO buttons (pin);
--   * the actions and buttons of midi.cc ([cc] = "action:NAME", a click,
--     or { click = , long_press = , ... }): MIDI buttons, the CC (or with
--     controls.midi_notes, the note) on controls.midi_channel.
-- A button's triggers (click, double_click, long_press, hold) each run an
-- action (buttons.lua has the timing). The menus are driven by actions
-- too (up, down, select, ...: actions.lua), through M.menu_event.
-- Button timeouts are in real time.
--
-- The panel locked (the action lock, the main menu's Lock, controls.locked at the start), for a box
-- among strangers: its knobs, its buttons, MIDI buttons and the menus do nothing but say so, until a knob's
-- switch or a button of the panel is held for M.UnlockMs. The action panic works still, and all that is MIDI.
--   M.lock()          true, or nil and why (there is nothing to unlock it with)
--   M.unlock(), M.locked()
--   M.how_to_unlock() for the display: "Hold any knob 2s"
--
-- Bad wiring (the setting controls.guard; pinguard.lua has the rest):
--   M.ChatterPresses, M.ChatterMs   a GPIO button pressed as often as that in that
--                     time is no hand's: a loose wire. It is off until it has
--                     been still, and up, for M.QuietMs
--   M.StuckMs         a button down since it was set up does nothing (it has to
--                     be let go first); after so long it is a problem
--   M.HeldMs          one held for so long later on is logged: a pedal, or a wire that
--                     came to touch ground (and why the menu knob's hold restarts the Pi)
--   M.StormRetryMs    an encoder that C++ switched off, as its pins changed too
--                     often (MD_UI_STORM), is tried again after this, then after
--                     twice as long, M.StormTries times
-- Each is told of once (fault.warn), and logged as it comes and goes.

local ffi = require "ffi"
local native = require "native"
local events = require "events"
local trace = require "trace"
local buttons = require "buttons"
local hooks = require "hooks"
local actions = require "actions"
local config = require "config"
local channels = require "channels"
local sched = require("sched").own
local fault = require "fault"
local util = require "util"
local header = require "pinsafe.header"
local pinguard = require "pinguard"

local log = util.logger("controls")

local M = {}

M.ChatterPresses, M.ChatterMs = 20, 1000
M.QuietMs = 3000
M.StuckMs = 10000
M.UnlockMs = 2000
M.HeldMs = 60000
M.StormRetryMs, M.StormTries = 10000, 5

local SettingsFile = config.File:match("[^/]*$")      -- (where the problems are: minidexed.lua)

-- (luaapi.h's, declared by native.lua)
local EvUI, UIControl, UIStorm = ffi.C.MD_EV_UI, ffi.C.MD_UI_CONTROL, ffi.C.MD_UI_STORM
local Triggers = buttons.Triggers
local Disabled = channels.Disabled
local NoteOff, NoteOn, ControlChange = 0x8, 0x9, 0xB

M.StepInterval = 0.1                    -- ms between button steps at least

local list = {}                 -- the buttons, in step order
local by_pin = {}               -- GPIO pin -> button
local by_cc = {}                -- MIDI button (midi.cc) -> button; its level: b.level;
                                -- b.tapped: a press not yet stepped (its release may
                                -- come in the same pass)
local forced = {}               -- GPIO pin -> level set by M.force (tests)
local encoders = {}             -- encoder slot -> { turn, press_turn, switch, pins }
local counts = {}               -- encoder slot -> what came from it so far (M.encoder_count, ...):
                                -- { turns = detents, presses, net = those to the right less
                                -- those to the left, seen = its pins ("clock,data") at the last }
setmetatable(counts, { __index = function(t, slot)
  t[slot] = { turns = 0, presses = 0, net = 0 }
  return t[slot]
end })
local midi_channel = Disabled
local midi_notes = false        -- MIDI buttons are notes, not CCs
local last_step = 0                     -- us (sched.now: it does not wrap)
local guard = false             -- controls.guard, on a Pi (or a pin forced: a test's)

local menus = nil                       -- menu.lua (M.set_menus)
local locked = false

-- What the display says of it: with what, and for how long (in 16 columns)
function M.how_to_unlock()
  local with = "a button"
  for _, e in pairs(encoders) do if e.switch then with = "any knob" end end
  return ("Hold %s %gs"):format(with, M.UnlockMs / 1000)
end

local function say(param, value) if menus then menus.message("Panel", param, value) end end
function M.locked() return locked end
function M.unlock()
  local was = locked
  locked = false
  if not was then return end
  log("unlocked")
  if menus and menus.unlocked then menus.unlocked() end
  say("Unlocked", "")
end
local function has_pin()
  for _, b in ipairs(list) do if b.pin then return true end end
  return false
end
function M.lock()
  if not has_pin() then return nil, "no button to unlock it" end
  locked = true
  log("locked: held for %g s, a knob or a button unlocks it", M.UnlockMs / 1000)
  say("Locked", M.how_to_unlock())
  return true
end
-- Whether an action is let through; one that is not is told why (a PC keyboard's and a game pad's keys ask too. What
-- moves the keyboard's own notes is playing)
local Playing = { panic = true, unlock = true, octave_up = true, octave_down = true }
local function let_through(action)
  if not locked or Playing[action] then return true end
  say("Locked", M.how_to_unlock())
  return false
end

M.let_through = let_through

-- A menu event (menu.lua's M.Events), unless a ui.event hook uses it up
-- (hooks.lua). None where boot.mode has no menus: a CC of a controller's that
-- midi.cc gives to them would work them unseen
function M.menu_event(name)
  if locked or not config.has("menus") then return end
  if hooks.lists["ui.event"] and hooks.run("ui.event", name) then return end
  if menus and menus.Events[name] then menus.event(name) end
end

local function act(action, steps)
  local ok, why = actions.run(action, steps)
  if ok == nil then fault.warn("controls", why) end     -- (false: nothing to do)
end

-- An action of a control, unless a ui.input hook uses it up (hooks.lua):
-- then a button's press (b) fires nothing more
local function run(action, steps, b)
  if not let_through(action) then return false end
  if hooks.lists["ui.input"] and hooks.run("ui.input", "control", action) then
    if b then buttons.cancel(b) end
    return false
  end
  act(action, steps)
  return true
end

-- What a button's trigger t is bound to, if anything. A press that ran
-- (b.pressed) has its release run whatever a hook says: a pedal's notes
-- hung.
local function fire(b, t)
  local action = t and b[t]
  if t == "press" then
    b.pressed = action ~= nil   -- (first: the action may make a new list)
    if action and not run(action, nil, b) then b.pressed = false end
  elseif t == "release" and b.pressed then
    b.pressed = false
    if action then act(action) end
  elseif action then
    run(action, nil, b)
  end
end

local function level_of(b)
  if b.cc then return b.tapped and 0 or b.level end
  return forced[b.pin] or native.md_gpio_read(b.pin)
end

-- What a pin is, for a message: "GPIO 13 (pin 33), controls.encoders[1].switch"
local function pin_text(pin)
  local whose = config.pins_used[pin]
  return header.name(pin) .. (whose and ", " .. whose or "")
end
local function guarded(b) return b.pin and (guard or forced[b.pin] ~= nil) end

-- A button's first presses in the M.ChatterMs from one: too many, and it is off
local function count_press(b, now_ms)
  if now_ms - (b.first_press or -math.huge) >= M.ChatterMs then
    b.first_press, b.presses = now_ms, 0
  end
  b.presses = b.presses + 1
  if b.presses < M.ChatterPresses then return end
  b.off, b.off_level, b.off_since = true, 0, now_ms
  if b.pressed then fire(b, "release") end
  buttons.cancel(b)             -- (nothing more of this press: neither a hold nor a turn while held)
  buttons.held(b)
  local text = ("%s: %d presses in a second: a loose wire? Off until it is quiet"):format(pin_text(b.pin), b.presses)
  if b.told then log.warn("%s", text) else fault.warn("controls", text) end
  b.told = true
end

-- A button that is off: on again once it has been up, and still, for a while
local function wait_quiet(b, level, now_ms)
  if level ~= b.off_level then
    b.off_level, b.off_since = level, now_ms
  elseif level == 1 and now_ms - b.off_since >= M.QuietMs then
    b.off, b.first_press = false, nil   -- (its next step takes that it is up, and fires nothing)
    log("%s: quiet: on again", pin_text(b.pin))
  end
end

-- Builds the controls from a configuration (config.lua) table. A button that
-- was there before goes on as it was, held or not; the release of one that
-- goes while its press is held is run.
function M.configure(cfg)
  local controls = cfg.controls
  guard = pinguard.on()
  local old_pins, old_ccs = by_pin, by_cc
  if controls.midi_channel ~= midi_channel or controls.midi_notes ~= midi_notes then
    old_ccs = {}                -- (their key ups may not come: as new)
  end
  local old = list
  list, by_pin, by_cc, encoders = {}, {}, {}, {}
  local timeouts = { double = controls.double_click, long = controls.long_press }
  if timeouts.long < timeouts.double then
    fault.warn(SettingsFile, ("controls.long_press (%d) should not be shorter than "
      .. "controls.double_click (%d)"):format(timeouts.long, timeouts.double))
    timeouts.long = timeouts.double
  end

  -- A button: a pin, or a CC (or note) on the MIDI button channel; each
  -- trigger runs an action
  local function add(c)
    local index, key = c.pin and by_pin or by_cc, c.pin or c.cc
    local b = index[key]
    if not b then
      b = buttons.new(timeouts)
      b.pin, b.cc = c.pin, c.cc
      index[key] = b
      list[#list + 1] = b
      local was = (c.pin and old_pins or old_ccs)[key]
      if was then
        buttons.carry(b, was)
        b.level, b.pressed = was.level, was.pressed
        b.off, b.off_level, b.off_since = was.off, was.off_level, was.off_since
        b.told, b.down_from = was.told, was.down_from
      elseif b.cc then
        b.level = 1             -- released
      else
        native.md_gpio_input(b.pin)     -- (a display or an LED may have had it)
        if level_of(b) == 0 then        -- (at boot, or as the settings change)
          buttons.held(b)
          if guarded(b) then
            b.down_from = sched.now() / 1000
            log("%s: down already: ignored until it is let go", pin_text(b.pin))
          end
        end
      end
    end
    for _, t in ipairs(Triggers) do b[t] = c[t] or b[t] end
    b.hold_time = c.hold_time or b.hold_time
    return b
  end

  -- The encoders, in slots 1 to config.platform.MaxEncoders (the rest are freed)
  for i = 1, config.platform.MaxEncoders do
    local e = controls.encoders[i]
    if e then
      local t = config.EncoderResolutions[(e.resolution or "full"):lower()]
      if native.md_control_encoder(i, e.clock, e.data, t) ~= 0 then
        encoders[i] = {
          turn = e.turn, press_turn = e.press_turn, pins = e.clock .. "," .. e.data,
          clock = e.clock, data = e.data, transitions = t, storms = 0,
          switch = e.switch and add { pin = e.switch, click = e.click,
            double_click = e.double_click, long_press = e.long_press,
            hold = e.hold, hold_time = e.hold_time,
            press = e.press, release = e.release },
        }
      else
        fault.warn(SettingsFile, ("controls.encoders[%d] cannot be used"):format(i))
      end
    else
      native.md_control_encoder(i, 0, 0, config.EncoderResolutions.full)       -- (freed)
    end
  end
  for _, c in ipairs(controls.buttons) do add(c) end
  local ccs = {}
  for cc in pairs(cfg.midi.cc) do ccs[#ccs + 1] = cc end
  table.sort(ccs)
  for _, cc in ipairs(ccs) do
    local t = cfg.midi.cc[cc]
    if type(t) == "table" then
      local c = { cc = cc }
      for k, v in pairs(t) do c[k] = v end
      add(c)
    elseif t:match("^action:") then
      add { cc = cc, click = t:sub(8) }
    end
  end

  midi_channel = controls.midi_channel
  midi_notes = controls.midi_notes

  for _, b in ipairs(old) do
    if b.pressed then
      local now = b.pin and by_pin[b.pin] or b.cc and old_ccs[b.cc] and by_cc[b.cc]
      if not (now and now.pressed and util.same(now.release, b.release)) then
        if now then now.pressed = false end
        if b.release then act(b.release) end
      end
    end
  end
  if locked and not has_pin() then M.unlock() end       -- (the last button that could do it is gone)
end

-- A GPIO pin's level as the buttons see it, whatever the pin reads (0
-- pressed, 1 released; nil: the pin again): for tests, as QEMU has no
-- inputs. Returns true, or nil and why (not a pin of the header)
function M.force(pin, level)
  if type(pin) ~= "number" or pin % 1 ~= 0 or pin < 0 or pin > config.MostPin then
    return nil, ("GPIO %s: not a pin of the header (0..%d)"):format(tostring(pin), config.MostPin)
  end
  forced[pin] = level
  return true
end

-- Steps every button, at most every M.StepInterval ms
function M.tick()
  local now = sched.now()
  if now - last_step < M.StepInterval * 1000 then return end
  last_step = now
  local now_ms = now / 1000
  local these = list             -- (an action may make a new list: UI-7)
  for i = 1, #these do
    local b = these[i]
    local level = level_of(b)
    if b.off then
      wait_quiet(b, level, now_ms)
    else
      local t1, t2 = buttons.trigger(b, level, now_ms)
      if b.last == 0 then b.tapped = false end          -- (the press was seen: its level again)
      if b.down_from then
        if not b.stale then
          b.down_from = nil
        elseif now_ms - b.down_from >= M.StuckMs then
          b.down_from = nil
          fault.warn("controls", pin_text(b.pin)
            .. ": held down since the start: ignored until it is let go (a wire to ground?)")
        end
      end
      if b.last ~= 0 then
        b.held_told = false
      elseif not b.held_told and not b.stale and now_ms - b.down >= M.HeldMs and guarded(b) then
        b.held_told = true
        log.warn("%s: held down for a minute (or a wire that touches ground)", pin_text(b.pin))
      end
      if t1 then fire(b, t1) end
      if t2 then fire(b, t2) end
      if t1 == "press" and guarded(b) then count_press(b, now_ms) end
      if locked and b.pin and buttons.pressed(b) and now_ms - b.down >= M.UnlockMs then
        buttons.cancel(b)               -- (nor is it a long press)
        M.unlock()
      end
    end
    if list ~= these then break end     -- (the rest are gone: the new list's next tick)
  end
  for slot, e in pairs(encoders) do
    if e.switch then
      local down = buttons.pressed(e.switch) and true or false
      if down and not e.down then
        local n = counts[slot]
        n.seen, n.presses = e.pins, n.presses + 1
      end
      e.down = down
    end
  end
end

-- Encoder slot's state (controls.encoders[slot]): nil if none is set up
-- there, false until something came from it (a detent, or its switch
-- pressed), then true: it is connected. (A changed pin starts again.)
function M.encoder_seen(slot)
  local e = encoders[slot]
  if not e then return nil end
  return counts[slot].seen == e.pins
end

-- What keeps encoder slot switched off, if C++ had to: the GPIO whose signal is on it, or true
-- if that is not known; nil if nothing did
function M.encoder_signal(slot)
  local e = encoders[slot]
  return e and (e.signal or e.storms > 0 or nil)
end

-- How often encoder slot was turned or its switch pressed (a count that only
-- goes up)
function M.encoder_count(slot) return counts[slot].turns + counts[slot].presses end

-- How often it was turned, its presses left out
function M.encoder_turns(slot) return counts[slot].turns end

-- Its detents to the right less those to the left
function M.encoder_net(slot) return counts[slot].net end

-- A note or CC that may be a MIDI button (from midi.lua). Returns true if
-- it is one (it then plays nothing).
function M.midi_button(ch, kind, d1, d2)
  if not channels.matches(midi_channel, ch) then
    return false
  end
  if trace.enabled("menu") then
    trace.write("menu", "midi_button type=%u data=%u,%u", kind, d1, d2)
  end
  local b = by_cc[d1]
  if not b then return false end
  if midi_notes then
    if kind == NoteOff or (kind == NoteOn and d2 == 0) then
      b.level = 1
    elseif kind == NoteOn then
      b.level, b.tapped = 0, true
    else
      return false
    end
  elseif kind == ControlChange then
    b.level = d2 >= 64 and 0 or 1
    b.tapped = b.tapped or b.level == 0
  else
    return false
  end
  return true
end

-- An encoder's detents
local function turned(slot, steps)
  local e = encoders[slot]
  if not e then return end
  local n = counts[slot]
  n.seen, n.turns, n.net = e.pins, n.turns + 1, n.net + steps
  local switch = e.switch
  if e.press_turn and switch and buttons.pressed(switch) then
    buttons.cancel(switch)      -- the press fires nothing more
    run(e.press_turn, steps)
  elseif e.turn then
    run(e.turn, steps)
  end
end

-- C++ switched encoder slot off: its pins changed thousands of times a second
local function storm(slot)
  local e = encoders[slot]
  if not e then return end
  e.storms = e.storms + 1
  local again = e.storms <= M.StormTries and M.StormRetryMs * 2 ^ (e.storms - 1)
  local from = not e.signal and pinguard.same_as { e.clock, e.data }
  e.signal = e.signal or from or nil
  local why = e.signal
    and ("it has the signal of %s, %s. Is its GND wire there? It goes to %s"):format(header.name(e.signal),
      config.pins_used[e.signal] or "another part's", header.Ground)
    or "a signal is on it, thousands of changes a second (a loose wire, or one that touches another)"
  local text = ("knob %d (%s) is off: %s; %s"):format(slot, header.names { e.clock, e.data }, why,
    again and ("tried again in %d s"):format(again / 1000) or "not tried again")
  -- (a problem once, and once more if only a later try finds whose signal it is)
  if e.storms == 1 or from then fault.warn("controls", text) else log.warn("%s", text) end
  if again then
    sched.after(again, function()
      if encoders[slot] == e then native.md_control_encoder(slot, e.clock, e.data, e.transitions) end
    end)
  end
end

local function raw(event, data, n)
  if event.kind ~= EvUI then return end
  if data[0] == UIControl and n >= 3 then
    turned(data[1], data[2] >= 128 and data[2] - 256 or data[2])
  elseif data[0] == UIStorm and n >= 2 then
    storm(data[1])
  end
end

-- The menus (menu.lua) get the menu events
function M.set_menus(module)
  menus = module
end

function M.start(cfg)
  M.configure(cfg)
  events.on("raw", raw)
  if cfg.controls.locked and not native.safe then
    local ok, why = M.lock()
    if not ok then fault.warn(SettingsFile, "controls.locked: " .. why) end
  end
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "controls", "midi.cc" }, M.configure)        -- (midi.cc: the MIDI buttons)

return M
