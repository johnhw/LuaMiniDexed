-- menuview.lua: the menus as an outline, for a screen bigger than the LCD
-- (the HDMI screen's menu: panels.menu). A second view of menu.lua's state,
-- never a menu of its own (notes/hdmi-menu.md §1, §2, §6):
--
--   →Performance           the items opened to get here, each indented one
--    →Save                 more
--     ►Load                the list: ► an item that opens a submenu, the
--      Level               highlight reversed; a value item's label, then
--      [█████42%░░░░░░░]   its widget under it (or beside it: inline)
--
-- A value's widget is chosen by what it is (menu.value_at's record):
--   a range              [██████▌░░░░░  99  ░░░░] (signed: grows from its 0)
--   a few choices        Poly  Mono  (the chosen one reversed)
--   a switch (Off, On)   ■ On, the square lit when on
--   a long choice, text  ◄ Sine ►, or the text
-- A label in the changed colour: the value is not its default. A range of
-- fewer than 64 steps has a detent mark (·) for each, where they fit. A
-- name being typed (menukeys.lua) shows its cursor.
--
-- A list to choose from (M.picker: a long choice opened with Enter, or a
-- search, Ctrl+F) takes the list's place while it is open: a field with
-- what is typed, then the names that hold it, the one chosen reversed and
-- the one now marked →.
--
--   menuview.rows(width, height, style, state)  the outline's rows: a list of
--           { key, runs } (runs for pane:put; key a string that changes when
--           the row does). style: colour numbers (menuview.style(o));
--           state: a table kept between calls (the scroll)
--   menuview.style(o)   colours by name or number, over M.Theme's

local menu = require "menu"
local D = require "menu.layout"
local screen = require "screen"
local panels_bar                -- panels.bar_runs (required when used: panels requires this)

local floor, max, min = math.floor, math.max, math.min
local hooks = require "hooks"

local M = {}

-- Redraws: views redraw when this changes (the menus wrote the display, or
-- M.poke(): the number field changed)
M.writes = 0
function M.poke() M.writes = M.writes + 1 end
hooks.on("menu.shown", M.poke, { name = "menuview" })

M.views = 0             -- menu views on the screen (panels.lua counts them)

-- The number field open on the value edited (menukeys.lua): { item, text,
-- error }, or nil
M.field = nil

-- The list to choose from (menukeys.lua): { title, names, current,
-- choose (menu.choices's), owner, search (Ctrl+F's), text (typed),
-- matches = { k, ... } (the names that hold text), at (in matches) }, or nil
M.picker = nil

-- What a picker belongs to: the item edited, or the list shown (l:
-- menu.list()); a picker is closed when the menus move off it
function M.owner(l)
  return l.editing and l.items[l.highlight] or l.items
end

-- The names that hold the picker's text (any case); the one at kept if it
-- still matches, else the first (or the one now, with no text)
function M.filter(pk)
  local want = pk.text:lower()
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

M.Theme = {
  fg = "bright_white", bg = 234, path = 245, submenu = 117, changed = 221,
  highlight_fg = 16, highlight_bg = 117, edit_fg = 16, edit_bg = 214,
  bar = 33, bar_edit = 214, bar_bg = 235, bar_empty = 239, choice = 250, on = "bright_green", off = 238,
  field_fg = "bright_white", field_bg = 24, field_error = 124,
}
M.Arrow, M.Sub, M.Up, M.Down, M.Left, M.Right = "\26", "\16", "\30", "\31", "\17", "\16"
M.Square = "\254"
M.Choices = 8           -- at most this many choices are shown in a row
M.ChoiceLetters = 24    -- (and with at most this many letters)

function M.style(o)
  local st = {}
  for k, v in pairs(M.Theme) do
    local c = o and o[k]
    if c == nil then c = v end
    st[k] = screen.colour(c)
  end
  st.inline = o and o.inline
  return st
end

---------------------------------------------------------------------------
-- Rows as runs. A row is built left to right; key is what it shows.

local Row = {}
Row.__index = Row
local function new_row(width, fg, bg)
  return setmetatable({ runs = {}, keys = {}, col = 0, width = width, fg = fg, bg = bg }, Row)
