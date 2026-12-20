-- pckeyboard.lua: plays notes from a USB PC keyboard (device "ukbd1").
--
--   local kbd = pckeyboard.new(function(message, length) ... end)
--   kbd(report, n)        -- report: modifiers, then 6 key codes
--
-- Each key press is a note on (velocity M.Velocity) and each release a note
-- off on channel 1, as CPCKeyboard gives them. The
-- keys are two piano rows of a QWERTY keyboard: Z S X D C V ... is C3 to
-- C4, Q 2 W 3 E ... is C2 to B3 (the C++ note names). Change M.Keys to
-- remap them: [USB HID key code] = note.
--
-- A script sees each report first with hooks.on("keys", fn(report, n,
-- device)), and uses it up by returning true; M.Enabled = false turns
-- this module off.
--
-- Other keys work the menus (M.Actions, M.ShiftActions: [code] = action):
-- the arrows turn (up, down), select (right) and go back (left); Enter,
-- Esc, Backspace, Home, Page Up/Down (program), Tab (TG) and keypad +/-
-- (volume) do what they say. While the menus are on the HDMI screen
-- (panels.menu), menukeys.lua has each key first: the arrows move as the
-- screen shows the menus, and a value can be typed. A key it uses that
-- repeats (the arrows, Backspace, Delete, Page Up/Down) is sent again while
-- it is held: after M.RepeatDelay ms, then every M.RepeatEvery ms (a
-- keyboard sends a key once, when pressed).
--
-- While M.focus is set (a handler: key(code, mods), repeats(code); the
-- screen's Lua console) it has every key pressed, before the menus, the
-- actions and the notes; notes already sounding still end on release.
-- M.ConsoleKey (F12) calls M.on_console_key() if it is set (the console
-- takes the focus, or gives it back), before anything else.
--
-- With Ctrl held a key plays no note: it is a command (M.CtrlActions,
-- with Shift too M.CtrlShiftActions: [code] = action), or nothing: Ctrl+Z
-- undoes the last change made through the menus, Ctrl+Y (or Ctrl+Shift+Z)
-- makes it again.

local ffi = require "ffi"
local bit = require "bit"
local actions = require "actions"
local sched = require "sched"
-- Actions is required where used: it requires this module.

local M = {}

-- false: the keyboard does nothing here (a script's "keys" hook, hooks.lua,
-- may still use the reports)
M.Enabled = true
M.Velocity = 100
M.Channel = 1                   -- 1-16, as every other channel

-- USB HID key codes: A..Z are 0x04..0x1D, 1..9 are 0x1E..0x26, "," is 0x36
local function letter(c) return 0x04 + c:byte() - ("A"):byte() end
local function digit(c) return 0x1E + c:byte() - ("1"):byte() end

M.Keys = {
  [0x36] = 72,                  -- ,
  [letter "M"] = 71, [letter "J"] = 70, [letter "N"] = 69,
  [letter "H"] = 68, [letter "B"] = 67, [letter "G"] = 66,
  [letter "V"] = 65, [letter "C"] = 64, [letter "D"] = 63,
  [letter "X"] = 62, [letter "S"] = 61, [letter "Z"] = 60,
  [letter "U"] = 59, [digit "7"] = 58, [letter "Y"] = 57,
  [digit "6"] = 56, [letter "T"] = 55, [digit "5"] = 54,
  [letter "R"] = 53, [letter "E"] = 52, [digit "3"] = 51,
  [letter "W"] = 50, [digit "2"] = 49, [letter "Q"] = 48,
}

-- Keys that run actions (actions.lua) instead of playing: the menus from
-- the keyboard, for a Pi without buttons or an encoder. [code] = action
M.Actions = {
  [0x52] = "up", [0x51] = "down",               -- arrow up, down: turn
  [0x4F] = "select", [0x28] = "select", -- arrow right, Enter
  [0x50] = "back", [0x29] = "back", [0x2A] = "back",    -- left, Esc, Backspace
  [0x4A] = "home",                      -- Home
  [0x4B] = "program_up", [0x4E] = "program_down",       -- Page Up, Page Down
  [0x2B] = "tg_up",                     -- Tab
  [0x57] = "volume_up", [0x56] = "volume_down", -- keypad + and -
}
-- With Shift, up and down are as turned with the switch held (shortcuts)
M.ShiftActions = { [0x52] = "press_up", [0x51] = "press_down", [0x2B] = "tg_down" }
local Shift = 0x22              -- the modifier bits of both shift keys
local Ctrl = 0x11
M.CtrlActions = { [letter "Z"] = "undo", [letter "Y"] = "redo" }
M.CtrlShiftActions = { [letter "Z"] = "redo" }

M.RepeatDelay = 400             -- ms before a held key repeats (0: never)
M.RepeatEvery = 50              -- ms between repeats
M.RepeatMax = 30000             -- ms: no repeats after (a release lost)

M.focus = nil                   -- a handler with every key (above)
M.ConsoleKey = 0x45             -- F12
M.on_console_key = nil

function M.new(emit)
  local last = { 0, 0, 0, 0, 0, 0 }
  local msg = ffi.new("uint8_t[3]")

  local function find(keys, code)
    for i = 1, 6 do
      if keys[i] == code then return true end
    end
    return false
  end

  -- [code] = { channel, note } of a key's note on: its note off goes
  -- there, even if M.Keys or M.Channel changed while it was held
  local playing = {}
  local function note(status, code, velocity)
    local p = playing[code]
    if status == 0x80 then
      playing[code] = nil
      if not p then return end
    else
      local n = M.Keys[code]
      if not n then return end
      p = { M.Channel, n }
      playing[code] = p
    end
    msg[0], msg[1], msg[2] = status + p[1] - 1, p[2], velocity
    emit(msg, 3)
  end

  -- The menu key held (and repeating): { code, task }
  local held
  local function stop()
    if held then
      sched.cancel(held.task)
      held = nil
    end
  end
  local function hold(code, mods, target)
    local menukeys = target or require "menukeys"
    if M.RepeatDelay <= 0 or not menukeys.repeats(code) then return end
    local t0 = sched.now()
    held = { code = code }
    held.task = sched.every(M.RepeatEvery, function()
      local ms = (sched.now() - t0) / 1000
      if ms > M.RepeatMax then held = nil return false end
      if ms >= M.RepeatDelay and not menukeys.key(code, mods) then held = nil return false end
    end)
  end

  return function(report, n)
    if n < 7 then return end
    local keys = {}
    for i = 1, 6 do keys[i] = report[i] end
    for i = 1, 6 do             -- released keys
      local code = last[i]
      if code ~= 0 and not find(keys, code) then
        if held and held.code == code then stop() end
        note(0x80, code, 0)
      end
    end
    for i = 1, 6 do             -- pressed keys
      local code = keys[i]
      if code ~= 0 and not find(last, code) then
        local mods = report[0]
        stop()                  -- (a key pressed: the one held stops repeating)
        local focus = M.focus
        if code == M.ConsoleKey and M.on_console_key and M.on_console_key() then
          -- (the console took the focus, or gave it back)
        elseif focus then
          if focus.key(code, mods) then hold(code, mods, focus) end
        elseif require("menukeys").key(code, mods) then
          hold(code, mods)
        else
          if bit.band(mods, Ctrl) ~= 0 then
            local action = bit.band(mods, Shift) ~= 0 and M.CtrlShiftActions[code]
                           or M.CtrlActions[code]
            if action then actions.run(action) end
          else
            local action = bit.band(mods, Shift) ~= 0
                     and M.ShiftActions[code] or M.Actions[code]
            if action then
              actions.run(action)
            else
              note(0x90, code, M.Velocity)
            end
          end
        end
      end
    end
    last = keys
  end
end

return M
