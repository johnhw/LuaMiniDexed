-- gamepad.lua: USB game controllers (devices "upad1" to "upad4": Circle's
-- drivers, for generic HID pads, wired Xbox 360, Xbox One and Series pads of
-- any maker, PS3, PS4 and Switch Pro pads). C++ keeps each pad's state (midi/gamepad.cpp); this
-- module reads it every M.Interval ms and does the rest: the menus, and playing, with no set-up.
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
--   gamepad.midi(what)      what a binding plays or moves ("note:N" and the like, below): a
--                           table; nil if it is none of these (an action), and why if it is a wrong one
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
-- What a control does (M.Bindings, then the settings' gamepad.bindings,
-- then a performance's): [name] = what, where what is
--   "action" or "action:arg"   an action (actions.lua: "panic", "mute",
--                              "perf:2", "set:reverb.level=0.6"), run
--                              when pressed; a list of them runs in order
--   "note:N"                   note N (0-127) on M.Channel, velocity
--                              M.Velocity, while held
--   "chord:N+N+..."            the same with up to M.ChordMost notes at once
--   "cc:N", "aftertouch", "bend"
--                              CC N, the channel's pressure, the pitch bend: a button gives the
--                              most while held; a stick or trigger moves it (below)
--   false                      nothing
-- A name "held+name" is that button with another held: "y+up" is up with
-- Y held; it comes before the name alone. Bindings are by name, the
-- same on every pad.
--
-- A stick's axis moves only the last three (an action, a note: a button's). To the right and up
-- is 0 to the most; to the left and down moves a bend alone, the rest stay at 0. "lt" and "rt" are a
-- button and an axis under one name: those three follow how far it is pulled, all else is run by the
-- button. What a stick or trigger does is settled as it leaves its rest (with Y held or not), and holds until
-- it is back there, within M.DeadZone, where it sends the middle, or 0. So a stick that was held as
-- the pad came, or as what it moved ended (next), does nothing until it was let go.
--
-- All that a pad holds ends (note offs, the bend in the middle, the rest 0) when it is pulled out or M.Enabled goes
-- off, at a panic, before another performance, and as the bindings change.
--
-- A button pressed takes a keyboard's way: the hook ui.input first (a welcome is
-- ended, a blank screen shown), then the buttons of M.MenuKeys are the keyboard's
-- keys for whoever has them (a page that is open, then the menus on the HDMI
-- screen: pckeyboard.offer). The rest, and those that nobody used, do what
-- they are bound to. The default:
--   D-pad up, down     up and down a list, a value more and less
--   D-pad right, A     select
--   D-pad left, B      back
--   Back, Minus        home
--   X                  a chord, C3 Bb3 D4 Eb4 G4 (a C minor ninth)
--   left stick         the pitch bend; up: the mod wheel
--   LT, RT             sustain (CC 64); aftertouch
--   LB, RB             the performance before, after
--   Y with LB, RB      TG down, up
--   Y with LT, RT      program down, up
--   Y with up, down    as turned with the switch held (shortcuts)
--   Start, Plus        panic: every note off, every TG silent
--   Back with Start    a full reset (Minus with Plus)
--   Guide              help (the screen's help page)
-- (A stick or trigger has a default only if what it moves is neutral at 0.) A pad with
-- no known mapping has the D-pad's alone. As one is plugged in that has the chord, the display says so.
-- The D-pad repeats while held (M.Repeats: after M.RepeatDelay ms, every
-- M.RepeatEvery ms).
--
-- The axes and buttons are also mod matrix sources (modmatrix.lua):
-- "pad1_left_x", "pad1_rt", "pad2_a", "pad1_axis3" ..., so a route moves
-- anything with them: { source = "pad1_left_y", target = "cutoff",
-- depth = 40 }. A control that a route has for its source plays, moves and loads nothing by
-- default: a sound made before there were such defaults stays as it was. Bound on purpose, it does both.
--
-- A script sees each change first: hooks.on("gamepad", fn(n, name, down,
-- state)) for a button pressed (down true) or let go; it uses the change
-- up by returning true (a stick: bind it to false). M.Enabled = false turns the bindings off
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
local modmatrix = require "modmatrix"
local display = require "display"
local config = require "config"
local util = require "util"
local log = util.logger("gamepad")
-- (menu and main are required where used: they require this module, or what does)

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
M.ChordMost = 8                 -- notes in a "chord:"
M.TellMs = 4000                 -- how long the display says that a pad plays (0: it does not)
M.Ranges = { Interval = { 1, 1000 }, DeadZone = { 0, 0.9 }, Channel = { 1, 16 },
             Velocity = { 1, 127 }, RepeatDelay = { 0, 5000 }, RepeatEvery = { 10, 5000 },
             TellMs = { 0, 60000 } }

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
  up = "arrow_up", down = "arrow_down", right = "select", left = "back",
  a = "select", b = "back", back = "home",
  x = "chord:48+58+62+63+67", left_x = "bend", left_y = "cc:1", lt = "cc:64", rt = "aftertouch",
  lb = "perf_down", rb = "perf_up",
  start = "panic", guide = "help", plus = "panic", minus = "home",
  ["y+up"] = "press_up", ["y+down"] = "press_down",
  ["y+lb"] = "tg_down", ["y+rb"] = "tg_up", ["y+lt"] = "program_down", ["y+rt"] = "program_up",
  ["back+start"] = "reset", ["start+back"] = "reset", ["minus+plus"] = "reset", ["plus+minus"] = "reset",
}
-- The defaults that are left out, as those that play, for a control that is a route's source
M.Loads = { perf_up = true, perf_down = true }
-- What a maker calls a button, where it is not our name: [USB vendor] = { [name] = its word }
M.Names = { [0x054c] = { x = "Square" } }
-- While a page or the screen's menus take keys: [name] = the key it is
local K = keycodes
M.MenuKeys = { up = K.Up, down = K.Down, right = K.Right, left = K.Left,
               a = K.Enter, b = K.Escape, back = K.Home, minus = K.Home }