end
-- text (code page 437 bytes) in fg on bg, cut at the row's end
function Row:add(text, fg, bg)
  local room = self.width - self.col
  if room <= 0 or #text == 0 then return self end
  if #text > room then text = text:sub(1, room) end
  fg, bg = fg or self.fg, bg or self.bg
  local r = self.runs
  r[#r + 1] = screen.raw(text)
  r[#r + 1] = { fg, bg }
  self.keys[#self.keys + 1] = text .. "\0" .. fg .. "," .. bg
  self.col = self.col + #text
  return self
end
-- runs made elsewhere (a bar's), cols wide
function Row:add_runs(runs, cols)
  for i = 1, #runs, 2 do
    local t, a = runs[i], runs[i + 1]
    self.runs[#self.runs + 1] = t
    self.runs[#self.runs + 1] = a
    self.keys[#self.keys + 1] = screen.cells(t) .. "\0" .. a[1] .. "," .. a[2]
  end
  self.col = self.col + cols
  return self
end
function Row:pad(to, bg)
  to = min(to or self.width, self.width)
  if self.col < to then self:add((" "):rep(to - self.col), self.fg, bg or self.bg) end
  return self
end
function Row:done()
  self:pad()
  return { key = table.concat(self.keys, "\1"), runs = self.runs }
end

local function cells(s) return screen.cells(tostring(s or "")) end

---------------------------------------------------------------------------
-- The value widgets

-- The text a value shows: the LCD's, unless that is a picture of the
-- value (Volume's and Pan's bars of blocks): then the number
local function value_text(r)
  local t = r.text or ""
  if r.value ~= nil and (t:find("\255") or t:match("^[%.:]+$")) then return tostring(r.value) end
  return t
end

local function steps_of(p)
  if not p.step or p.step <= 0 then return math.huge end       -- (stepped by next alone)
  return floor((p.max - p.min) / p.step + 0.5) + 1
end

-- What widget a record gets: "range", "signed", "choices" (names), "switch",
-- "long" or "text". Kept by p (the names of a few choices do not change)
local kinds = setmetatable({}, { __mode = "k" })
local find_kind
local function kind_of(r)
  if r.value == nil or not r.p or type(r.p.min) ~= "number" then return "text" end
  local k = kinds[r.p]
  if not k then
    k = { find_kind(r) }
    kinds[r.p] = k
  end
  return k[1], k[2]
end
function find_kind(r)
  local p = r.p
  local n = steps_of(p)
  local format = r.format or p.format
  if format and n <= 64 then
    local names, letters, words = {}, 0, false
    for k = 0, n - 1 do
      local v = p.min + k * (p.step or 1)
      local ok, t = pcall(format, v)
      t = ok and tostring(t) or tostring(v)
      names[#names + 1] = t
      letters = letters + #t
      if not tonumber(t) and not t:match("^[+-]?[%d%.]+") and not t:find("\255")
         and not t:match("^[%.:]+$") then words = true end
    end
    if words then
      if n == 2 and names[1] == "Off" and names[2] == "On" then return "switch", names end
      if n <= M.Choices and letters <= M.ChoiceLetters then return "choices", names end
      return "long", names
    end
  end
  if p.min < 0 and p.max > 0 then return "signed" end
  return "range"
end

-- Draws r's widget into row from its column to width; editing: brightened
local function widget(row, r, st, width, editing)
  local kind, names = kind_of(r)
  local w = width - row.col
  if w <= 0 then return end
  local p = r.p
  if kind == "range" or kind == "signed" then
    panels_bar = panels_bar or require("panels").bar_runs
    local span = p.max - p.min
    local f = span > 0 and (r.value - p.min) / span or 0
    local from = kind == "signed" and (0 - p.min) / span or 0
    local bar = editing and st.bar_edit or st.bar
    row:add("[", st.path)
    local inner = max(1, w - 2)
    local n = steps_of(p)
    row:add_runs(panels_bar(inner, f, value_text(r), bar, st.bar_bg, from, st.bar_empty,
                            n < 64 and n or nil), inner)
    row:add("]", st.path)
  elseif kind == "choices" then
    local chosen = floor((r.value - p.min) / (p.step or 1) + 0.5) + 1
    for k, name in ipairs(names) do
      if k > 1 then row:add(" ") end
      if k == chosen then
        row:add(" " .. cells(name) .. " ", editing and st.edit_fg or st.highlight_fg,
                editing and st.edit_bg or st.choice)
      else
        row:add(" " .. cells(name) .. " ", st.choice)
      end
    end
  elseif kind == "switch" then
    local on = r.value ~= p.min
    row:add(M.Square, on and st.on or st.off)
    row:add(on and " On" or " Off", editing and st.bar_edit or st.fg)
  elseif kind == "long" then
    local fg = editing and st.bar_edit or st.fg
    row:add(M.Left .. " ", st.path):add(cells(value_text(r)), fg):add(" " .. M.Right, st.path)
  elseif r.cursor and editing then              -- (a name typed: its cursor)
    local t = cells(value_text(r))
    local c = r.cursor + 1
    row:add(t:sub(1, c - 1), st.bar_edit)
    row:add(t:sub(c, c) ~= "" and t:sub(c, c) or " ", st.edit_fg, st.edit_bg)
    row:add(t:sub(c + 1), st.bar_edit)
  else
    row:add(cells(value_text(r)), editing and st.bar_edit or st.fg)
  end
end

M.kind = kind_of        -- (menukeys: what Enter does)

local function changed(r)
  local p = r and r.p
  if not p or p.default == nil or r.value == nil then return false end
  local ok, d = pcall(D.to_number, p, p.default)
  return ok and d ~= r.value
end

-- The number field: what is typed, and a cursor; red if refused
local function field(row, f, st, width)
  local bg = f.error and st.field_error or st.field_bg
  row:add("[", st.path)
  local w = max(1, width - row.col - 1)
  local text = cells(f.text) .. "_"
  if #text > w then text = text:sub(-w) end
  row:add(text, st.field_fg, bg):pad(row.col + w - #text, bg)
  row:add("]", st.path)
end

---------------------------------------------------------------------------
-- The outline

-- An item's rows (1 or 2): its label (and widget, inline), its widget
local function item_rows(it, r, st, width, indent, highlight, editing, lcd)
  local out = {}
  local label = new_row(width, st.fg, st.bg)
  label:add((" "):rep(indent))
  local fg, bg = it.menu and st.submenu or (changed(r) and st.changed or st.fg), st.bg
  if highlight then
    fg = editing and st.edit_fg or st.highlight_fg
    bg = editing and st.edit_bg or st.highlight_bg
  end
  local name = cells(it.name)
  local mark = it.menu and M.Sub or " "
  if st.inline and r then
    local lw = st.label_width or 0
    label:add(mark .. name, fg, bg):pad(indent + 1 + lw + 1, bg):add(" ")
    local f = M.field
    if highlight and editing and f and f.item == it then
      field(label, f, st, width)
    else
      widget(label, r, st, width, highlight and editing)
    end
    out[1] = label:done()
    return out
  end
  label:add(mark .. name, fg, bg)
  if highlight then label:pad(width, bg) end
  out[1] = label:done()
  local shown = r
  if not shown and highlight and editing and lcd then shown = { text = lcd } end      -- (a screen of its own: the LCD's line)
  if shown then
    local row = new_row(width, st.fg, st.bg)
    row:add((" "):rep(indent + 1))
    local f = M.field
    if highlight and editing and f and f.item == it then
      field(row, f, st, width)
    else
      widget(row, shown, st, width, highlight and editing)
    end
    out[2] = row:done()
  end
  return out
end

-- The last column's mark on row k of area rows, scrolled top of total
local function scroll_mark(k, area, top, total)
  if k == 1 and top > 0 then return M.Up end
  if k == area and top + area < total then return M.Down end
  return " "
end

-- The picker's rows, under the path's
local function picker_rows(rows, pk, width, height, st, state, indent)
  local cw = max(1, width - 1)
  local head = new_row(width, st.fg, st.bg)
  head:add((" "):rep(indent))
  head:add(cells(pk.title) .. " ", st.edit_fg, st.edit_bg)
  head:add(pk.search and " Find " or " ", st.path)
  field(head, { text = pk.text, error = #pk.matches == 0 }, st, cw)
  rows[#rows + 1] = head:done()
  local area = height - #rows
  local total = #pk.matches
  local top = state.picker_top or 0
  if pk.at - 1 < top then top = pk.at - 1 end
  if pk.at > top + area then top = pk.at - area end
  top = max(0, min(top, total - area))
  state.picker_top = top
  for k = 1, area do
    local n = top + k
    local i = pk.matches[n]
    local row = new_row(width, st.fg, st.bg)
    if i then
      row:add((" "):rep(indent + 1))
      local mark = i == pk.current and M.Arrow or " "
      if n == pk.at then
        row:add(mark .. cells(pk.names[i]), st.highlight_fg, st.highlight_bg):pad(cw, st.highlight_bg)
      else
        row:add(mark, st.path):add(cells(pk.names[i]), i == pk.current and st.changed or st.fg)
      end
    elseif n == 1 then
      row:add((" "):rep(indent + 1)):add("(none)", st.path)
    end
    row:pad(cw):add(scroll_mark(k, area, top, total), st.path)
    rows[#rows + 1] = row:done()
  end
  return rows
end

function M.rows(width, height, st, state)
  local l = menu.list()
  local rows = {}
  local cw = max(1, width - 1)          -- (the last column: the scroll marks)
  local pk = M.picker
  if pk and pk.owner ~= M.owner(l) then pk, M.picker = nil, nil end
  -- the path: at most all but 3 rows, the deepest kept
  local np = #l.path
  local keep = min(np, max(0, height - 3))
  for k = np - keep + 1, np do
    local row = new_row(width, st.fg, st.bg)
    row:add((" "):rep(k - (np - keep) - 1)):add(M.Arrow .. cells(l.path[k]), st.path)
    rows[#rows + 1] = row:done()
  end
  local indent = keep
  if pk then return picker_rows(rows, pk, width, height, st, state, indent) end
  state.picker_top = nil
  -- the list: each item's rows
  if st.inline then
    local lw = 0
    for _, i in ipairs(l.shown) do lw = max(lw, #cells(l.items[i].name)) end
    st.label_width = min(lw, floor(cw / 2))
  end
  local lcd = select(3, menu.shown_text())
  -- each item's height (1, or 2 with a value under it; inline 1), known
  -- without reading its value: whether it has one is kept by item (and
  -- corrected as items in view are read)
  local has = state.has or setmetatable({}, { __mode = "k" })
  state.has = has
  local function value(i)
    local ok, r = pcall(menu.value_at, i)
    if not ok then r = { text = "err" } end
    has[l.items[i]] = r ~= nil
    return r
  end
  local heights, total, hl_from, hl_to = {}, 0, 1, 1
  for n, i in ipairs(l.shown) do
    local it = l.items[i]
    if has[it] == nil then value(i) end
    local hl = i == l.highlight
    local h = 1
    if not st.inline and (has[it] or (hl and l.editing)) then h = 2 end
    heights[n] = h
    if hl then hl_from, hl_to = total + 1, total + h end
    total = total + h
  end
  -- scrolled to keep the highlight in view
  local area = height - #rows
  local top = state.top or 0
  if hl_from - 1 < top then top = hl_from - 1 end
  if hl_to > top + area then top = hl_to - area end
  top = max(0, min(top, total - area))
  state.top = top
  -- the items in view, each drawn again only when what it shows changed
  local drawn = state.drawn or setmetatable({}, { __mode = "k" })
  state.drawn = drawn
  local lines, at = {}, 0
  for n, i in ipairs(l.shown) do
    local h = heights[n]
    if at + h > top and at < top + area then
      local it = l.items[i]
      local r = value(i)
      local hl = i == l.highlight
      local sig = table.concat({ r and tostring(r.value) or "-", r and r.text or "-",
                                 r and r.cursor or "",
                                 hl and (l.editing and "e" or "h") or "", indent, cw, st.label_width or 0,
                                 hl and l.editing and not r and lcd or "",
                                 hl and M.field and M.field.item == it and
                                   (M.field.text .. (M.field.error and "!" or "")) or "" }, "\0")
      local d = drawn[it]
      if not d or d.sig ~= sig then
        d = { sig = sig, rows = item_rows(it, r, st, cw, indent, hl, l.editing, lcd) }
        drawn[it] = d
      end
      for k = 1, h do lines[at + k] = d.rows[k] end
    end
    at = at + h
  end
  for k = 1, area do
    local x = lines[top + k]
    local mark = scroll_mark(k, area, top, total)
    if x then
      local runs = { unpack(x.runs) }
      runs[#runs + 1] = screen.raw(mark)
      runs[#runs + 1] = { st.path, st.bg }
      x = { key = x.key .. mark, runs = runs }
    else
      x = new_row(width, st.fg, st.bg):done()
    end
    rows[#rows + 1] = x
  end
  return rows
end

return M
