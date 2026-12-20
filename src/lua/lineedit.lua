-- lineedit.lua: a line editor for typed keys (USB HID codes, as a PC
-- keyboard sends them), with history: the screen's Lua console uses it
-- (notes/hdmi-menu.md §12.1). It draws nothing: view() gives what to show.
--
--   local ed = lineedit.new({ history = 200 })
--   ed:key(code, mods)   "enter" (ed.text is the line; ed:submit() keeps it
--           in the history and clears it), "esc", true (used) or false
--   ed:view(width)       the part of the line to show in width cells and
--           the cursor's column in it (scrolled sideways to keep it in view)
--   ed:set(text)         the line, the cursor at its end
--
-- Keys: characters (a US layout: menukeys.Chars); ← → Home End; Ctrl+← →
-- by word; Backspace Delete; Ctrl+A E (start, end), K (delete to the end),
-- U (to the start), W (the word before); ↑ ↓ the history (the line being
-- typed is kept while stepping through it); Enter; Esc.

local bit = require "bit"

local M = {}

local Ctrl, Shift, Alt = 0x11, 0x22, 0x44
local Right, Left, Down, Up = 0x4F, 0x50, 0x51, 0x52
local Enter, KeypadEnter, Esc, Backspace, Delete = 0x28, 0x58, 0x29, 0x2A, 0x4C
local Home, End = 0x4A, 0x4D
local function letter(c) return 0x04 + c:byte() - ("A"):byte() end

local Editor = {}
Editor.__index = Editor

function M.new(o)
  o = o or {}
  return setmetatable({ text = "", pos = 0, scroll = 0, history = {}, keep = o.history or 200,
                        at = nil, typed = nil }, Editor)
end

function Editor:set(text)
  self.text, self.pos = text, #text
end

-- The line into the history (not a repeat of the last, nor blank), and cleared
function Editor:submit()
  local t = self.text
  if t:match("%S") and self.history[#self.history] ~= t then
    self.history[#self.history + 1] = t
    if #self.history > self.keep then table.remove(self.history, 1) end
  end
  self.text, self.pos, self.scroll, self.at, self.typed = "", 0, 0, nil, nil
  return t
end

local function word_left(t, p)
  while p > 0 and not t:sub(p, p):match("[%w_]") do p = p - 1 end
  while p > 0 and t:sub(p, p):match("[%w_]") do p = p - 1 end
  return p
end
local function word_right(t, p)
  local n = #t
  while p < n and not t:sub(p + 1, p + 1):match("[%w_]") do p = p + 1 end
  while p < n and t:sub(p + 1, p + 1):match("[%w_]") do p = p + 1 end
  return p
end

function Editor:step(by)       -- through the history: -1 older, +1 newer
  local h = self.history
  if #h == 0 then return end
  local at = self.at or (#h + 1)
  local to = math.max(1, math.min(#h + 1, at + by))
  if to == at then return end
  if self.at == nil then self.typed = self.text end
  self.at = to
  self:set(to > #h and (self.typed or "") or h[to])
  if to > #h then self.at, self.typed = nil, nil end
end

function Editor:key(code, mods)
  mods = mods or 0
  local ctrl, alt = bit.band(mods, Ctrl) ~= 0, bit.band(mods, Alt) ~= 0
  local t, p = self.text, self.pos
  if code == Enter or code == KeypadEnter then return "enter" end
  if code == Esc then return "esc" end
  if ctrl then
    if code == Left then self.pos = word_left(t, p)
    elseif code == Right then self.pos = word_right(t, p)
    elseif code == letter "A" then self.pos = 0
    elseif code == letter "E" then self.pos = #t
    elseif code == letter "K" then self.text = t:sub(1, p)
    elseif code == letter "U" then self.text, self.pos = t:sub(p + 1), 0
    elseif code == letter "W" then
      local q = word_left(t, p)
      self.text, self.pos = t:sub(1, q) .. t:sub(p + 1), q
    else return false end
    return true
  end
  if code == Left then self.pos = math.max(0, p - 1)
  elseif code == Right then self.pos = math.min(#t, p + 1)
  elseif code == Home then self.pos = 0
  elseif code == End then self.pos = #t
  elseif code == Backspace then
    if p > 0 then self.text, self.pos = t:sub(1, p - 1) .. t:sub(p + 1), p - 1 end
  elseif code == Delete then self.text = t:sub(1, p) .. t:sub(p + 2)
  elseif code == Up then self:step(-1)
  elseif code == Down then self:step(1)
  else
    if alt then return false end
    local c = require("menukeys").Chars[code]
    if not c then return false end
    local ch = bit.band(mods, Shift) ~= 0 and c[2] or c[1]
    if not ch then return false end
    self.text, self.pos = t:sub(1, p) .. ch .. t:sub(p + 1), p + 1
  end
  return true
end

-- What to show in width cells: the text and the cursor's column. The
-- cursor kept in view, a few cells from either edge where the line goes on
function Editor:view(width)
  local n, p = #self.text, self.pos
  local margin = math.min(4, math.floor(width / 4))
  local s = self.scroll
  if p - s > width - 1 - margin then s = p - (width - 1 - margin) end
  if p - s < margin then s = p - margin end
  s = math.max(0, math.min(s, math.max(0, n + 1 - width)))
  if p - s > width - 1 then s = p - width + 1 end
  self.scroll = s
  return self.text:sub(s + 1, s + width), p - s
end

return M
