-- pckeyboard.lua: plays notes from a USB PC keyboard (device "ukbd1").
--
--   local kbd = pckeyboard.new(function(message, length) ... end)
--   kbd(report, n)        -- report: modifiers, then 6 key codes
--
-- Each key press is a note on (velocity M.Velocity) and each release a note
-- off, on channel M.Channel. The keys are two piano rows of a QWERTY keyboard: Z S X D C V ... is C3 to
-- C4, Q 2 W 3 E ... is C2 to B3 (the C++ note names). Change M.Keys to
-- remap them: [USB HID key code] = note.
--
-- A script sees each report first with hooks.on("keys", fn(report, n,
-- device)), and uses it up by returning true; M.Enabled = false turns
-- this module off.
--
-- Other keys work the menus (M.Actions; M.AltActions with Alt held, else
-- M.ShiftActions with Shift: [code] = action, keycodes.lua's codes): the
-- arrows turn (up, down), select (right) and go back (left); Enter (and
-- the keypad's), Esc, Backspace, Home, Page Up/Down (program), Tab (TG)
-- and keypad +/- (volume) do what they say; Alt+↑ ↓ (or Shift+↑ ↓) are
-- as turned with the switch held, as with the menus on the screen; F12
-- runs "console" (the screen's Lua console registers it while one is
-- shown). Shift+Page Up and Shift+Page Down page the screen's system log,
-- Shift+End has it follow the newest lines again (M.ShiftFirstActions:
-- these come before the menus' keys, so they page the log whatever the
-- menus show; screenui.lua). Alt+Page Up and Alt+Page Down page the
-- screen's tables (M.AltFirstActions, before the menus' keys too:
-- panels.page, the dashboard's TGs). While the menus
-- are on the HDMI screen (panels.menu), menukeys.lua (M.menus: it puts
-- itself there; this module needs nothing of the screen's) has each key first:
-- the arrows move as the screen shows the menus, and a value can be typed.
-- A key it uses that repeats there (menukeys.repeats) is sent again while
-- it is held: after M.RepeatDelay ms, then every M.RepeatEvery ms (a
-- keyboard sends a key once, when pressed).
--
-- While M.focus is set (a handler: key(code, mods), repeats(code); the
-- screen's Lua console) it has every key pressed, before the menus, the
-- actions and the notes; notes already sounding still end on release.
--
-- With Ctrl held a key plays no note: it is a command (M.CtrlActions,
-- with Shift too M.CtrlShiftActions: [code] = action), or nothing: Ctrl+Z
-- undoes the last change made through the menus, Ctrl+Y (or Ctrl+Shift+Z)
-- makes it again.

local ffi = require "ffi"
local bit = require "bit"
local actions = require "actions"
local keycodes = require "keycodes"
local sched = require "sched"
local fault = require "fault"

local M = {}

local K = keycodes

-- false: the keyboard does nothing here (a script's "keys" hook, hooks.lua,
-- may still use the reports)
M.Enabled = true
M.Velocity = 100
M.Channel = 1                   -- 1-16, as every other channel

local letter, digit = K.letter, K.digit
M.Keys = {
  [K.Comma] = 72,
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
  [K.Up] = "up", [K.Down] = "down",             -- turn
  [K.Right] = "select", [K.Enter] = "select", [K.KeypadEnter] = "select",
  [K.Left] = "back", [K.Escape] = "back", [K.Backspace] = "back",
  [K.Home] = "home",
  [K.PageUp] = "program_up", [K.PageDown] = "program_down",
  [K.Tab] = "tg_up",
  [K.KeypadPlus] = "volume_up", [K.KeypadMinus] = "volume_down",
  [K.F12] = "console",
}
-- With Alt (or Shift), up and down are as turned with the switch held
-- (shortcuts: Alt is the menus' on the screen too, menukeys.lua)
M.AltActions = { [K.Up] = "press_up", [K.Down] = "press_down" }
M.ShiftActions = { [K.Up] = "press_up", [K.Down] = "press_down", [K.Tab] = "tg_down" }
-- With Shift (and no Ctrl or Alt), before the menus' keys (End there sets
-- a value to its most): the screen's system log (screenui.lua)
M.ShiftFirstActions = { [K.PageUp] = "log_page_up", [K.PageDown] = "log_page_down",
                        [K.End] = "log_follow" }
-- With Alt (and no Ctrl or Shift), as those: the screen's tables (panels.lua)
M.AltFirstActions = { [K.PageUp] = "table_page_up", [K.PageDown] = "table_page_down" }
M.CtrlActions = { [letter "Z"] = "undo", [letter "Y"] = "redo" }
M.CtrlShiftActions = { [letter "Z"] = "redo" }

M.RepeatDelay = 400             -- ms before a held key repeats (0: never)
M.RepeatEvery = 50              -- ms between repeats
M.RepeatMax = 30000             -- ms: no repeats after (a release lost)

M.focus = nil                   -- a handler with every key (above)
M.menus = nil                   -- the menus' keys on the screen: menukeys.lua, once
                                -- loaded (panels.menu); a handler as M.focus

local band = bit.band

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
    local n = M.Keys[code]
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

  -- The key held and repeating (0: none), its modifiers, the handler it
  -- goes to, when it was pressed, and the task that repeats it
  local held, held_mods, held_by, held_since, task = 0, 0, nil, 0, nil
  local function stop()
    held = 0
    if task then
      sched.cancel(task)
      task = nil
    end
  end
  -- The key held, once again: true to go on repeating; else it stops
  -- (and the task repeating it is cancelled)
  local function repeat_once()
    if held ~= 0 and (sched.now() - held_since) / 1000 <= M.RepeatMax
       and held_by.repeats(held) and held_by.key(held, held_mods) then
      return true
    end
    stop()
    return false
  end
  local function start()          -- (M.RepeatDelay after the press: task is this one)
    task = nil
    if repeat_once() then task = sched.every(M.RepeatEvery, repeat_once) end
  end
  -- The key goes to handler h (menukeys, or the focus); true if used
  local function use(h, code, mods)
    local repeats = h.repeats(code)     -- (asked first: the key may change what is shown)
    if not h.key(code, mods) then return false end
    if repeats and M.RepeatDelay > 0 then
      held, held_mods, held_by, held_since = code, mods, h, sched.now()
      task = sched.after(M.RepeatDelay, start)
    end
    return true
  end

  local function press(code, mods)
    stop()                      -- (a key pressed: the one held stops repeating)
    if M.focus then
      use(M.focus, code, mods)
      return
    end
    local ctrl, shift, alt = band(mods, K.Ctrl) ~= 0, band(mods, K.Shift) ~= 0,
                             band(mods, K.Alt) ~= 0
    local first = not ctrl and (shift and not alt and M.ShiftFirstActions[code]
                                or alt and not shift and M.AltFirstActions[code])
    if first then
      actions.run(first)
      return
    end
    if M.menus and use(M.menus, code, mods) then return end
    local action
    if band(mods, K.Ctrl) ~= 0 then
      action = band(mods, K.Shift) ~= 0 and M.CtrlShiftActions[code] or M.CtrlActions[code]
    else
      action = band(mods, K.Alt) ~= 0 and M.AltActions[code]
        or band(mods, K.Shift) ~= 0 and M.ShiftActions[code] or M.Actions[code]
      if not action then note_on(code) end
    end
    if action then actions.run(action) end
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
    for i = 1, Slots do         -- released keys
      local code = last[i]
      if code ~= 0 and not find(keys, code) then
        if held == code then stop() end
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
