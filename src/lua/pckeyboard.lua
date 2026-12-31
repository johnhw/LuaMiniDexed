-- pckeyboard.lua: plays notes from a USB PC keyboard (devices "ukbd1" to "ukbd4").
--
--   local kbd = pckeyboard.new(function(message, length) ... end)
--   kbd(report, n)        -- report: modifiers, then 6 key codes
--
-- Each key press is a note on (velocity M.Velocity) and each release a note
-- off, on channel M.Channel. The keys are a piano of two octaves and more,
-- by the keys' places as the patch editor has them (C3 = 60 here):
--
--    2 3   5 6 7   9 0   =          C# D#   F# G# A#   C# D#   F#
--   Q W E R T Y U I O P [ ]        C3 D  E  F  G  A  B  C4 D  E  F  G
--    S D   G H J   L ;              C# D#   F# G# A#   C# D#
--   Z X C V B N M , . /            C2 D  E  F  G  A  B  C3 D  E
--
-- M.Keys: [USB HID key code] = semitones from the C of the octave
-- (Z: 0, Q: 12, ]: 31). The keypad's * and / move the octave up and down
-- (the octave_up and octave_down actions; a message says the range): Z
-- plays the C of octave M.octave, M.Octave (2: C2, MIDI 48, as the
-- editor's Z) at the start, from M.OctaveMin to M.OctaveMax. A note held
-- ends where it began, whatever the octave or M.Keys are then.
--   pckeyboard.note(code)   the note key code plays now, or nil
--
-- A script sees each report first with hooks.on("keys", fn(report, n,
-- device)), and uses it up by returning true; M.Enabled = false turns
-- this module off.
--
-- Other keys run actions (M.Bindings: by the modifiers held, then [code]
-- = action, keycodes.lua's codes): the arrows go up and down a list, or a value (arrow_up, arrow_down), select
-- (right) and go back (left); Enter (and the keypad's), Esc, Backspace,
-- Home, Page Up/Down (program), Tab (TG), keypad +/- (volume) and */
-- (octave) do what they say; Alt+↑ ↓ (or Shift+↑ ↓) are as turned with the switch held, as
-- with the menus on the screen; F1 runs "help" (the screen's help page,
-- help.lua), F11 "console_view" (a Lua console over the whole screen, and
-- back: consoleview.lua), F12 "console" (the dashboard's Lua console).
-- While the menus are on the
-- HDMI screen (panels.menu), menukeys.lua (M.menus: it puts itself there;
-- this module needs nothing of the screen's) has each key first: the
-- arrows move as the screen shows the menus, and a value can be typed.
-- A key it uses that repeats there (menukeys.repeats) is sent again while
-- it is held: after M.RepeatDelay ms, then every M.RepeatEvery ms (a
-- keyboard sends a key once, when pressed).
--
-- M.BeforeMenus' keys come before the menus' (after M.focus, below; and
-- not before an editor of theirs that takes every key: menukeys.modal): Shift+Page Up and Page
-- Down page the screen's system log, Shift+End has it follow the newest
-- lines again (screenui.lua); Ctrl+Page Up and Page Down page the screen's
-- tables (panels.page, the dashboard's TGs). An action with nothing to do
-- (no log or table shown) leaves the key to the menus and M.Bindings, as
-- if it had none here: Page Up and Down then change the program.
--
-- A key bound to one of M.Anywhere's actions (the panic: Ctrl+C) comes before all of these, whoever has the
-- keys: a page, a console, a name typed. Whoever has them is told, by its interrupt(), if it has one.
--   pckeyboard.anywhere(report, n)   the action such a key of a report is bound to, or nil
--
-- While M.focus is set (a handler: key(code, mods), repeats(code); the
-- screen's Lua console, a page over it) it has every key pressed, before the
-- menus, the actions and the notes: one that key gives false for does what it
-- does without it. Notes already sounding still end on release. Several may
-- want the keys (MiniDexed's own): the last to take them has them, and each
-- lets go of its own only. A game pad's buttons that are keys come the same way
-- (gamepad.lua).
--   pckeyboard.take(handler)    the keys are handler's (again: it comes first)
--   pckeyboard.leave(handler)   it wants them no more: they are the one's before
--   pckeyboard.offer(code, mods, pad)   a key for whoever has the keys (M.focus), then
--           for the menus on the screen: true if one used it, and, if it repeats while
--           held, a function that gives it once more (true to go on). pad: from a game pad
--   pckeyboard.repeater()    what repeats a key or button held, one for each keyboard or
--           pad: r.start(delay, every, again) calls again() after delay ms and then each
--           every ms, until it is false or M.RepeatMax has gone by; r.stop()
--
-- The modifiers held name the table of M.Bindings and M.BeforeMenus a key
-- is looked up in: "ctrl", "ctrl_shift", "alt" (with Shift or not),
-- "shift" or "" (none). A key with Alt or Shift held and no binding there
-- is looked up in "" too, and otherwise plays its note. With Ctrl held a
-- key plays no note: it is a command, or nothing: Ctrl+Z undoes the last
-- change made through the menus, Ctrl+Y (or Ctrl+Shift+Z) makes it again.

local ffi = require "ffi"
local bit = require "bit"
local actions = require "actions"
local display = require "display"
local keycodes = require "keycodes"
local sched = require "sched"
local fault = require "fault"
local util = require "util"
local ui = require "ui"

local M = {}

local K = keycodes

-- false: the keyboard does nothing here (a script's "keys" hook, hooks.lua,
-- may still use the reports)
M.Enabled = true
M.Velocity = 100
M.Channel = 1                   -- 1-16, as every other channel

local letter, digit = K.letter, K.digit
M.Keys = {
  -- the lower octave and a third: Z = C
  [letter "Z"] = 0, [letter "S"] = 1, [letter "X"] = 2, [letter "D"] = 3, [letter "C"] = 4,
  [letter "V"] = 5, [letter "G"] = 6, [letter "B"] = 7, [letter "H"] = 8, [letter "N"] = 9,
  [letter "J"] = 10, [letter "M"] = 11, [K.Comma] = 12, [letter "L"] = 13, [K.Period] = 14,
  [K.Semicolon] = 15, [K.Slash] = 16,
  -- the upper: Q = the C an octave above Z's
  [letter "Q"] = 12, [digit "2"] = 13, [letter "W"] = 14, [digit "3"] = 15, [letter "E"] = 16,
  [letter "R"] = 17, [digit "5"] = 18, [letter "T"] = 19, [digit "6"] = 20, [letter "Y"] = 21,
  [digit "7"] = 22, [letter "U"] = 23, [letter "I"] = 24, [digit "9"] = 25, [letter "O"] = 26,
  [digit "0"] = 27, [letter "P"] = 28, [K.BracketLeft] = 29, [K.Equal] = 30,
  [K.BracketRight] = 31,
}
M.Octave = 2                    -- Z's octave at the start: C2 (MIDI 48)
M.OctaveMin, M.OctaveMax = -2, 6        -- (C-2 is MIDI 0; ] in octave 6 is 127)
M.OctaveMs = 1500               -- how long the display says which notes the keys now play
M.octave = nil                  -- Z's octave now (nil: M.Octave, so that modules = {
                                -- pckeyboard = { Octave = 3 } } is used: D-L5)
-- The constants' ranges (main.lua checks modules' values: D-O5)
M.Ranges = { Velocity = { 1, 127 }, Channel = { 1, 16 }, Octave = { -2, 6 },
             OctaveMin = { -2, 6 }, OctaveMax = { -2, 6 } }
local function octave_now() return M.octave or M.Octave end

-- The note key code plays now (nil: none, or past MIDI's 127)
function M.note(code)
  local k = M.Keys[code]
  local n = k and 12 * (octave_now() + 2) + k
  return n and n >= 0 and n <= 127 and n or nil
end

-- Keys that run actions (actions.lua) instead of playing: the menus from
-- the keyboard, for a Pi without buttons or an encoder.
-- [modifiers] = { [code] = action }
M.Bindings = {
  [""] = {
    [K.Up] = "arrow_up", [K.Down] = "arrow_down",
    [K.Right] = "select", [K.Enter] = "select", [K.KeypadEnter] = "select",
    [K.Left] = "back", [K.Escape] = "back", [K.Backspace] = "back",
    [K.Home] = "home",
    [K.PageUp] = "program_up", [K.PageDown] = "program_down",
    [K.Tab] = "tg_up",
    [K.KeypadPlus] = "volume_up", [K.KeypadMinus] = "volume_down",
    [K.KeypadStar] = "octave_up", [K.KeypadSlash] = "octave_down",
    [K.F1] = "help", [K.F11] = "console_view", [K.F12] = "console",
  },
  -- up and down as turned with the switch held (shortcuts: Alt is the
  -- menus' on the screen too, menukeys.lua)
  alt = { [K.Up] = "press_up", [K.Down] = "press_down" },
  shift = { [K.Up] = "press_up", [K.Down] = "press_down", [K.Tab] = "tg_down" },
  ctrl = { [letter "Z"] = "undo", [letter "Y"] = "redo", [letter "C"] = "panic" },
  ctrl_shift = { [letter "Z"] = "redo" },
}
M.Anywhere = { panic = true }   -- [action] = true
-- Before the menus' keys (End there sets a value to its most): the
-- screen's system log (screenui.lua) and tables (panels.lua)
M.BeforeMenus = {
  shift = { [K.PageUp] = "log_page_up", [K.PageDown] = "log_page_down", [K.End] = "log_follow" },
  ctrl = { [K.PageUp] = "table_page_up", [K.PageDown] = "table_page_down" },
}

M.RepeatDelay = 400             -- ms before a held key repeats (0: never)
M.RepeatEvery = 50              -- ms between repeats
M.RepeatMax = 30000             -- ms: no repeats after (a release lost)

M.focus = nil                   -- the handler with every key (above): take, leave
M.menus = nil                   -- the menus' keys on the screen: menukeys.lua, once
                                -- loaded (panels.menu); a handler as M.focus

local takers = {}               -- who wants every key, the last to ask last

function M.leave(handler)
  for i = #takers, 1, -1 do
    if takers[i] == handler then table.remove(takers, i) end
  end
  M.focus = takers[#takers]
end

function M.take(handler)
  M.leave(handler)
  takers[#takers + 1], M.focus = handler, handler
end

-- The key to handler h (menukeys, or the focus)
local function give(h, code, mods, pad)
  if not h then return false end
  local repeats = h.repeats(code)       -- (asked first: the key may change what is shown)
  if not h.key(code, mods, pad) then return false end
  return true, repeats and function(now) return h.repeats(code) and h.key(code, now or mods, pad) end or nil
end

function M.offer(code, mods, pad)
  local used, again = give(M.focus, code, mods, pad)
  if not used then used, again = give(M.menus, code, mods, pad) end
  return used, again
end

function M.repeater()
  local r, task, since = {}, nil, 0
  function r.stop()
    if task then task:cancel() end
    task = nil
  end
  local function once(again)
    if (sched.now() - since) / 1000 <= M.RepeatMax and again() then return true end
    r.stop()
    return false
  end
  function r.start(delay, every, again)
    r.stop()
    if delay <= 0 then return end
    since = sched.now()
    task = sched.after(delay, function()
      task = nil
      if once(again) then task = sched.every(every, once, again) end
    end)
  end
  return r
end

local band = bit.band

-- The octave up or down (the keypad's * and /), held to its range; a
-- message says the notes the keys now play
local function octave(by)
  M.octave = util.clamp(octave_now() + by, M.OctaveMin, M.OctaveMax)
  local low, top = 12 * (M.octave + 2), 0
  for _, k in pairs(M.Keys) do top = math.max(top, k) end
  display.message("Keys", "Octave " .. M.octave,
                  util.note_name(math.max(low, 0)) .. "-" .. util.note_name(math.min(low + top, 127)), M.OctaveMs)
  return true
end
actions.register("octave_up", function() return octave(1) end, false)
actions.register("octave_down", function() return octave(-1) end, false)

-- The name of the modifiers held, as M.Bindings has them
local function modifiers(mods)
  local shift = band(mods, K.Shift) ~= 0
  if band(mods, K.Ctrl) ~= 0 then return shift and "ctrl_shift" or "ctrl" end
  return band(mods, K.Alt) ~= 0 and "alt" or shift and "shift" or ""
end

local function binding(tables, with, code)
  local t = tables[with]
  return t and t[code]
end

local function anywhere(code, mods)
  local action = binding(M.Bindings, modifiers(mods), code)
  return M.Anywhere[action or ""] and action or nil
end

function M.anywhere(report, n)
  if not M.Enabled then return nil end
  for i = 1, math.min(n - 1, K.Slots) do
    local action = report[i] ~= 0 and anywhere(report[i], report[0])
    if action then return action end
  end
end

-- A keyboard: fn(report, n). Its reports and notes make no garbage (the
-- menus' keys do what the menus do; a key held makes the tasks that
-- repeat it).
function M.new(emit)
  local Slots = K.Slots
  local last, keys = {}, {}
  for i = 1, Slots do last[i], keys[i] = 0, 0 end
  local msg = ffi.new("uint8_t[3]")

  local function find(list, code)
    for i = 1, Slots do
      if list[i] == code then return true end
    end
    return false
  end

  -- [code] = the channel and note of a key's note on: its note off goes
  -- there, even if M.Keys or M.Channel changed while it was held
  local channels, notes = {}, {}
  local function send(status, channel, note, velocity)
    msg[0], msg[1], msg[2] = status + channel - 1, note, velocity
    emit(msg, 3)
  end
  local function note_on(code)
    local n = M.note(code)
    if not n then return end
    channels[code], notes[code] = M.Channel, n
    send(0x90, M.Channel, n, M.Velocity)
  end
  local function note_off(code)
    local ch = channels[code]
    if not ch then return end
    channels[code] = nil
    send(0x80, ch, notes[code], 0)
  end

  local held, held_mods = 0, 0  -- the key that repeats, and the modifiers held now
  local repeats = M.repeater()
  local function used(code, was_used, again)
    if again then
      held = code
      repeats.start(M.RepeatDelay, M.RepeatEvery, function() return again(held_mods) end)
    end
    return was_used
  end

  local function press(code, mods)
    if not M.Enabled then return end    -- (here, not where the reports come in: what a key began before still ends)
    repeats.stop()              -- (a key pressed: the one held stops repeating)
    local first = anywhere(code, mods)
    if first then
      if M.focus and M.focus.interrupt then M.focus.interrupt() end
      local ok, why = actions.run(first)
      if ok == nil then fault.warn("pckeyboard", why) end
      return
    end
    local with = modifiers(mods)
    if ui.locked() then                 -- (the panel's: what plays goes on, the rest says that it is locked)
      local action = binding(M.Bindings, with, code) or binding(M.BeforeMenus, with, code)
      if action and not ui.let_through(action) then return end
      if not action and with ~= "ctrl" and with ~= "ctrl_shift" then return note_on(code) end
      local ok, why = true, nil
      if action then ok, why = actions.run(action) end
      if ok == nil then fault.warn("pckeyboard", why) end
      return
    end
    if used(code, give(M.focus, code, mods)) then return end
    local before = not (M.menus and M.menus.modal()) and binding(M.BeforeMenus, with, code)
    if before and actions.run(before) then return end   -- (false: nothing to do)
    if used(code, give(M.menus, code, mods)) then return end
    local action = binding(M.Bindings, with, code)
    if not action and with ~= "ctrl" and with ~= "ctrl_shift" then
      action = binding(M.Bindings, "", code)
      if not action then note_on(code) end
    end
    if not action then return end
    local ok, why = actions.run(action)
    if ok == nil then fault.warn("pckeyboard", why) end   -- (false: nothing to do)
  end

  -- A code twice in a report counts once (the later slot is left empty)
  local function seen_before(list, i)
    for j = 1, i - 1 do
      if list[j] == list[i] then return true end
    end
    return false
  end

  return function(report, n)
    if n < Slots + 1 then return end
    for i = 1, Slots do
      local code = report[i]
      if code >= K.ErrorRollOver and code <= K.ErrorUndefined then
        return                  -- (rollover, an error: as the last report)
      end
      keys[i] = code
    end
    for i = 2, Slots do
      if keys[i] ~= 0 and seen_before(keys, i) then keys[i] = 0 end
    end
    held_mods = report[0]       -- (Shift let go while an arrow is held: its next step is a plain one)
    for i = 1, Slots do         -- released keys
      local code = last[i]
      if code ~= 0 and not find(keys, code) then
        if held == code then repeats.stop() end
        note_off(code)
      end
    end
    -- the report is taken before the presses run: a press that throws
    -- is not run again by the next report, and the others still run
    last, keys = keys, last
    local mods = report[0]
    for i = 1, Slots do         -- pressed keys
      local code = last[i]
      if code ~= 0 and not find(keys, code) then fault.call("pckeyboard", press, code, mods) end
    end
  end
end

return M
