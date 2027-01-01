-- menu/values.lua: the values behind the menus' items, for a view that shows a whole list (the HDMI screen's: menuview.lua),
-- for what sets them from outside the menus (remote.lua), and to choose from by name.
--
--   values.install(M, H, E)   into menu.lua's M; E: what it asks of the engine. What the engine needs of it:
--                             { items_to_choose }

local D = require "menu.layout"
local S = require "synth"
local fault = require "fault"
local hooks = require "hooks"
local midi = require "midi"
local targets = require "targets"
local util = require "util"

local Module = {}

function Module.install(M, H, E)
local Update, as_owner, at, bind, changing, described, flush =
  E.Update, E.as_owner, E.at, E.bind, E.changing, E.described, E.flush
local goes_round, highlight, list_tg, look, on_back, place, read =
  E.goes_round, E.highlight, E.list_tg, E.look, E.on_back, E.place, E.read
local redraw, s, set_bank, set_number, shown_where, stack_names, this_tg =
  E.redraw, E.s, E.set_bank, E.set_number, E.shown_where, E.stack_names, E.this_tg
local unused, voices_undo =
  E.unused, E.voices_undo

-- The values behind the items, for a view that shows a whole list (the
-- HDMI screen's: menuview.lua). A record is
--   { value = the number the item steps (nil: a value shown, not set by
--             number: a voice by name, a name typed),
--     p = its range: { min, max, step, default, next, format, undo, valid,
--           and kind, picture: below },
--     text = as the LCD shows it,
--     kind = "number", "names" (a few steps, each a word: Poly, Mono),
--            "switch" (Off, On) or "text" (no number),
--     names = the text of each step ("names", "switch"),
--     steps = how many steps it has (nil: stepped by p.next alone),
--     default = its default's number (nil: none),
--     picture = true if its text is a picture of it (Volume's bar),
--     cursor = the cursor's place in a name typed (from 0),
--     own = true while it is a screen of its own (Store, a question): text only,
--     get = its part's other parameters (p.format's second argument) }

M.ChoicesMax = 2000             -- a value with more steps than this has no choices
M.NamesMax = 64                 -- one with more steps than this is a number, not names

-- A value whose text is a picture of it (Volume's and Pan's bars of
-- blocks), by its format, unless its p says (p.picture): a view shows its
-- number
M.Pictures = { [D.Format.volume] = true, [D.Format.pan] = true }
-- A value of two steps named so is a switch, unless its p says (p.kind):
-- [the least's name] = the most's
M.SwitchNames = { Off = "On" }

local function picture(p) return p.picture or M.Pictures[p.format] end

-- The number of steps of p, or nil (stepped by p.next alone)
local function steps_of(p)
  if not p.step or p.step <= 0 then return nil end
  return math.floor((p.max - p.min) / p.step + 0.5) + 1
end

-- The text of each of r's n steps, as its format shows it (a step it
-- fails on: the number, and the error reported once), or nil if it has
-- no format
local function step_names(r, n)
  local p = r.p
  if not p.format or not n then return nil end
  local names = {}
  for k = 1, n do
    local v = p.min + (k - 1) * p.step
    local ok, t = pcall(p.format, v, r.get)
    if not ok then fault.report("menu format", t) end
    names[k] = ok and tostring(t) or tostring(v)
  end
  return names
end

-- What r's value is: { kind, names, steps }, kept by its p while the range
-- (and p.names_key, if it has one) is the same: the names of a few steps
-- do not change. p.kind, if set, says: "number", "names" or "switch";
-- else the names say (a word, not "-3" or "1.5 ms": names; two named as
-- M.SwitchNames: a switch).
local kinds = setmetatable({}, { __mode = "k" })
local function kind_of(r)
  local p = r.p
  local k = kinds[p]
  if k and k.min == p.min and k.max == p.max and k.step == p.step
     and k.names_key == p.names_key then return k end
  local steps = steps_of(p)
  k = { kind = "number", steps = steps, min = p.min, max = p.max, step = p.step,
        names_key = p.names_key }
  kinds[p] = k
  if p.kind == "number" or picture(p) or not steps or steps > M.NamesMax then return k end
  local names = step_names(r, steps)
  if not names then return k end
  local words = p.kind ~= nil
  for _, t in ipairs(names) do
    if not tonumber(t) and not t:match("^[+-]?[%d%.]+") then words = true break end
  end
  if words then
    k.names = names
    k.kind = p.kind or (steps == 2 and M.SwitchNames[names[1]] == names[2] and "switch" or "names")
  end
  return k
end

-- Fills r with what item it (V: what it is) shows, for a view: r, or nil if it has
-- nothing to show there. A value that is not a number (a script's get) is shown as text.
local function record(r, V, it, up, tg)
  if not look(r, V, it, up, tg) then return nil end
  if r.at then r.text = r.at .. " " .. r.text end
  r.own = r.own or V.own
  local p, v = r.p, r.value
  if type(v) ~= "number" or v ~= v or not p then
    r.value, r.kind = nil, "text"
    if r.text == nil and v ~= nil then r.text = tostring(v) end
    return r
  end
  local k = kind_of(r)
  r.kind, r.names, r.steps = k.kind, k.names, k.steps
  r.picture = picture(p)
  if p.default ~= nil then r.default = D.to_number(p, p.default) end
  return r
end

-- The list a view shows: the one shown, or while a value's screen is
-- shown, the list it was opened from (with that item highlighted).
--   { items = the menu, shown = { i, ... } (the items not passed over:
--     unused TGs), round = true if it goes round at its ends,
--     highlight = i, back = true if a Back row ends it, on_back = true while that is highlighted (and
--     highlight is the last item), editing = true while an item's own screen is shown, path = { name, ... } (the items opened to get to the list) }
function M.list()
  local editing = s.current == nil
  local items = s.current or s.parent or {}
  local shown = {}
  for i = 1, #items do
    if not unused(items, i) then shown[#shown + 1] = i end
  end
  return { items = items, shown = shown, highlight = editing and s.item or s.selection, round = goes_round(items),
           back = s.depth > (editing and 1 or 0), on_back = on_back(),
           editing = editing, path = stack_names(s.depth - (editing and 2 or 1)) }
end

function M.value_at(i, r)
  local it, up, tg
  if s.current then
    it, up, tg = at(s.current, i), s.parameter, list_tg()
  elseif s.depth > 0 then
    it, up, tg = at(s.parent, i), s.stack[s.depth - 1].parameter, this_tg()
  end
  local V = it and described(it)
  local open = not s.current and i == s.item
  if V and (open or not V.own) then return record(r or {}, V, it, up, tg) end
  if s.current and it and it.detail and i == s.selection then     -- (what the LCD's line 1 says of it)
    r = r or {}
    for k in pairs(r) do r[k] = nil end
    r.text, r.kind, r.own = it.detail(), "text", true
    return r
  end
  if V or not open or it.handler == H.menu then return nil end
  r = r or {}                           -- (a script's own: the LCD's line)
  for k in pairs(r) do r[k] = nil end
  r.text, r.kind, r.own = E.value_line(), "text", true
  return r
end

function M.value(r)
  if s.current then return nil end
  local it, up, tg = shown_where()
  local V = it and described(it)
  r = V and record(r or {}, V, it, up, tg)
  if not r or r.own then return nil end
  r.item = it
  return r
end

local set_record = {}
function M.set_value(v)
  if type(v) ~= "number" or v ~= v then
    return nil, ("menu: %s is not a number"):format(tostring(v))
  end
  M.dismiss()                   -- (as a key ends it)
  local r = M.value(set_record)
  if not r then return nil, "menu: no value is shown" end
  local it, p = r.item, r.p
  if r.value == nil then return nil, ("menu: %s is not set by number"):format(it.name) end
  if p.step and p.step % 1 == 0 then v = util.round(v) end
  v = util.clamp(v, p.min, p.max)
  if p.valid and not p.valid(v) then
    return nil, ("menu: %s %s: not one it can have"):format(it.name, tostring(v))
  end
  local _, up, tg = shown_where()
  set_number(described(it), it, up, tg, r, v)
  redraw()
  return true
end

-- What the menus do is the user's, also when a script turned them (twoknobs.lua): what they
-- ask for does not go with that script, nor is its answer lost, for which undo waits
local function users(fn)
  return function(...)
    if not hooks.owner_now() then return fn(...) end
    return as_owner(false, fn, ...)
  end
end
for _, name in ipairs { "event", "undo", "redo", "set_value" } do M[name] = users(M[name]) end

---------------------------------------------------------------------------
-- Set from outside the menus (remote.lua)

function M.put(path, v)
  local t, why = targets.find(path)
  if not t then return nil, why end
  local tg, name = t.tg, t.name
  if tg == "all" then return nil, path .. ": one TG at a time" end
  if tg and (name == "voice" or name == "bank") then
    if name == "bank" and not S.bank_valid(v, tg) then return nil, ("bank %s: not on the card"):format(tostring(v)) end
    local kind, capture, apply = voices_undo(tg)
    changing(function()
      if name == "bank" then return set_bank(tg, v) end
      S.set(tg, "voice", v)
      midi.send_program(tg)
      flush()
    end, kind, capture, apply, path)
    return true
  end
  if not D.range_of(t) then return t.set(tg, v) end     -- (a text: the devices it hears)
  local e = bind(path)
  local kind, capture, apply = nil, function()
    local now = read({}, e)
    return now and now.value
  end, e.set
  if e.undo then kind, capture, apply = e.undo() end
  local ok
  changing(function()
    ok, why = t.set(tg, v)
    flush()
  end, kind, capture, apply, path)
  if not ok then return nil, why end
  return true
end

---------------------------------------------------------------------------
-- Choosing by name (a view's list to choose from, and its search): the
-- names of what the item shown can be set to, or of the list's items.
--   { title, names = { text, ... }, current = k (the one now, or 0),
--     choose = fn(k): sets it (as the item's own setter would: undone as one
--     step) or, in a list, highlights it }

-- (a list may have its own: choices = fn(menu). A record may have moved = fn(k), called as
-- the highlight goes to one, and find = fn(text): the record to choose from while that is
-- typed, instead of those of names that hold it)

local function items_to_choose()
  local l = M.list()
  local names, ids = {}, {}
  for _, i in ipairs(l.shown) do
    names[#names + 1] = l.items[i].name
    ids[#ids + 1] = i
  end
  local all                             -- (the other menus' items, looked up once a search)
  return { title = l.path[#l.path] or "", names = names, current = place(ids, l.highlight),
           choose = function(k) highlight(ids[k]) end,
           find = function(text)
             if text:find("^%s*$") then return nil end
             all = all or require("menu.find").items(l)
             return require("menu.find").find(all, text)
           end }
end

function M.choices()
  if s.current then                     -- a list: its items
    if s.current.choices then return s.current.choices(s.current) end
    return items_to_choose()
  end
  local it, up, tg = shown_where()
  if not it then return nil end
  if s.asked and s.asked.it == it then return nil end
  local V = described(it)
  if V and V.choices then
    local c = V.choices(it, up, tg)
    local choose = c and c.choose
    if c then
      c.title, c.choose = it.name, users(function(k)
        if this_tg() ~= tg then return redraw(Update) end       -- (the knob has gone on to another TG since)
        return choose(k)
      end)
    end
    return c
  end
  local r = M.value()
  if not r or r.value == nil or not r.steps or r.steps > M.ChoicesMax then return nil end
  local names = r.names or step_names(r, r.steps)
  if not names then return nil end
  local p, current = r.p, 0
  for k = 1, r.steps do
    if math.abs(p.min + (k - 1) * p.step - r.value) < p.step / 2 then current = k end
  end
  return { title = it.name, names = names, current = current,
           choose = function(k) M.set_value(p.min + (k - 1) * p.step) end }
end

return { items_to_choose = items_to_choose }
end

return Module