M.Repeats = { up = true, down = true, left = true, right = true }

local band = bit.band
local state_c = ffi.new("md_pad_state")
local pads = {}                 -- [n] = the state as last read (gamepad.state)
local controls = {}             -- [n] = { [name] = a control of pad n, what it plays now: below }
local overrides = {}            -- owner -> bindings (set_bindings)
local order = {}                -- owners, the latest last
local settings_bindings = nil   -- the settings' gamepad.bindings
local repeats = pckeyboard.repeater()
local repeating = nil           -- the button that repeats: its pad's number and name
local enabled = true            -- M.Enabled at the last poll

local said = {}                 -- [a warning] = true, until the bindings change (a stick would say it at each move)
local function warn(why)
  if not said[why] then fault.warn("gamepad", why) end
  said[why] = true
end

-- The i-th list of bindings, the latest first; the last is the defaults, then nil
local function layer(i)
  if i <= #order then return overrides[order[#order + 1 - i]] end
  if i == #order + 1 then return settings_bindings or M.Bindings end
  if i == #order + 2 and settings_bindings then return M.Bindings end
end

-- The binding of name (with the other buttons held), whether it is a default, and whether by one held
local function binding(name, down)
  local i, t = 1, layer(1)
  while t do
    for other in pairs(down) do
      if other ~= name then
        local what = t[other .. "+" .. name]
        if what ~= nil then return what, t == M.Bindings, true end
      end
    end
    i = i + 1
    t = layer(i)
  end
  i, t = 1, layer(1)
  while t do
    local what = t[name]
    if what ~= nil then return what, t == M.Bindings end
    i = i + 1
    t = layer(i)
  end
end

