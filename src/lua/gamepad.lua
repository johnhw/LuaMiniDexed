-- gamepad.lua: USB game controllers (devices "upad1" to "upad4": Circle's
-- drivers, for generic HID pads, wired Xbox 360, Xbox One and Series pads of
-- any maker, PS3, PS4 and Switch Pro pads). C++ keeps each pad's state (midi/gamepad.cpp); this
-- module reads it every M.Interval ms and does the rest.
--
--   gamepad.state(n)        pad n's state as last read: { buttons = { a =
--                           true, ... }, axes = { left_x = -1..1, ...,
--                           lt = 0..1, ... }, raw = { [i] = the i-th axis,
--                           0..1 }, hats = { 0 up, 1 up and right, ...
--                           7; else let go }, known = (a known
--                           mapping), led, rumble = (it has them), vendor,
--                           product }, or nil: no pad n
--   gamepad.pads()          the pads there, { 1, 3 }
--   gamepad.activity()      how often a button changed or a stick or trigger
--                           moved on any pad (by M.Move of its range at least:
--                           a stick at rest trembles), a count that only goes up
--   gamepad.value(n, name)  a control's value now: a button 0 or 1, a
--                           stick -1 to 1 (past M.DeadZone), a trigger 0
--                           to 1; "axisN" the N-th axis 0 to 1; nil if
--                           there is no such control
--   gamepad.rumble(n, mode) 0 off, 1 low, 2 high: true if done
--   gamepad.led(n, mode)    0 off, 1 to 10 (the pad's patterns; an Xbox
--                           360 pad: 1 to 4, its quarter lit)
--   gamepad.set_bindings(t [, owner])
--                           the bindings below, over the settings' (nil:
--                           the settings' again); a performance's
--                           (performance.lua) or a script's
--
-- The buttons' names (whatever the pad: Cross is "a" on a PS4 pad):
--   a b x y, lb rb (L1 R1), lt rt (L2 R2, also axes), l3 r3 (the sticks
--   pressed), back (Select, Share), start (Options), guide (Xbox, PS,
--   Home), up down left right (the D-pad), plus minus (a Switch pad's, in
--   place of start and back) touchpad
-- The axes: left_x left_y right_x right_y (-1 to 1: right and up are +),
--   lt rt (0 to 1). A pad without a known mapping (a generic HID pad) has
--   its buttons as b1, b2, ... and its axes as axis1, axis2, ... (0 to 1);
--   its D-pad, if it is a hat, is up down left right. M.Maps[vendor:product]
--   can name them (below).
--
-- What a button does (M.Bindings, then the settings' gamepad.bindings,
-- then a performance's): [name] = what, where what is
--   "action" or "action:arg"   an action (actions.lua: "panic", "mute",
--                              "perf:2", "set:reverb.level=0.6"), run
--                              when pressed; a list of them runs in order
--   "note:N"                   note N (0-127) on M.Channel, velocity
--                              M.Velocity, while held
--   "cc:N"                     CC N 127 while held, 0 when let go (CC 64:
--                              a sustain pedal)
--   false                      nothing
-- A name "held+name" is that button with another held: "y+up" is up with
-- Y held; it comes before the name alone. Bindings are by button name, the
-- same on every pad.
--
-- A button pressed takes a keyboard's way: the hook ui.input first (a welcome is
-- ended, a blank screen shown), then the buttons of M.MenuKeys are the keyboard's
-- keys for whoever has them (a page that is open, then the menus on the HDMI
-- screen: pckeyboard.offer). The rest, and those that nobody used, do what
-- they are bound to. The default:
--   D-pad up, down     the menus up and down (as an encoder turned)
--   D-pad right, A     select
--   D-pad left, B      back
--   Back, Minus        home
--   LB, RB             TG down, up
--   LT, RT             program down, up
--   Start, Plus        panic: every note off, every TG silent
--   Y with up, down    as turned with the switch held (shortcuts)
--   Guide              help (the screen's help page)
-- The D-pad repeats while held (M.Repeats: after M.RepeatDelay ms, every
-- M.RepeatEvery ms).
--
-- The axes and buttons are also mod matrix sources (modmatrix.lua):
-- "pad1_left_x", "pad1_rt", "pad2_a", "pad1_axis3" ..., so a route moves
-- anything with them: { source = "pad1_left_y", target = "cutoff",
-- depth = 40 }.
--
-- A script sees each change first: hooks.on("gamepad", fn(n, name, down,
-- state)) for a button pressed (down true) or let go; it uses the change
-- up by returning true. M.Enabled = false turns the buttons' bindings off
-- (the state and the sources are still read).

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local actions = require "actions"
local pckeyboard = require "pckeyboard"
local keycodes = require "keycodes"
local hooks = require "hooks"
local sched = require "sched"
local fault = require "fault"
local config = require "config"
local util = require "util"
local log = util.logger("gamepad")

local M = {}

M.Enabled = true
M.Pads = native.constants.MaxPads
M.Interval = 10                 -- ms between reads
M.DeadZone = 0.12               -- of a stick's travel, either side of the middle
M.Move = 0.05                   -- of an axis's travel, that counts as moved (M.activity)
M.Channel = 1                   -- the notes' and CCs' channel, 1-16
M.Velocity = 100
M.RepeatDelay = 400             -- ms before a held D-pad button repeats (0: never)
M.RepeatEvery = 80              -- ms between repeats
M.Ranges = { Interval = { 1, 1000 }, DeadZone = { 0, 0.9 }, Channel = { 1, 16 },
             Velocity = { 1, 127 }, RepeatDelay = { 0, 5000 }, RepeatEvery = { 10, 5000 } }

-- Circle's button bits (TGamePadButton, usbgamepad.h)
M.Buttons = {
  guide = 0x1, lt = 0x8, rt = 0x10, lb = 0x20, rb = 0x40, y = 0x80, b = 0x100,
  a = 0x200, x = 0x400, back = 0x800, l3 = 0x1000, r3 = 0x2000, start = 0x4000,
  up = 0x8000, right = 0x10000, down = 0x20000, left = 0x40000, plus = 0x80000,
  minus = 0x100000, touchpad = 0x200000,
}
-- A known pad's axes (TGamePadAxis): [index from 0] = name; a stick is
-- -1 to 1, up +
M.Axes = { [0] = "left_x", "left_y", "right_x", "right_y", "lt", "rt" }
local Sticks = { left_x = 1, left_y = -1, right_x = 1, right_y = -1 }  -- (Circle's y: down +)

-- A generic pad's controls by name: ["vvvv:pppp"] (hex, lower case) =
-- { buttons = { [n] = name }, axes = { [n] = name } } (from 1)
M.Maps = {
  -- PS5 DualSense: its HID report's own order (Linux's hid-playstation.c; not tried with a real one)
  ["054c:0ce6"] = {
    buttons = { "x", "a", "b", "y", "lb", "rb", "lt", "rt", "back", "start", "l3", "r3", "guide", "touchpad" },
    axes = { "left_x", "left_y", "right_x", "right_y", "lt", "rt" },
  },
}
-- A generic pad's D-pad (a hat): the names held, by its value
local Hat = { [0] = { "up" }, { "up", "right" }, { "right" }, { "down", "right" }, { "down" },
              { "down", "left" }, { "left" }, { "up", "left" } }

M.Bindings = {
  up = "up", down = "down", right = "select", left = "back",
  a = "select", b = "back", back = "home",
  lb = "tg_down", rb = "tg_up", lt = "program_down", rt = "program_up",
  start = "panic", guide = "help", plus = "panic", minus = "home",
  ["y+up"] = "press_up", ["y+down"] = "press_down",
}
-- While a page or the screen's menus take keys: [name] = the key it is
local K = keycodes
M.MenuKeys = { up = K.Up, down = K.Down, right = K.Right, left = K.Left,
               a = K.Enter, b = K.Escape, back = K.Home, minus = K.Home }
M.Repeats = { up = true, down = true, left = true, right = true }

local band = bit.band
local state_c = ffi.new("md_pad_state")
local pads = {}                 -- [n] = the state as last read (gamepad.state)
local held = {}                 -- [n] = { [name] = what it started (a note or CC
                                --   to end), or true }
local overrides = {}            -- owner -> bindings (set_bindings)
local order = {}                -- owners, the latest last
local settings_bindings = nil   -- the settings' gamepad.bindings
local repeats = pckeyboard.repeater()
local repeating = nil           -- the button that repeats: its pad's number and name

local function warn(why) fault.warn("gamepad", why) end

-- The binding of name (with the other buttons held), the latest first
local function binding(name, down)
  local lists = {}
  for i = #order, 1, -1 do lists[#lists + 1] = overrides[order[i]] end
  if settings_bindings then lists[#lists + 1] = settings_bindings end
  lists[#lists + 1] = M.Bindings
  for _, t in ipairs(lists) do
    for other in pairs(down) do
      if other ~= name then
        local what = t[other .. "+" .. name]
        if what ~= nil then return what end
      end
    end
  end
  for _, t in ipairs(lists) do
    local what = t[name]
    if what ~= nil then return what end
  end
  return nil
end

local function send(n, a, b, c)
  local msg = ffi.new("uint8_t[3]", a, b, c)
  native.md_midi_inject("upad" .. n, msg, 3, 0)
end

-- A button pressed: the key it is, or what it is bound to
local function press(n, name, down)
  local what = binding(name, down)
  if hooks.run("ui.input", "gamepad", what or nil) then return end
  local code = M.MenuKeys[name]
  local used, again
  if code then used, again = pckeyboard.offer(code, 0, true) end
  if not used then
    if what == nil or what == false then return end
    if type(what) == "string" then
      local note = what:match("^note:(%d+)$")
      local cc = what:match("^cc:(%d+)$")
      if note then
        note = tonumber(note)
        if note > 127 then return warn("not a note: " .. what) end
        send(n, 0x90 + M.Channel - 1, note, M.Velocity)
        held[n][name] = { 0x80 + M.Channel - 1, note, 0 }
        return
      elseif cc then
        cc = tonumber(cc)
        if cc > 119 then return warn("not a CC 0-119: " .. what) end
        send(n, 0xB0 + M.Channel - 1, cc, 127)
        held[n][name] = { 0xB0 + M.Channel - 1, cc, 0 }
        return
      end
    end
    local ok, why = actions.run(what)
    if ok == nil then warn(("%s: %s"):format(name, tostring(why))) end
    again = M.Repeats[name] and function() return actions.run(what) ~= nil end
  end
  if again then
    repeating = n .. name
    repeats.start(M.RepeatDelay, M.RepeatEvery, again)
  end
end

-- A button let go: the note or CC it started ends
local function release(n, name)
  if repeating == n .. name then repeats.stop() end
  local h = held[n] and held[n][name]
  if type(h) == "table" then send(n, h[1], h[2], h[3]) end
  if held[n] then held[n][name] = nil end
end

-- The names of a pad's buttons, by bit (a generic pad's: b1, b2, ...)
local function button_names(st, map)
  if st.known then return M.Buttons end
  local names = {}
  for i = 1, math.min(st.nbuttons, 32) do
    names[map and map.buttons and map.buttons[i] or ("b" .. i)] = bit.lshift(1, i - 1)
  end
  if #st.hats > 0 then                  -- (no bit of their own: Hat)
    for v = 0, 6, 2 do names[Hat[v][1]] = names[Hat[v][1]] or 0 end
  end
  return names
end

-- Pad n's state from C++ into a table (gamepad.state)
local function convert(n, c, before)
  local st = before or { buttons = {}, axes = {}, raw = {}, hats = {} }
  st.known = band(c.properties, 1) ~= 0
  st.led = band(c.properties, 2) ~= 0
  st.rumble = band(c.properties, 8) ~= 0
  st.vendor, st.product = c.vendor, c.product
  st.nbuttons, st.changes = c.nbuttons, c.changes
  local map = M.Maps[("%04x:%04x"):format(c.vendor, c.product)]
  st.mapped = map ~= nil
  for i = 0, c.naxes - 1 do
    local lo, hi = c.axis_min[i], c.axis_max[i]
    local v = hi > lo and (c.axis[i] - lo) / (hi - lo) or 0
    v = math.max(0, math.min(1, v))
    st.raw[i + 1] = v
    local name = st.known and M.Axes[i] or (map and map.axes and map.axes[i + 1])
    if name then
      local s = Sticks[name]
      if s then
        v = s * (2 * v - 1)
        local z = M.DeadZone
        if math.abs(v) <= z then v = 0
        else v = (v > 0 and v - z or v + z) / (1 - z) end
      end
      st.axes[name] = v
    end
  end
  for i = 0, c.nhats - 1 do st.hats[i + 1] = c.hats[i] end
  st.names = button_names(st, map)
  return st
end

-- Whether an axis is M.Move or more from where it last was so (kept in
-- st.at: a slow move counts too)
local function moved(st)
  local at, yes = st.at, false
  if not at then at = {} st.at = at end
  for i, v in pairs(st.raw) do
    if not at[i] or math.abs(v - at[i]) >= M.Move then at[i], yes = v, true end
  end
  return yes
end

local activity = 0
function M.activity() return activity end

-- Reads pad n; runs what its buttons pressed and let go do
local function poll_pad(n)
  local c = state_c
  if native.md_pad_read(n - 1, c) == 0 then
    if pads[n] then                     -- unplugged: let go of all
      for name in pairs(pads[n].buttons) do fault.call("gamepad", release, n, name) end
      pads[n], held[n] = nil, nil
    end
    return
  end
  local st = pads[n]
  -- (nothing new: no work, no garbage)
  if st and c.changes == st.changes and c.pressed == 0 and c.released == 0 then return end
  local new = st == nil
  st = convert(n, c, st)
  pads[n], held[n] = st, held[n] or {}
  local buttons, pressed, released = c.buttons, c.pressed, c.released
  -- What happened to each button since the last read, in order: those
  -- held before first (let go; or let go and pressed again), then those
  -- not (pressed; or pressed and let go already)
  local down, names = {}, {}
  for name, b in pairs(st.names) do
    names[#names + 1] = name
    if band(buttons, b) ~= 0 then down[name] = true end
  end
  if not st.known then                  -- (a known pad's D-pad is buttons too)
    for _, v in ipairs(st.hats) do
      for _, name in ipairs(Hat[v] or {}) do down[name] = true end
    end
  end
  table.sort(names)                     -- (the same order each run)
  local events = {}
  for pass = 1, 2 do
    for _, name in ipairs(names) do
      local b = st.names[name]
      local was, now = st.buttons[name] == true, down[name] == true
      local p, r = band(pressed, b) ~= 0, band(released, b) ~= 0
      if pass == 1 and was then
        if not now then events[#events + 1] = { name, false }
        elseif r then events[#events + 1] = { name, false }; events[#events + 1] = { name, true } end
      elseif pass == 2 and not was then
        if now then events[#events + 1] = { name, true }
        elseif p then events[#events + 1] = { name, true }; events[#events + 1] = { name, false } end
      end
    end
  end
  for name in pairs(st.buttons) do st.buttons[name] = nil end
  for name in pairs(down) do st.buttons[name] = true end
  if new then
    log("pad %d: %04x:%04x%s", n, st.vendor, st.product,
        (st.known or st.mapped) and "" or " (no known mapping: buttons b1..., axes axis1...)")
  end
  if not new and (#events > 0 or moved(st)) then activity = activity + 1 end
  if new then moved(st) end
  for _, e in ipairs(events) do
    local name, is_down = e[1], e[2]
    local used = hooks.run("gamepad", n, name, is_down, st)
    if not is_down then
      fault.call("gamepad", release, n, name)   -- (always: what its press started ends)
    elseif M.Enabled and not used then
      fault.call("gamepad", press, n, name, down)
    end
  end
end

function M.poll()
  for n = 1, M.Pads do poll_pad(n) end
end

function M.state(n) return pads[n] end

function M.pads()
  local list = {}
  for n = 1, M.Pads do if pads[n] then list[#list + 1] = n end end
  return list
end

function M.value(n, name)
  local st = pads[n]
  if not st then return nil end
  if st.axes[name] ~= nil then return st.axes[name] end
  local i = tonumber(tostring(name):match("^axis(%d+)$"))
  if i then return st.raw[i] end
  if st.names[name] then return st.buttons[name] and 1 or 0 end
  return nil
end

-- A mod matrix source (modmatrix.lua: "padN_name"): 0 while there is no pad
function M.source(n, name)
  if not n or n < 1 or n > M.Pads then return nil, "not a pad 1-" .. M.Pads end
  return function() return M.value(n, name) or 0 end
end

function M.rumble(n, mode)
  return native.md_pad_rumble(n - 1, tonumber(mode) or 0) ~= 0
end

function M.led(n, mode)
  return native.md_pad_led(n - 1, tonumber(mode) or 0) ~= 0
end

-- A binding table's check: names to "action", "note:N", "cc:N" or false
function M.check_bindings(t)
  if type(t) ~= "table" then return nil, "a table of { button = what }" end
  for k, v in pairs(t) do
    if type(k) ~= "string" then return nil, "a button's name: " .. tostring(k) end
    if not (v == false or type(v) == "string" or type(v) == "table") then
      return nil, ("%s: an action, \"note:N\", \"cc:N\" or false"):format(k)
    end
  end
  return true
end

function M.set_bindings(t, owner)
  owner = owner or hooks.owner_now() or "gamepad"
  if t ~= nil then
    local ok, why = M.check_bindings(t)
    if not ok then return nil, why end
  end
  for i = #order, 1, -1 do if order[i] == owner then table.remove(order, i) end end
  overrides[owner] = t
  if t ~= nil then order[#order + 1] = owner end
  return true
end

function M.bindings(owner) return overrides[owner or "performance"] end

function M.configure(cfg)
  local g = cfg.gamepad or {}
  M.Enabled = g.enabled ~= false
  settings_bindings = g.bindings
  if g.dead_zone then M.DeadZone = g.dead_zone end
  if g.channel then M.Channel = g.channel end
  for _, st in pairs(pads) do st.changes = nil end      -- (each read again: the dead zone)
end

local task = nil
function M.start(cfg)
  M.configure(cfg)
  if task then return end
  task = sched.own.every(M.Interval, M.poll)
end

hooks.on_release("gamepad", function(owner) M.set_bindings(nil, owner) end)
config.on_change("gamepad", M.configure)

return M
