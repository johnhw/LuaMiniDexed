-- menukeys.lua: a PC keyboard's keys on the menus while a view of them is on
-- the screen (panels.menu; notes/hdmi-menu.md §3, §5). pckeyboard.lua hands
-- each key pressed here first; what is not used here plays or runs its
-- action as ever. Without a view the keys are pckeyboard.lua's alone.
--
-- In a list:
--   ↑ ↓           the highlight up, down (the encoder's turn)
--   → Enter       open it (a submenu, or its value)
--   ← Esc Bksp    back
--   Home          the Home menu
--   Alt+↑ ↓       as turned with the switch held (the next TG or OP)
-- While a value is edited (an item's own screen):
--   ↑ →  ↓ ←      a step up, down (the item's own step)
--   Shift+arrow   by 1 where the step is larger (Volume's 8)
--   Ctrl+arrow    10 steps
--   Home End      the least, the most
--   Bksp Delete   its default
--   Enter         a range: type a number (below); a switch: flip it; a
--                 long choice: its list (below); else Select (a screen of
--                 its own: the performances, Store)
--   Esc           back to the list
--   Alt+↑ ↓       as turned with the switch held
-- Anywhere:
--   Ctrl+F        search: the list's items, or the names the value edited
--                 can have (a voice of the bank, a bank, a performance,
--                 a choice), in a list to choose from (below)
-- A list to choose from (Ctrl+F, or Enter on a long choice) takes every
-- key: typing narrows it to the names that hold the text (any case),
-- Backspace deletes, ↑ ↓ Page Up/Down Home End move, Enter takes the one
-- chosen (a list's item is highlighted, a value set), Esc closes it.
-- A name (a performance's, a voice's) takes typed characters over the one
-- at the cursor; ← → Home End move it, Backspace deletes the one before
-- it, Delete the one at it; ↑ ↓ step it (as the encoder); Enter is Select
-- (a performance's name: save), Esc goes back.
-- The number field (Enter on a range) takes every key: Enter sets the
-- value, Esc leaves it as it was, Backspace deletes. It takes a number
-- ("64", "-12", "2.5k", "300 ms": a unit is dropped), arithmetic
-- ("64-12", "(1+2)*3"), or a change of the value shown ("+5", "*2", "/2"),
-- as the patch editor's sliders do (M.parse). Anything else, or out of
-- range, is refused: the field turns red and stays open.
--
--   menukeys.key(code, mods)   true if the key was used (code: a USB HID
--           key code, mods: the report's modifier bits)
--   menukeys.parse(text, current)   the number text means, or nil and why
--   menukeys.repeats(code)   true if the key repeats while it is held
--           (pckeyboard.lua repeats it: arrows, Backspace, Delete, Pages)

local menu = require "menu"
local view = require "menuview"
local bit = require "bit"

local M = {}

local Ctrl, Shift, Alt = 0x11, 0x22, 0x44       -- (left and right)
local Right, Left, Down, Up = 0x4F, 0x50, 0x51, 0x52
local Enter, Esc, Backspace, Home, Delete, End = 0x28, 0x29, 0x2A, 0x4A, 0x4C, 0x4D
local KeypadEnter = 0x58
local PageUp, PageDown, F = 0x4B, 0x4E, 0x09

---------------------------------------------------------------------------
-- What a typed value means (the patch editor's expr.js)

function M.parse(text, current)
  local s = tostring(text):match("^%s*(.-)%s*$")
  -- a unit after it is dropped ("300 ms", "2k Hz"); a k after a digit stays
  local head, word = s:match("^(.-)%s*(%a+)$")
  if word and word:lower() ~= "k" then
    s = word:sub(1, 1):lower() == "k" and head .. "k" or head    -- ("2 kHz": thousands)
  end
  if s == "" then return nil, "empty" end
  if s:match("^[+*/]") then s = "(" .. tostring(current or 0) .. ")" .. s end
  local i = 1
  local function peek()
    while s:sub(i, i) == " " do i = i + 1 end
    return s:sub(i, i)
  end
  local function fail(what)
    error({ what .. " at \"" .. (i <= #s and s:sub(i) or "the end") .. "\"" }, 0)
  end
  local expr
  local function primary()
    if peek() == "(" then
      i = i + 1
      local v = expr()
      if peek() ~= ")" then fail("a ) expected") end
      i = i + 1
      return v
    end
    local m = s:match("^%d+%.?%d*", i) or s:match("^%.%d+", i)
    if not m then fail("a number expected") end
    i = i + #m
    local v = tonumber(m)
    local c = peek()
    if c == "k" or c == "K" then i = i + 1; v = v * 1000 end
    return v
  end
  local function unary()
    local c = peek()
    if c == "-" then i = i + 1; return -unary() end
    if c == "+" then i = i + 1; return unary() end
    return primary()
  end
  local function term()
    local v = unary()
    local c = peek()
    while c == "*" or c == "/" do
      i = i + 1
      local r = unary()
      if c == "/" and r == 0 then fail("division by 0") end
      v = c == "*" and v * r or v / r
      c = peek()
    end
    return v
  end
  function expr()
    local v = term()
    local c = peek()
    while c == "+" or c == "-" do
      i = i + 1
      v = c == "+" and v + term() or v - term()
      c = peek()
    end
    return v
  end
  local ok, v = pcall(function()
    local v = expr()
    if peek() ~= "" then fail("unexpected text") end
    return v
  end)
  if not ok then return nil, type(v) == "table" and v[1] or tostring(v) end
  if v ~= v or v == math.huge or v == -math.huge then return nil, "not a number" end
  return v
end

---------------------------------------------------------------------------
-- The characters keys type (a US layout): [code] = { plain, shifted }

M.Chars = {
  [0x2C] = { " ", " " }, [0x2D] = { "-", "_" }, [0x2E] = { "=", "+" }, [0x2F] = { "[", "{" },
  [0x30] = { "]", "}" }, [0x31] = { "\\", "|" }, [0x33] = { ";", ":" }, [0x34] = { "'", "\"" },
  [0x35] = { "`", "~" }, [0x36] = { ",", "<" }, [0x37] = { ".", ">" }, [0x38] = { "/", "?" },
  [0x54] = { "/" }, [0x55] = { "*" }, [0x56] = { "-" }, [0x57] = { "+" }, [0x63] = { "." },
  [0x62] = { "0" },
}
local Chars = M.Chars
local Shifted = "!@#$%^&*()"
for d = 1, 10 do                                              -- 1..9, 0
  Chars[0x1D + d] = { tostring(d % 10), Shifted:sub(d, d) }
end
for d = 1, 9 do Chars[0x58 + d] = { tostring(d) } end         -- the keypad's 1..9
for c = 0, 25 do
  local l = string.char(97 + c)
  Chars[0x04 + c] = { l, l:upper() }
end
local function typed(code, mods)
  if bit.band(mods, Ctrl + Alt) ~= 0 then return nil end
  local c = Chars[code]
  return c and (bit.band(mods, Shift) ~= 0 and c[2] or c[1])
end

local function close()
  view.field = nil
  view.poke()
end

local function field_key(code, mods)
  local f = view.field
  local e = menu.editing()
  if not e or e.item ~= f.item then close(); return false end   -- (the menus moved on)
  if code == Esc then
    close()
  elseif code == Enter or code == KeypadEnter then
    local current = e.value and e.value.value
    local v, err = M.parse(f.text, current)
    local p = e.p
    if v and (v < p.min or v > p.max) then v, err = nil, "out of range" end
    if not v then
      f.error = err
      view.poke()
    else
      view.field = nil
      menu.set_value(v)
      view.poke()
    end
  elseif code == Backspace then
    f.text, f.error = f.text:sub(1, -2), nil
    view.poke()
  else
    local ch = typed(code, mods)
    if ch and #f.text < 24 then
      f.text, f.error = f.text .. ch, nil
      view.poke()
    end
  end
  return true                   -- (every key, while it is open: no notes)
end

---------------------------------------------------------------------------
-- A list to choose from (menuview.picker)

local function open_picker(search)
  local c = menu.choices()
  if not c or #c.names == 0 then return false end
  c.owner = view.owner(menu.list())
  c.search, c.text = search, ""
  view.filter(c)
  view.field = nil
  view.picker = c
  view.poke()
  return true
end

local function picker_key(code, mods)
  local pk = view.picker
  if pk.owner ~= view.owner(menu.list()) then
    view.picker = nil
    view.poke()
    return false                -- (the menus moved on: the key is theirs)
  end
  local n = #pk.matches
  local function go(at)
    pk.at = math.max(1, math.min(n, at))
    view.poke()
  end
  if code == Esc then
    view.picker = nil
    view.poke()
  elseif code == Enter or code == KeypadEnter then
    local k = pk.matches[pk.at]
    if k then
      view.picker = nil
      pk.choose(k)
      view.poke()
    end
  elseif code == Up then go(pk.at - 1)
  elseif code == Down then go(pk.at + 1)
  elseif code == PageUp then go(pk.at - 10)
  elseif code == PageDown then go(pk.at + 10)
  elseif code == Home then go(1)
  elseif code == End then go(n)
  elseif code == Backspace then
    if pk.text ~= "" then
      pk.text = pk.text:sub(1, -2)
      view.filter(pk)
      view.poke()
    end
  else
    local ch = typed(code, mods)
    if ch and #pk.text < 24 then
      pk.text = pk.text .. ch
      view.filter(pk)
      view.poke()
    end
  end
  return true                   -- (every key, while it is open: no notes)
end

---------------------------------------------------------------------------
-- A name typed (menu.text)

local function text_key(t, code, mods)
  local text, at, size = t.text, t.position, t.size
  if code == Left then menu.set_text(text, at - 1)
  elseif code == Right then menu.set_text(text, at + 1)
  elseif code == Home then menu.set_text(text, 0)
  elseif code == End then
    local last = #(text:gsub("%s+$", ""))
    menu.set_text(text, math.min(last, size - 1))
  elseif code == Backspace then
    if at > 0 then menu.set_text(text:sub(1, at - 1) .. text:sub(at + 1) .. " ", at - 1) end
  elseif code == Delete then
    menu.set_text(text:sub(1, at) .. text:sub(at + 2) .. " ", at)
  else
    local ch = typed(code, mods)
    if not ch then return nil end
    menu.set_text(text:sub(1, at) .. ch .. text:sub(at + 2), at + 1)
  end
  return true
end

---------------------------------------------------------------------------

local function event(name)             -- (as a button's: the ui.event hook first)
  require("ui").menu_event(name)
  return true
end

local function list_key(code, mods)
  if bit.band(mods, Alt) ~= 0 then
    if code == Up then return event("press_down") end
    if code == Down then return event("press_up") end
  end
  if code == Up then return event("down")             -- (down: the item before)
  elseif code == Down then return event("up")
  elseif code == Right or code == Enter or code == KeypadEnter then return event("select")
  elseif code == Left or code == Esc or code == Backspace then return event("back")
  elseif code == Home then return event("home") end
  return false
end

local function value_key(code, mods)
  local up = code == Up or code == Right
  local down = code == Down or code == Left
  if up or down then
    local n = up and 1 or -1
    if bit.band(mods, Alt) ~= 0 then return event(up and "press_up" or "press_down") end
    if bit.band(mods, Ctrl) ~= 0 then menu.nudge(10 * n) return true end
    if bit.band(mods, Shift) ~= 0 then menu.nudge(n, true) return true end
    return event(up and "up" or "down")
  end
  if code == Esc then return event("back") end
  local e = menu.editing()
  if code == Home or code == End then
    if e and not e.p.steps_only then menu.set_value(code == Home and e.p.min or e.p.max) end
    return true
  elseif code == Backspace or code == Delete then
    if e then menu.set_default() end
    return true
  elseif code == Enter or code == KeypadEnter then
    local kind = e and e.value and e.value.value ~= nil and not e.p.steps_only and view.kind(e.value)
    if kind == "range" or kind == "signed" then
      view.field = { item = e.item, text = "" }
      view.poke()
      return true
    elseif kind == "switch" then
      menu.set_value(e.value.value == e.p.min and e.p.max or e.p.min)
      return true
    elseif kind == "long" and open_picker(false) then
      return true
    end
    return event("select")
  end
  return false
end

local Repeats = { [Up] = true, [Down] = true, [Left] = true, [Right] = true,
  [Backspace] = true, [Delete] = true, [PageUp] = true, [PageDown] = true }
function M.repeats(code) return Repeats[code] == true end

function M.key(code, mods)
  if view.views == 0 then
    view.field, view.picker = nil, nil
    return false
  end
  if view.picker and picker_key(code, mods) then return true end
  if code == F and bit.band(mods, Ctrl) ~= 0 then         -- (Ctrl+F: never a note)
    open_picker(true)
    return true
  end
  if view.field then return field_key(code, mods) end
  if menu.list().editing then
    local t = menu.text and menu.text()
    if t then
      local used = text_key(t, code, mods)
      if used ~= nil then return used end
    end
    return value_key(code, mods)
  end
  return list_key(code, mods)
end

return M
