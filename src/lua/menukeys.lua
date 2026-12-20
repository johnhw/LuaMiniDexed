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
--   Enter         a number: type one (below); a switch: flip it; a
--                 choice (named steps): its list (below); else Select (a
--                 screen of its own: the performances, Store)
--   Esc           back to the list
--   Alt+↑ ↓       as turned with the switch held
-- A key held repeats (pckeyboard.lua) where that steps on: ↑ ↓ in a list
-- (not ← →: they open and go back once), the arrows on a value, and the
-- keys that move and delete in a name, a field or a list to choose from.
-- Anywhere:
--   Ctrl+F        search: the list's items, or the names the value edited
--                 can have (a voice of the bank, a bank, a performance,
--                 a choice), in a list to choose from (below)
-- A list to choose from (Ctrl+F, or Enter on a choice) takes every
-- key: typing narrows it to the names that hold the text (any case),
-- Backspace deletes, ↑ ↓ Page Up/Down Home End move, Enter takes the one
-- chosen (a list's item is highlighted, a value set), Esc closes it.
-- A name (a performance's, a voice's) takes typed characters over the one
-- at the cursor; ← → Home End move it, Backspace deletes the one before
-- it, Delete the one at it; ↑ ↓ step it (as the encoder); Enter is Select
-- (a performance's name: save), Esc goes back.
-- The number field (Enter on a number) takes every key: Enter sets the
-- value, Esc leaves it as it was, Backspace deletes. It takes a number
-- ("64", "-12", "2.5k", "300 ms": a unit is dropped), arithmetic
-- ("64-12", "(1+2)*3"), or a change of the value shown ("+5", "*2", "/2";
-- "-5" is the number -5, as a signed value needs), as the patch editor's
-- sliders do (M.parse). Anything else, or out of range, is refused: the
-- field turns red and stays open.
--
--   menukeys.key(code, mods)   true if the key was used (code: a USB HID
--           key code, keycodes.lua; mods: the report's modifier bits)
--   menukeys.repeats(code)   true if the key repeats while it is held, in
--           what is shown now (pckeyboard.lua asks before it hands the
--           key over, as the key may change what is shown)
--   menukeys.parse(text, current)   the number text means, or nil and why
--   menukeys.nudge(n [, fine])   the value edited n steps up (down if n <
--           0), as n turns; fine: by 1 where a step is larger (Volume's 8).
--           true, or nil and why
--   menukeys.set_default()   the value edited back to its default: true, or
--           nil and why
--   menukeys.TypedMax   the characters a number field or a search holds

local bit = require "bit"
local keycodes = require "keycodes"
local menu = require "menu"
local view = require "menuview"
local ui = require "ui"
local util = require "util"

local M = {}

M.TypedMax = 24

local band = bit.band
local Ctrl, Shift, Alt = keycodes.Ctrl, keycodes.Shift, keycodes.Alt
local Right, Left, Down, Up = keycodes.Right, keycodes.Left, keycodes.Down, keycodes.Up
local Enter, KeypadEnter, Esc = keycodes.Enter, keycodes.KeypadEnter, keycodes.Escape
local Backspace, Delete, Home, End = keycodes.Backspace, keycodes.Delete, keycodes.Home, keycodes.End
local PageUp, PageDown = keycodes.PageUp, keycodes.PageDown
local F = keycodes.letter("F")
local char = keycodes.char

local shown = {}                -- (menu.value's record, filled again for each key)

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
-- The value edited

function M.nudge(n, fine)
  local _, editing = menu.current()
  if not editing then return nil, "menukeys: no value is edited" end
  local r = menu.value(shown)
  if fine and r and r.value ~= nil and not r.p.next and (r.p.step or 1) > 1 then
    return menu.set_value(r.value + n)
  end
  for _ = 1, math.abs(n) do menu.event(n < 0 and "down" or "up") end
  return true
end

function M.set_default()
  local r = menu.value(shown)
  if not r or r.default == nil then return nil, "menukeys: no default here" end
  return menu.set_value(r.default)
end

---------------------------------------------------------------------------
-- The number field (menuview.field)

local function close()
  view.field = nil
  view.poke()
end

local function field_key(code, mods)
  local f = view.field
  local r = menu.value(shown)
  if not r or r.item ~= f.item then close(); return false end   -- (the menus moved on)
  if code == Esc then
    close()
  elseif code == Enter or code == KeypadEnter then
    local v, err = M.parse(f.text, r.value)
    if v and (v < r.p.min or v > r.p.max) then v, err = nil, "out of range" end
    if v then v, err = menu.set_value(v) end
    if v then view.field = nil else f.error = err end
    view.poke()
  elseif code == Backspace then
    f.text, f.error = f.text:sub(1, -2), nil
    view.poke()
  else
    local ch = char(code, mods)
    if ch and #f.text < M.TypedMax then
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

local PickerSteps = { [Up] = -1, [Down] = 1, [PageUp] = -10, [PageDown] = 10 }

local function picker_key(code, mods)
  local pk = view.picker
  if pk.owner ~= view.owner(menu.list()) then
    view.picker = nil
    view.poke()
    return false                -- (the menus moved on: the key is theirs)
  end
  local n = #pk.matches
  local step = PickerSteps[code]
  if step or code == Home or code == End then
    pk.at = util.clamp(code == Home and 1 or code == End and n or pk.at + step, 1, math.max(n, 1))
  elseif code == Esc then
    view.picker = nil
  elseif code == Enter or code == KeypadEnter then
    local k = pk.matches[pk.at]
    if not k then return true end
    view.picker = nil
    pk.choose(k)
  elseif code == Backspace then
    if pk.text == "" then return true end
    pk.text = pk.text:sub(1, -2)
    view.filter(pk)
  else
    local ch = char(code, mods)
    if not ch or #pk.text >= M.TypedMax then return true end
    pk.text = pk.text .. ch
    view.filter(pk)
  end
  view.poke()
  return true                   -- (every key, while it is open: no notes)
end

---------------------------------------------------------------------------
-- A name typed (menu.text): nil if the key is not the name's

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
    local ch = char(code, mods)
    if not ch then return nil end
    menu.set_text(text:sub(1, at) .. ch .. text:sub(at + 2), at + 1)
  end
  return true
end

---------------------------------------------------------------------------

local function event(name)             -- (as a button's: the ui.event hook first)
  ui.menu_event(name)
  return true
end

-- In a list: [code] = the menu event (up: the item before, as the
-- encoder turned down), and with Alt held
local ListEvents = {
  [Up] = "down", [Down] = "up",
  [Right] = "select", [Enter] = "select", [KeypadEnter] = "select",
  [Left] = "back", [Esc] = "back", [Backspace] = "back",
  [Home] = "home",
}
local AltListEvents = { [Up] = "press_down", [Down] = "press_up" }

local function list_key(code, mods)
  local name = band(mods, Alt) ~= 0 and AltListEvents[code] or ListEvents[code]
  return name ~= nil and event(name)
end

local function value_key(code, mods)
  local up = code == Up or code == Right
  if up or code == Down or code == Left then
    local n = up and 1 or -1
    if band(mods, Alt) ~= 0 then return event(up and "press_up" or "press_down") end
    if band(mods, Ctrl) ~= 0 then M.nudge(10 * n) return true end
    if band(mods, Shift) ~= 0 then M.nudge(n, true) return true end
    return event(up and "up" or "down")
  end
  if code == Esc then return event("back") end
  local r = menu.value(shown)
  local number = r and r.value ~= nil
  if code == Home or code == End then
    if number then menu.set_value(code == Home and r.p.min or r.p.max) end
    return true
  elseif code == Backspace or code == Delete then
    M.set_default()
    return true
  elseif code == Enter or code == KeypadEnter then
    local kind = number and r.kind
    if kind == "number" then
      view.field = { item = r.item, text = "" }
      view.poke()
      return true
    elseif kind == "switch" then
      menu.set_value(r.value == r.p.min and r.p.max or r.p.min)
      return true
    elseif kind == "names" and open_picker(false) then
      return true
    end
    return event("select")
  end
  return false
end

-- The keys that repeat while held: in a list to choose from, a number
-- field, a name typed, a value; in a list, ↑ ↓ alone
local PickerRepeats = { [Up] = true, [Down] = true, [PageUp] = true, [PageDown] = true,
                        [Backspace] = true }
local ValueRepeats = { [Up] = true, [Down] = true, [Left] = true, [Right] = true }
local ListRepeats = { [Up] = true, [Down] = true }

function M.repeats(code)
  if view.views == 0 then return false end
  if view.picker then return PickerRepeats[code] == true end
  if view.field then return code == Backspace end
  local _, editing = menu.current()
  if not editing then return ListRepeats[code] == true end
  if menu.text() then return keycodes.Repeats[code] == true end
  return ValueRepeats[code] == true
end

function M.key(code, mods)
  if view.views == 0 then
    view.field, view.picker = nil, nil
    return false
  end
  if view.picker and picker_key(code, mods) then return true end
  if code == F and band(mods, Ctrl) ~= 0 then         -- (Ctrl+F: never a note)
    open_picker(true)
    return true
  end
  if view.field and field_key(code, mods) then return true end   -- (false: it closed)
  local _, editing = menu.current()
  if editing then
    local t = menu.text()
    if t then
      local used = text_key(t, code, mods)
      if used ~= nil then return used end
    end
    return value_key(code, mods)
  end
  return list_key(code, mods)
end

require("pckeyboard").menus = M         -- (the keys come here first, while a view is shown)

return M
