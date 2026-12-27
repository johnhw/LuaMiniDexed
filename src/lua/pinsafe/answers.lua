-- answers.lua: how someone at a new Pi says yes, "try again" or "switch it off", with
-- whatever they have that is known to work: a PC keyboard, the console (serial or
-- telnet), and, once the walkthrough has seen them work, a knob, a button and a MIDI
-- keyboard. No natives: the walkthrough (guide.lua) hands on what comes in.
--
--   local a = answers.new()
--   a:begin()                a new question: the choice is back at the first
--   a:key(char)              a key's character ("\n": Enter)    -> an answer, or nil
--   a:word(text)             a word typed at the console        -> the same
--   a:note(n, now)           a MIDI note on (a.midi set): the same key M.Times in a row, as
--                            anyone asked if they hear something plays a few notes
--   a:turn(steps, now)       a proven knob turned: moves the choice (a.at)
--   a:switch(level, now)     the proven switch's level, each pass (0: pressed)
--   a:tick(now)              a knob with no switch: its choice, left alone
--   a:hold(level, now)       the proven switch, while no question is asked: true once it was held
--                            for M.HoldMs: that part is passed over (there may be nothing else to say so with)
--   a:how()                  lines that say how to answer, for what works now
--   a:can()                  true if any of the last three works
-- An answer is "yes", "again" or "off".
--   a.knob = "Menu knob"     proven: it chooses; a.knob_switch true: a press takes it
--   a.button = "Button 1"    proven, if there is no knob: once yes, twice again, held off
--   a.midi = true            a MIDI keyboard is proven: C, D, E, each three times
--   a.pad = true             a game controller is plugged in: A and B, the keys Enter and Esc (gamepad.lua)
-- Times are in ms.

local buttons = require "buttons"

local M = {}
M.__index = M

M.Order = { "yes", "again", "off" }
M.DwellMs = 4000                -- a knob with no switch: its choice left alone so long is taken
M.Times, M.NoteMs = 3, 1500     -- a key so often, with no other between and no longer pause
M.Double, M.Long = 400, 1000    -- ms: the button's double click and long press
M.HoldMs = 1500

-- (these keys only: a hand that lands on others says nothing)
local Keys = { y = "yes", ["\n"] = "yes", n = "again", d = "off" }
local Words = { y = "yes", yes = "yes", ok = "yes", n = "again", no = "again", again = "again", r = "again", retry = "again",
                d = "off", disable = "off", off = "off", skip = "off", s = "off" }
local Notes = { [0] = "yes", [2] = "again", [4] = "off" }        -- (C, D, E of any octave)

function M.new()
  return setmetatable({ at = 1 }, M)
end

function M:begin()
  self.at, self.changed, self.last_note = 1, nil, nil
  self.hold_from, self.hold_ready = nil, false          -- (it has to be up once)
  self.machine = buttons.new { double = M.Double, long = M.Long, click = "yes", double_click = "again", long_press = "off" }
  buttons.held(self.machine)    -- (the press that ended the last step is not an answer to this)
end

function M:key(char) return char and Keys[char:lower()] end
function M:word(text) return Words[tostring(text or ""):lower():match("^%s*(.-)%s*$")] end
function M:note(n, now)
  if not self.midi then return end
  if n == self.last_note and now - self.note_at <= M.NoteMs then self.times = self.times + 1 else self.times = 1 end
  self.last_note, self.note_at = n, now
  if self.times < M.Times then return end
  self.times, self.last_note = 0, nil
  return Notes[n % 12]
end

function M:turn(steps, now)
  if not self.knob then return end
  self.at = math.max(1, math.min(#M.Order, self.at + (steps > 0 and 1 or -1)))
  self.changed = now
end

function M:switch(level, now)
  if not self.machine then self:begin() end
  local t = buttons.trigger(self.machine, level, now)
  if self.knob and self.knob_switch then
    if t == "click" then return M.Order[self.at] end
  elseif self.button then
    return t == "click" and "yes" or t == "double_click" and "again" or t == "long_press" and "off" or nil
  end
end

function M:hold(level, now)
  if level ~= 0 then
    self.hold_from, self.hold_ready = nil, true
  elseif self.hold_ready then
    self.hold_from = self.hold_from or now
    if now - self.hold_from >= M.HoldMs then
      self.hold_ready = false
      return true
    end
  end
  return false
end

function M:tick(now)
  if self.knob and not self.knob_switch and self.changed and now - self.changed >= M.DwellMs then
    self.changed = nil
    return M.Order[self.at]
  end
end

function M:can() return self.knob ~= nil or self.button ~= nil or self.midi == true end

function M:how()
  local out = {}
  if self.knob then
    out[1] = self.knob_switch and ("%s: turn to choose, press to answer; hold it to pass over a part that you do not have"):format(self.knob)
      or ("%s: turn to choose, then leave it for %d seconds"):format(self.knob, M.DwellMs / 1000)
  elseif self.button then
    out[1] = ("%s: press once for yes, twice to try again, hold to switch off"):format(self.button)
  end
  if self.midi then out[#out + 1] = "MIDI keyboard: any C three times is yes, any D three times try again, any E three times switch off" end
  if self.pad then out[#out + 1] = "Game controller: A is yes, B try again" end
  out[#out + 1] = "PC keyboard: Y yes, N try again, D switch off (Esc ends the walkthrough)"
  out[#out + 1] = "Serial or telnet console: type y, n or d, and Enter (pinsafe off ends it)"
  out[#out + 1] = "You can switch the Pi off at any time: nothing breaks, and it begins again at the next start"
  return out
end

return M
