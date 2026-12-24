-- ui.lua: the controls: buttons and rotary encoders, each bound to actions
-- (actions.lua) by the controls settings (minidexed.lua):
--   * controls.encoders: rotary encoders (CControlEncoder, up to
--     config.MaxEncoders). Each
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

local ffi = require "ffi"
local native = require "native"
local events = require "events"
local trace = require "trace"
local buttons = require "buttons"
local hooks = require "hooks"
local actions = require "actions"
local config = require "config"
local channels = require "channels"
local sched = require "sched"
local fault = require "fault"
local util = require "util"

local M = {}

local SettingsFile = config.File:match("[^/]*$")      -- (where the problems are: minidexed.lua)

local EvUI, UIControl = ffi.C.MD_EV_UI, ffi.C.MD_UI_CONTROL     -- (luaapi.h's, declared by native.lua)
local Triggers = buttons.Triggers
local Disabled = channels.Disabled
local NoteOff, NoteOn, ControlChange = 0x8, 0x9, 0xB

M.StepInterval = 0.1                    -- ms between button steps at least

local list = {}                 -- the buttons, in step order
local by_pin = {}               -- GPIO pin -> button
local by_cc = {}                -- MIDI button (midi.cc) -> button; its level: b.level
local forced = {}               -- GPIO pin -> level set by M.force (tests)
local encoders = {}             -- encoder slot -> { turn, press_turn, switch, pins }
local moves = {}                -- encoder slot -> its detents and presses so far (M.encoder_count)
local seen = {}                 -- encoder slot -> its pins ("clock,data") once a detent or its
                                -- switch came from it (M.encoder_seen)
local midi_channel = Disabled
local midi_notes = false        -- MIDI buttons are notes, not CCs
local last_step = 0                     -- us (sched.now: it does not wrap)

local menus = nil                       -- menu.lua (M.set_menus)

-- A menu event (menu.lua's M.Events), unless a ui.event hook uses it up
-- (hooks.lua)
function M.menu_event(name)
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
  if hooks.lists["ui.input"] and hooks.run("ui.input", "control") then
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
  if b.cc then return b.level end
  return forced[b.pin] or native.md_gpio_read(b.pin)
end

-- Builds the controls from a configuration (config.lua) table. A button that
-- was there before goes on as it was, held or not; the release of one that
-- goes while its press is held is run.
function M.configure(cfg)
  local controls = cfg.controls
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
      elseif b.cc then
        b.level = 1             -- released
      else
        native.md_gpio_input(b.pin)     -- (a display or an LED may have had it)
        if level_of(b) == 0 then buttons.held(b) end    -- (at boot, or as the settings change)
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
end

-- A GPIO pin's level as the buttons see it, whatever the pin reads (0
-- pressed, 1 released; nil: the pin again): for tests, as QEMU has no
-- inputs
function M.force(pin, level)
  forced[pin] = level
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
    local t1, t2 = buttons.trigger(b, level_of(b), now_ms)
    if t1 then fire(b, t1) end
    if t2 then fire(b, t2) end
    if list ~= these then break end     -- (the rest are gone: the new list's next tick)
  end
  for slot, e in pairs(encoders) do
    if e.switch then
      local down = buttons.pressed(e.switch) and true or false
      if down and not e.down then
        seen[slot] = e.pins
        moves[slot] = (moves[slot] or 0) + 1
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
  return seen[slot] == e.pins
end

-- How often encoder slot was turned or its switch pressed (a count that only
-- goes up)
function M.encoder_count(slot) return moves[slot] or 0 end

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
      b.level = 0
    else
      return false
    end
  elseif kind == ControlChange then
    b.level = d2 >= 64 and 0 or 1
  else
    return false
  end
  return true
end

-- An encoder's detents
local function turned(slot, steps)
  local e = encoders[slot]
  if not e then return end
  seen[slot] = e.pins
  moves[slot] = (moves[slot] or 0) + 1
  local switch = e.switch
  if e.press_turn and switch and buttons.pressed(switch) then
    buttons.cancel(switch)      -- the press fires nothing more
    run(e.press_turn, steps)
  elseif e.turn then
    run(e.turn, steps)
  end
end

local function raw(event, data, n)
  if event.kind == EvUI and data[0] == UIControl and n >= 3 then
    turned(data[1], data[2] >= 128 and data[2] - 256 or data[2])
  end
end

-- The menus (menu.lua) get the menu events
function M.set_menus(module)
  menus = module
end

function M.start(cfg)
  M.configure(cfg)
  events.on("raw", raw)
end

-- The settings this module applies at once when they change (config.set)
config.on_change({ "controls", "midi.cc" }, M.configure)        -- (midi.cc: the MIDI buttons)

return M