-- What a binding plays: { notes = { ... } }, or { status = its message's, cc =, rest = its value at rest }
local Bend, Pressure, CC = 0xE0, 0xD0, 0xB0
local function parse(what)
  if what == "bend" then return { status = Bend, rest = 8192 } end
  if what == "aftertouch" then return { status = Pressure, rest = 0 } end
  local kind, rest = what:match("^(%l+):(.*)$")
  if kind == "cc" then
    local cc = tonumber(rest:match("^%d+$"))
    if not cc or cc > 119 then return nil, "not a CC 0-119: " .. what end
    return { status = CC, cc = cc, rest = 0 }
  elseif kind == "note" or kind == "chord" then
    local notes, most = {}, kind == "chord" and M.ChordMost or 1
    for text in (rest .. "+"):gmatch("(.-)%+") do
      local note = tonumber(text:match("^%d+$"))
      if not note or note > 127 then return nil, ("not a %s: %s"):format(kind, what) end
      notes[#notes + 1] = note
    end
    if #notes > most then return nil, ("%s: %d notes at most"):format(what, most) end
    return { notes = notes }
  end
end

local parsed = {}               -- [what] = parse's table, or its why, or false
function M.midi(what)
  if type(what) ~= "string" then return nil end
  local m = parsed[what]
  if m == nil then
    local why
    m, why = parse(what)
    m = m or why or false
    parsed[what] = m
  end
  if type(m) == "table" then return m end
  return nil, m or nil
end

-- A control: { source = its name in the mod matrix, plays = M.midi's table while it plays, ch = on
-- channel (from 0), default = by a default binding, sent = the value sent last; and an axis's: v = where it is
-- (0: at rest), off = it does nothing until it is at rest again }
local function control(n, name)
  local c = controls[n][name]
  if not c then
    c = { source = ("pad%d_%s"):format(n, name), v = 0 }
    controls[n][name] = c
  end
  return c
end

local Devices = {}
for n = 1, M.Pads do Devices[n], controls[n] = "upad" .. n, {} end
local msg = ffi.new("uint8_t[3]")
local function send(n, status, d1, d2)
  msg[0], msg[1], msg[2] = status, d1, d2
  native.md_midi_inject(Devices[n], msg, band(status, 0xF0) == Pressure and 2 or 3, 0)
end

local function send_value(n, c, value)
  local status = c.plays.status
  c.sent = value
  if status == Bend then send(n, status + c.ch, band(value, 127), bit.rshift(value, 7))
  elseif status == Pressure then send(n, status + c.ch, value, 0)
  else send(n, status + c.ch, c.plays.cc, value) end
end

-- Control c moves what it plays to v (-1 to 1): a message if that is a change
local function move(n, c, v)
  local value
  if c.plays.status == Bend then value = math.floor(8192.5 + v * (v > 0 and 8191 or 8192))
  else value = v > 0 and math.floor(v * 127 + 0.5) or 0 end
  if value ~= c.sent then send_value(n, c, value) end
end

local function begin(n, c, m, default)
  c.plays, c.ch, c.default, c.sent = m, M.Channel - 1, default, m.rest
  if not m.notes then return end
  for i = 1, #m.notes do send(n, 0x90 + c.ch, m.notes[i], M.Velocity) end
end

local function finish(n, c)
  local m = c.plays
  if not m then return end
  if m.notes then
    for i = 1, #m.notes do send(n, 0x80 + c.ch, m.notes[i], 0) end
  elseif c.sent ~= m.rest then
    send_value(n, c, m.rest)
  end
  c.plays = nil
end

-- All that pad n plays ends (ch: on that channel, from 0)
local function let_go(n, ch)
  for _, c in pairs(controls[n]) do
    if c.plays and (not ch or c.ch == ch) then
      finish(n, c)
      c.off = c.v ~= 0
    end
  end
end
local function all_let_go(ch)
  for n = 1, M.Pads do let_go(n, ch) end
end

-- What name of pad n does now: its binding, what that plays (M.midi), whether it is a default, and by one held
local function bound(n, name, down)
  local what, default, with = binding(name, down)
  local m, why = M.midi(what)
  if why then warn(("%s: %s"):format(name, why)) return nil end
  if default and (m or M.Loads[what]) and modmatrix.uses(control(n, name).source) then return nil end
  return what, m, default, with
end

-- A button pressed: the key it is, or what it is bound to
local function press(n, name, down)
  local what, m, default, with = bound(n, name, down)
  if hooks.run("ui.input", "gamepad", what or nil) then return end
  if not m and what and require("ui").locked() and not require("ui").let_through(what) then return end
  -- (with another held it is no key, but for a page)
  local code = (not with or pckeyboard.focus) and M.MenuKeys[name]
  local used, again
  if code then used, again = pckeyboard.offer(code, 0, true) end
  if not used then
    if what == nil or what == false then return end
    if m then
      -- (a trigger's value: the axis's)
      if not m.notes and pads[n].axes[name] then return end
      local c = control(n, name)
      begin(n, c, m, default)
      if not m.notes then move(n, c, 1) end
      return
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

-- A button let go: what it plays ends
local function release(n, name)
  if repeating == n .. name then repeats.stop() end
  local c = controls[n][name]
  if c and c.plays and (c.plays.notes or not pads[n].axes[name]) then finish(n, c) end
end

-- An axis of pad n now at v (0: at rest)
local function follow(n, name, v, down)
  local c = control(n, name)
  c.v = v
  local m = c.plays
  if m and m.notes then return end                      -- (a trigger's note: its button's)
  if v == 0 then
    finish(n, c)
    c.off = false
    return
  end
  if c.off then return end
  if not m then
    local what, plays, default
    if M.Enabled then what, plays, default = bound(n, name, down) end
    if not plays or plays.notes then
      if what and Sticks[name] then warn(name .. ": \"cc:N\", \"bend\" or \"aftertouch\", not " .. tostring(what)) end
      c.off = true
      return
    end
    begin(n, c, plays, default)
  elseif c.default and modmatrix.uses(c.source) then    -- (a route made meanwhile)
    finish(n, c)
    c.off = true
    return
  end
  move(n, c, v)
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

-- Pad n's state from C++ into a table (gamepad.state): st, or a new one; and whether a
-- button may have moved. (A stick moved: no garbage)
local function convert(n, c, st)
  local new = st == nil
  st = st or { buttons = {}, axes = {}, raw = {}, hats = {}, bits = 0 }
  local known, nbuttons = band(c.properties, 1) ~= 0, c.nbuttons
  local other = known ~= st.known or nbuttons ~= st.nbuttons or c.nhats ~= #st.hats
                or c.vendor ~= st.vendor or c.product ~= st.product
  local moved = other or c.pressed ~= 0 or c.released ~= 0 or c.buttons ~= st.bits
  st.known, st.nbuttons, st.changes, st.bits = known, nbuttons, c.changes, c.buttons
  st.led = band(c.properties, 2) ~= 0
  st.rumble = band(c.properties, 8) ~= 0
  if other then
    st.vendor, st.product = c.vendor, c.product
    st.id = ("%04x:%04x"):format(c.vendor, c.product)
  end
  local map = M.Maps[st.id]
  st.mapped = map ~= nil
  for i = 0, c.naxes - 1 do
    local lo, hi = c.axis_min[i], c.axis_max[i]
    local v = hi > lo and (c.axis[i] - lo) / (hi - lo) or 0
    v = math.max(0, math.min(1, v))
    st.raw[i + 1] = v
    local name = known and M.Axes[i] or (map and map.axes and map.axes[i + 1])
    if name then
      local s = Sticks[name]
      if s then
        v = s * (2 * v - 1)
        local z = M.DeadZone
        if math.abs(v) <= z then v = 0
        else v = (v > 0 and v - z or v + z) / (1 - z) end
      elseif new and not known then
        v = 0                           -- (no report yet: C++ has a generic pad's axes in the middle)
      end
      st.axes[name] = v
    end
  end
  for i = 0, c.nhats - 1 do
    moved = moved or st.hats[i + 1] ~= c.hats[i]
    st.hats[i + 1] = c.hats[i]
  end
  for i = #st.hats, c.nhats + 1, -1 do st.hats[i] = nil end
  if other or st.map ~= map then
    st.map, moved = map, true
    st.names, st.sorted = button_names(st, map), {}
    for name in pairs(st.names) do st.sorted[#st.sorted + 1] = name end
    table.sort(st.sorted)               -- (the same order each run)
  end
  return st, moved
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

-- What happened to each button of pad n since the last read, in order, done: those
-- held before first (let go; or let go and pressed again), then those
-- not (pressed; or pressed and let go already)
local function buttons_moved(n, st, buttons, pressed, released, new)
  local down = {}
  for name, b in pairs(st.names) do
    if band(buttons, b) ~= 0 then down[name] = true end
  end
  if not st.known then                  -- (a known pad's D-pad is buttons too)
    for _, v in ipairs(st.hats) do
      for _, name in ipairs(Hat[v] or {}) do down[name] = true end
    end
  end
  local events = {}
  for pass = 1, 2 do
    for _, name in ipairs(st.sorted) do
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
  if new then return false end          -- (held as it came, or through a reset: nothing until pressed again)
  for _, e in ipairs(events) do
    local name, is_down = e[1], e[2]
    local used = hooks.run("gamepad", n, name, is_down, st)
    if not is_down then
      fault.call("gamepad", release, n, name)   -- (always: what its press started ends)
    elseif M.Enabled and not used then
      fault.call("gamepad", press, n, name, down)
    elseif used and st.axes[name] then          -- (a trigger that a script has taken moves nothing)
      local c = control(n, name)
      finish(n, c)
      c.off = true
    end
  end
  return #events > 0
end

-- That a pad which came plays (tell: its number): said on the display once nothing else is, but over the
-- welcome if it was plugged in (now: not there from the start, where the welcome stays until a press)
local tell, now = nil, false
local function say(n)
  local what, m = bound(n, "x", {})
  if not (what and m and m.notes and M.Enabled and M.TellMs > 0 and pads[n].names.x) then return end
  local names = M.Names[pads[n].vendor]
  local name = names and names.x or "X"
  local text = #m.notes > 1 and "a chord" or "a note"
  text = #name == 1 and ("%s plays %s"):format(name, text) or ("%s: %s"):format(name, text)     -- (16 columns)
  if display.welcome_lines() then require("menu").welcome(nil) end
  require("menu").message("Game pad", "", text, M.TellMs, true)
end

-- Reads pad n; runs what its buttons pressed and let go do, and moves what its axes do
local function poll_pad(n)
  local c = state_c
  if native.md_pad_read(n - 1, c) == 0 then
    if pads[n] then                     -- unplugged: let go of all (the driver leaves the axes as they were)
      for name in pairs(pads[n].buttons) do fault.call("gamepad", release, n, name) end
      let_go(n)
      pads[n] = nil
      if tell == n then tell = nil end
    end
    return
  end
  local st = pads[n]
  -- (nothing new: no work, no garbage)
  if st and c.changes == st.changes and c.pressed == 0 and c.released == 0 then return end
  local new, by_button, events = st == nil, nil, false
  st, by_button = convert(n, c, st)
  pads[n] = st
  if new then
    log("pad %d: %s%s", n, st.id, (st.known or st.mapped) and "" or " (no known mapping: buttons b1..., axes axis1...)")
    for name, v in pairs(st.axes) do    -- (held as it came: nothing until let go)
      local a = control(n, name)
      a.v = v
      a.off = v ~= 0
    end
    tell, now = n, require("main").settled
  end
  if by_button then events = buttons_moved(n, st, c.buttons, c.pressed, c.released, new) end
  if moved(st) and not new or events and not new then activity = activity + 1 end
  for name, v in pairs(st.axes) do
    if not Sticks[name] then            -- (a trigger has a dead zone here alone, not as a source)
      v = v > M.DeadZone and (v - M.DeadZone) / (1 - M.DeadZone) or 0
    end
    if v ~= control(n, name).v then fault.call("gamepad", follow, n, name, v, st.buttons) end
  end
end

function M.poll()
  if enabled ~= M.Enabled then
    enabled = M.Enabled
    if not enabled then all_let_go() end
  end
  for n = 1, M.Pads do poll_pad(n) end
  if tell and not display.message_text() and (now or not display.welcome_lines()) then
    local n = tell
    tell = nil
    fault.call("gamepad", say, n)
  end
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

-- A binding table's check: names to what they do (above; what is wrong with one is said as it is used)
function M.check_bindings(t)
  if type(t) ~= "table" then return nil, "a table of { button = what }" end
  for k, v in pairs(t) do
    if type(k) ~= "string" then return nil, "a button's name: " .. tostring(k) end
    if not (v == false or type(v) == "string" or type(v) == "table") then
      return nil, ("%s: an action, \"note:N\", \"chord:N+N\", \"cc:N\", \"bend\", \"aftertouch\" or false"):format(k)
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
  if t ~= overrides[owner] then all_let_go() said = {} end
  for i = #order, 1, -1 do if order[i] == owner then table.remove(order, i) end end
  overrides[owner] = t
  if t ~= nil then order[#order + 1] = owner end
  return true
end

function M.bindings(owner) return overrides[owner or "performance"] end

function M.configure(cfg)
  local g = cfg.gamepad or {}
  all_let_go()
  said = {}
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
  -- (the performance's own section comes last, when its TGs are the next one's)
  hooks.on("performance.load", function() all_let_go() end, { name = "gamepad", owner = false })
  hooks.on("midi.panic", function(ch) all_let_go(ch and ch - 1) end, { name = "gamepad", owner = false })
  task = sched.own.every(M.Interval, M.poll)
end

hooks.on_release("gamepad", function(owner) M.set_bindings(nil, owner) end)
config.on_change("gamepad", M.configure)

return M
