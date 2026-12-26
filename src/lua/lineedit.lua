-- lineedit.lua: a line editor for typed keys (USB HID codes, as a PC
-- keyboard sends them), with history: the screen's Lua console uses it
-- (notes/hdmi.md). It draws nothing: view() gives what to show.
--
--   local ed = lineedit.new({ history = n, max = m })   n lines kept
--                        (default lineedit.History, read when one is
--                        kept); m: the most characters the line holds
--                        (default: no limit)
--   ed:key(code, mods)   "enter" (ed.text is the line; ed:submit() keeps it
--           in the history and clears it), "esc", true (used) or false
--   ed:submit()          the line, kept in the history (not a blank one,
--           nor the last again); the editor is cleared
--   ed:view(width)       the part of the line to show in width cells and
--           the cursor's column in it (scrolled sideways to keep it in view)
--   ed:set(text)         the line, the cursor at its end (a step through
--           the history starts again from the newest)
--   ed:replace(from, text)   the characters from from (counted from 0) to
--           the cursor replaced by text, the cursor after it (completion)
--   ed.text, ed.pos      the line, and the cursor (the characters before it)
--
-- Keys: characters (a US layout: keycodes.Chars); ← → Home End; Ctrl+← →
-- by word; Backspace Delete; Ctrl+A E (start, end), K (delete to the end),
-- U (to the start), W (the word before); ↑ ↓ the history (the line being
-- typed is kept while stepping through it); Enter; Esc.

local bit = require "bit"
local keycodes = require "keycodes"

local M = {}

M.History = 200                 -- lines kept, unless new is given a number

local K = keycodes
local letter = keycodes.letter

local Editor = {}
Editor.__index = Editor

function M.new(o)
  o = o or {}
  return setmetatable({ text = "", pos = 0, scroll = 0, history = {}, keep = o.history, max = o.max },
                      Editor)
end

-- (at: the history's line shown, nil: the one being typed, kept in typed)
function Editor:set(text)
  self.text, self.pos, self.at, self.typed = text, #text, nil, nil
end

function Editor:replace(from, text)
  self.text = self.text:sub(1, from) .. text .. self.text:sub(self.pos + 1)
  self.pos = from + #text
end

function Editor:submit()
  local t = self.text
  if t:match("%S") and self.history[#self.history] ~= t then
    self.history[#self.history + 1] = t
    if #self.history > (self.keep or M.History) then table.remove(self.history, 1) end
  end
  self:set("")
  self.scroll = 0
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
  local typed = self.at == nil and self.text or self.typed
  if to > #h then
    self:set(typed or "")
  else
    self:set(h[to])
    self.at, self.typed = to, typed
  end
end

function Editor:key(code, mods)
  mods = mods or 0
  local t, p = self.text, self.pos
  if code == K.Enter or code == K.KeypadEnter then return "enter" end
  if code == K.Escape then return "esc" end
  if bit.band(mods, K.Ctrl) ~= 0 then
    if code == K.Left then self.pos = word_left(t, p)
    elseif code == K.Right then self.pos = word_right(t, p)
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
  if code == K.Left then self.pos = math.max(0, p - 1)
  elseif code == K.Right then self.pos = math.min(#t, p + 1)
  elseif code == K.Home then self.pos = 0
  elseif code == K.End then self.pos = #t
  elseif code == K.Backspace then
    if p > 0 then self.text, self.pos = t:sub(1, p - 1) .. t:sub(p + 1), p - 1 end
  elseif code == K.Delete then self.text = t:sub(1, p) .. t:sub(p + 2)
  elseif code == K.Up then self:step(-1)
  elseif code == K.Down then self:step(1)
  else
    local ch = keycodes.char(code, mods)          -- (nil with Alt held)
    if not ch then return false end
    if self.max and #t >= self.max then return true end   -- (full: the key used, nothing typed)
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
