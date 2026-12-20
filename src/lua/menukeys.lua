-- menukeys.lua: a PC keyboard's keys on the menus while a view of them is on
-- the screen (panels.menu; notes/hdmi-menu.md §3, §5). pckeyboard.lua hands
-- each key pressed here first; what is not used here plays or runs its
-- action as ever. Without a view the keys are pckeyboard.lua's alone.
--
-- In a list (M.ListKeys, M.ListShortcuts: [code] = the menu event):
--   ↑ ↓           the highlight up, down (the encoder's turn)
--   → Enter       open it (a submenu, or its value)
--   ← Esc Bksp    back
--   Home          the Home menu
--   Alt+↑ ↓       as turned with the switch held (the next TG or OP);
--                 Shift too, as without a screen (pckeyboard.lua)
-- While a value is edited (an item's own screen; M.ValueKeys: [code] = what
-- it does):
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
-- A key that does nothing there says why (a message: "no default here").
-- A key held repeats (pckeyboard.lua) where that steps on: keycodes.Repeats'
-- keys (arrows, Backspace, Delete, pages), but in a list only those that
-- move the highlight (not ← → Backspace: they open and go back once).
-- Anywhere:
--   Ctrl+F        search (M.SearchKey): the list's items, or the names the
--                 value edited can have (a voice of the bank, a bank, a
--                 performance, a choice), in a list to choose from (below)
-- A list to choose from (Ctrl+F, or Enter on a choice) takes every
-- key: typing narrows it to the names that hold the text (any case), as a
-- line is edited (lineedit.lua: ← → Backspace Delete, Ctrl+U W ...); ↑ ↓
-- Page Up/Down Home End move (M.PickerSteps), Enter takes the one chosen
-- (a list's item is highlighted, a value set), Esc closes it.
-- A name (a performance's, a voice's) takes typed characters over the one
-- at the cursor; ← → Home End move it, Backspace deletes the one before
-- it, Delete the one at it; ↑ ↓ step it (as the encoder); Enter is Select
-- (a performance's name: save), Esc goes back.
-- The number field (Enter on a number) takes every key, edited as a line
-- (lineedit.lua): Enter sets the value, Esc leaves it as it was. It takes a number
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
--   menukeys.modal()   true while a list to choose from, the number field or
--           a name typed is shown: it takes every key (pckeyboard.lua's
--           keys before the menus' wait)
--   menukeys.parse(text, current)   the number text means, or nil and why
--   menukeys.nudge(n [, fine])   the value edited n steps up (down if n <
--           0), as n turns (each through the ui.event hook, as a button's;
--           a message showing is ended by the first, as by any key); fine:
--           by 1 where a step is larger (Volume's 8). true, or nil and why
--   menukeys.set_default()   the value edited back to its default: true, or
--           nil and why
--   menukeys.TypedMax   the characters a number field or a search holds
--   menukeys.ListKeys, .ListShortcuts, .ValueKeys, .PickerSteps,
--           .SearchKey   the keys (above), tables to change

local bit = require "bit"
local keycodes = require "keycodes"
local lineedit = require "lineedit"
local menu = require "menu"
local view = require "menuview"
local pckeyboard = require "pckeyboard"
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
local char = keycodes.char

-- The keys, [code] = what they do (keycodes.lua's codes)
M.SearchKey = keycodes.letter "F"       -- with Ctrl
-- In a list: the menu event (↑: the item before, as the encoder turned down)
M.ListKeys = {
  [Up] = "down", [Down] = "up",
  [Right] = "select", [Enter] = "select", [KeypadEnter] = "select",
  [Left] = "back", [Esc] = "back", [Backspace] = "back",
  [Home] = "home",
}
-- In a list with Alt or Shift held: the shortcuts
M.ListShortcuts = { [Up] = "press_down", [Down] = "press_up" }
-- A value edited: "up", "down" (Alt: the shortcut, Ctrl: 10 steps, Shift:
-- by 1), "least", "most", "default", "enter" (below), "back"
M.ValueKeys = {
  [Up] = "up", [Right] = "up", [Down] = "down", [Left] = "down",
  [Home] = "least", [End] = "most", [Backspace] = "default", [Delete] = "default",
  [Enter] = "enter", [KeypadEnter] = "enter", [Esc] = "back",
}
-- A list to choose from: the moves (Home and End: its ends)
M.PickerSteps = { [Up] = -1, [Down] = 1, [PageUp] = -10, [PageDown] = 10 }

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
    m = m .. (s:match("^[eE][+-]?%d+", i + #m) or "")        -- (an exponent: "1e-05")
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
  if v == 0 then v = 0 end                      -- (not -0)
  return v
end

---------------------------------------------------------------------------
-- The value edited

-- A key that did nothing says why (a message on the menus' screens); used
local function said(ok, why)
  if not ok and why then menu.message("", (tostring(why):gsub("^%w+: ", "")), "") end
  return true
end

function M.nudge(n, fine)
  local _, editing = menu.current()
  if not editing then return nil, "menukeys: no value is edited" end
  local r = menu.value(shown)
  if fine and r and r.value ~= nil and not r.p.next and (r.p.step or 1) > 1 then
    return menu.set_value(r.value + n)
  end
  for _ = 1, math.abs(n) do ui.menu_event(n < 0 and "down" or "up") end
  return true
end

function M.set_default()
  local r = menu.value(shown)
  if not r or r.default == nil then return nil, "menukeys: no default here" end
  return menu.set_value(r.default)
end

---------------------------------------------------------------------------
-- The number field (menuview.field: { item, ed (a lineedit), error })

local function close()
  view.field = nil
  view.poke()
end

local function field_key(code, mods)
  local f = view.field
  local r = menu.value(shown)
  if not r or r.item ~= f.item then close(); return false end   -- (the menus moved on)
  local ed = f.ed
  if code == Esc then
    close()
  elseif code == Enter or code == KeypadEnter then
    local v, err = M.parse(ed.text, r.value)
    if v and (v < r.p.min or v > r.p.max) then v, err = nil, "out of range" end
    if v then v, err = menu.set_value(v) end
    if v then view.field = nil else f.error = err end
    view.poke()
  else
    local text, pos = ed.text, ed.pos
    ed:key(code, mods)
    if ed.text ~= text or ed.pos ~= pos then
      f.error = nil
      view.poke()
    end
  end
  return true                   -- (every key, while it is open: no notes)
end

---------------------------------------------------------------------------
-- A list to choose from (menuview.picker: menu.choices's, and owner, search
-- (Ctrl+F's), ed (a lineedit: what is typed), matches = { k, ... } (the
-- names that hold its text), at (in matches))

-- The names that hold the picker's text (any case); the one at kept if it
-- still matches, else the first (or the one now, with no text)
local function filter(pk)
  local want = pk.ed.text:lower()
  local was = pk.matches and pk.matches[pk.at]
  local m, at = {}, nil
  for k, name in ipairs(pk.names) do
    if want == "" or name:lower():find(want, 1, true) then
      m[#m + 1] = k
      if k == was then at = #m end
      if not at and want == "" and k == pk.current then at = #m end
    end
  end
  pk.matches, pk.at = m, at or 1
end

local function open_picker(search)
  local c = menu.choices()
  if not c or #c.names == 0 then return nil, "menukeys: nothing to choose from here" end
  c.owner = view.owner(menu.list())
  c.search, c.ed = search, lineedit.new { history = 0, max = M.TypedMax }
  filter(c)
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
  local step = M.PickerSteps[code]
  if step or code == Home or code == End then
    pk.at = util.clamp(code == Home and 1 or code == End and n or pk.at + step, 1, math.max(n, 1))
  elseif code == Esc then
    view.picker = nil
  elseif code == Enter or code == KeypadEnter then
    local k = pk.matches[pk.at]
    if not k then return true end
    view.picker = nil
    pk.choose(k)
  else
    local text = pk.ed.text
    pk.ed:key(code, mods)
    if pk.ed.text ~= text then filter(pk) end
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

local function list_key(code, mods)
  local name = band(mods, Alt + Shift) ~= 0 and M.ListShortcuts[code] or M.ListKeys[code]
  return name ~= nil and event(name)
end

-- A step of a value: n 1 up, -1 down
local function step(n, mods)
  if band(mods, Alt) ~= 0 then return event(n > 0 and "press_up" or "press_down") end
  if band(mods, Ctrl) ~= 0 then return said(M.nudge(10 * n)) end
  if band(mods, Shift) ~= 0 then return said(M.nudge(n, true)) end
  return event(n > 0 and "up" or "down")
end

-- Enter: a number: type one; a switch: flip it; a choice: its list; else
-- Select (a screen of its own: the performances, Store)
local function enter(r)
  local kind = r and r.value ~= nil and r.kind
  if kind == "number" then
    view.field = { item = r.item, ed = lineedit.new { history = 0, max = M.TypedMax } }
    view.poke()
    return true
  elseif kind == "switch" then
    return said(menu.set_value(r.value == r.p.min and r.p.max or r.p.min))
  elseif kind == "names" and open_picker(false) then
    return true
  end
  return event("select")
end

local function set_number(r, which)
  if not (r and r.value ~= nil) then return said(nil, "menukeys: not set by number") end
  return said(menu.set_value(which == "least" and r.p.min or r.p.max))
end

-- What M.ValueKeys' names do (mods: the modifier bits)
local ValueVerbs = {
  up = function(mods) return step(1, mods) end,
  down = function(mods) return step(-1, mods) end,
  least = function() return set_number(menu.value(shown), "least") end,
  most = function() return set_number(menu.value(shown), "most") end,
  default = function() return said(M.set_default()) end,
  enter = function() return enter(menu.value(shown)) end,
  back = function() return event("back") end,
}

local function value_key(code, mods)
  local verb = ValueVerbs[M.ValueKeys[code]]
  return verb ~= nil and verb(mods)
end

function M.repeats(code)
  if view.views == 0 or not keycodes.Repeats[code] then return false end
  local _, editing = menu.current()
  if editing or view.picker or view.field then return true end
  local name = M.ListKeys[code]
  return name == "up" or name == "down"         -- (in a list: not open, back)
end

function M.modal()
  return view.views > 0 and (view.picker ~= nil or view.field ~= nil or menu.text() ~= nil)
end

function M.key(code, mods)
  if view.views == 0 then
    view.field, view.picker = nil, nil
    return false
  end
  if view.picker and picker_key(code, mods) then return true end
  if code == M.SearchKey and band(mods, Ctrl) ~= 0 then       -- (never a note)
    return said(open_picker(true))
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

pckeyboard.menus = M            -- (the keys come here first, while a view is shown)

return M
