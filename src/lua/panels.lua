-- panels.lua: the HDMI screen as framed panels of widgets (notes/hdmi-menu.md §7, §10a).
--
-- A layout is a tree: a panel, or a split of the screen into columns or
-- rows, each part of a fixed size or a share (weight) of what is left. The
-- tree fills the screen whatever its size, each panel in its own whole
-- frame (no line shared, nothing overlapping). A panel's widgets are laid
-- out down it, within whatever size it is given; a log (if any) takes the
-- rows left over.
--
--   panels.show(tree)       the screen laid out as tree: true, or nil and
--                           why (the screen as it was)
--   panels.stop()           the widgets no longer updated (the screen kept)
--   panels.get(name)        a panel (its widgets, panel:print for its log)
--   panels.disable(name), panels.enable(name[, on])   a panel switched off
--                           or on again: off, its frame and title "(off)"
--                           stay, its inside is blank, and nothing of it is
--                           drawn or updated (no panes, no widgets; prints
--                           to it dropped); the screen is laid out again.
--                           It holds for later layouts too
--   panels.enabled(name)    false if switched off; panels.disabled() the
--                           names switched off
--   panels.update(frames)   the widgets' work for this many frames (the
--                           screen's frame rate runs it; tests call it)
--   panels.places(tree, x, y, w, h)   where each panel goes: a list of
--                           { panel, x, y, w, h } (the frame's outside)
--
-- The tree:
--   { cols = { part, ... } }, { rows = { part, ... } }   a split; each part a
--           split or a panel, with size = cells (its frame's outside) or
--           weight = a share of the rest (default 1)
--   a panel { name, title, align ("left", "centre" (default), "right"),
--           widgets = { widget, ... }, fg, bg (its text, its fill), label
--           (the labels' colour), border ("single" (default), "double"),
--           border_fg, border_bg, title_fg, pad (columns inside the frame,
--           default 1) }
--
-- Widgets (each draws only when what it shows changes; colours by name or
-- number, as screen.lua's; fn is a function, called at the widget's rate,
-- every = frames, its errors shown as "err" and logged once):
--   panels.label(text, { fg, align })        a row of text
--   panels.gap(rows)                         blank rows (default 1)
--   panels.picture(art, { align, colours })  a picture (screen.picture's
--                           table, or its path), as many rows as it has, cut
--                           at the panel's width; align "left" (default),
--                           "centre" or "right". Its black background is the
--                           panel's; colours maps its palette places to
--                           others (fg and bg), e.g. { [15] = 208, [7] = 130 }
--                           to tint a white picture with a theme's colours
--   panels.value(label, fn, { width, label_width, format, colours, every })
--           "label  value": fn() -> the value, shown by format (a string
--           for string.format, or a function); colours a list of
--           { up to, colour }, the first the value is at most (for numbers)
--   panels.indicators(items, { columns, width, heading, on, off, hold, every })
--           items { { label, fn }, ... }: the label and a square, lit when
--           fn() is true, or for hold frames after a number fn() gives
--           changes (a count of events); in columns of width cells, or in
--           one row, the squares of a column lined up after its longest
--           label; heading after them, in the labels' colour
--   panels.channels(fn, { heading, on, off, hold, every })
--           16 squares under 123456789ABCDEFG: fn(ch) for ch 1-16, as an
--           indicator's; heading (a string or a list, a line each) beside
--   panels.vu(label, fn, { range, colours, dim, attack, release, hold,
--           peak_release, every })
--           a meter: fn() -> a level, 0-1 (1 full scale), shown over range
--           dB (default 48); colours along it { up to (0-1), colour } and
--           dim (their unlit colours). Its dynamics, the same at any width
--           or frame rate: a rise shown at once (attack 0, the default) or
--           over attack ms; a fall of release dB a second (default 20); the
--           peak held hold ms (default 1000), then falling peak_release dB a
--           second (default: release)
--   panels.output(channel)                   a VU meter's source: the
--           output's channel (1 left, 2 right), the loudest since it looked
--   panels.bar(label, fn, { min, max, format, fg, every })
--           the label, then under it [█████24%░░░░] (one row with
--           inline = true): fn() -> a value; format as value's (default:
--           a percentage of min-max)
--   panels.keys({ first, last, rows, source, tgs, channel, white, black,
--           gap, down, black_down, held, black_held, release, every })
--           a keyboard, notes first-last (default 21-108: a piano's 88),
--           in rows (default 2) as a piano (each white key 2 columns or
--           more, the black keys in the rows above the lowest), or in one
--           row (a key a column, or more); each key's colour its note's state:
--           not playing (white, black), its key down (down), held by a
--           pedal (held), sounding after its key came up (release: a list
--           of { level up to (0-255), colour }). Its notes from source
--           (default panels.notes(o))
--   panels.notes({ tgs, channel })           a keys widget's source: the
--           TGs in the list tgs (or a function giving it), or those on MIDI
--           channel channel (or in omni), or every TG (md_tg_notes)
--   panels.theme(name)                       a colour theme (themes.lua), by
--           name or as a table (nil: none): its colours for the panels,
--           the menu and the keys made after it (call it before making a
--           layout's widgets); a panel's own by its name
--   panels.colour(role, default)             a colour the theme names for a
--           role (its names), else default
--   panels.row(widget, ...)                  widgets side by side, each
--           its own width (or an equal share)
--   panels.menu({ inline, every, colours... })   the rows left: the menus
--           as an outline (menuview.lua: its Theme's names for colours),
--           redrawn as the menus change; inline: each value beside its
--           label, not under it. The panel's last widget
--   panels.console(o)                        a log (as panels.log's o) with
--           an input row under it: the screen's Lua console
--           (screenconsole.lua), focused with F12. The panel's last widget
--   panels.log({ heading, level, source, wrap })   the rows left: a log
--           pane (level "none" by default: only what is printed to it,
--           panel:print(text, fg)); heading a row above it
--   panels.bar_runs(width, fraction, text, fg, bg, from, empty_fg, ticks)   a
--           bar's cells as runs for pane:put, full from from (default 0)
--           to fraction, the text over its middle (the menu's bars)
--
-- A panel takes a text pane only if it has a widget that changes, and a
-- log pane for its log; frames, titles and fixed labels are drawn on the
-- background (screen.layout's hook), so they cost no pane. A screen has 16
-- panes at most.

local screen = require "screen"
local hooks = require "hooks"
local config = require "config"
local sched = require "sched"
local util = require "util"
local ffi = require "ffi"

local log = util.logger("panels")
local floor, max, min = math.floor, math.max, math.min

local M = {}

local shown     -- the panels on the screen: { list, by_name, panes, tree, fps }
local off = {}  -- the panels switched off, by name (M.enable)

M.Theme = {
  fg = "bright_white", bg = 234, label = 243, border = "single", border_fg = 245,
  border_bg = 0, title_fg = "bright_white", on = "bright_green", off = 237,
}
M.Square = "\254"               -- ■
local Full, Half, RightHalf, Empty = "\219", "\221", "\222", "\176"     -- █ ▌ ▐ ░
local Tick = "\250"            -- · (a bar's detent: bar_runs's ticks)

local function fail(fmt, ...)
  error("panels: " .. fmt:format(...), 0)
end

---------------------------------------------------------------------------
-- Where the panels go

local function split(parts, at, length, what)
  local n = #parts
  local fixed, weights = 0, 0
  for i, p in ipairs(parts) do
    if type(p) ~= "table" then fail("%s part %d is not a table", what, i) end
    if p.size ~= nil then
      if type(p.size) ~= "number" or p.size % 1 ~= 0 or p.size < 3 then
        fail("%s part %d: size %s is not a whole number from 3", what, i, tostring(p.size))
      end
      fixed = fixed + p.size
    else
      local w = p.weight or 1
      if type(w) ~= "number" or w <= 0 then fail("%s part %d: weight %s is not above 0", what, i, tostring(w)) end
      weights = weights + w
    end
  end
  local rest = length - fixed
  local sizes, given, shares = {}, 0, {}
  for i, p in ipairs(parts) do
    if p.size then sizes[i] = p.size
    else
      local exact = rest * (p.weight or 1) / weights
      sizes[i] = floor(exact)
      shares[#shares + 1] = { i = i, left = exact - sizes[i] }
      given = given + sizes[i]
    end
  end
  table.sort(shares, function(a, b) if a.left ~= b.left then return a.left > b.left end return a.i < b.i end)
  for k = 1, (weights > 0 and rest - given or 0) do sizes[shares[k].i] = sizes[shares[k].i] + 1 end
  local out, total = {}, 0
  for i = 1, n do
    if sizes[i] < 3 then fail("%s part %d: %d cells, too small (3 at least)", what, i, sizes[i]) end
    out[i] = { at, sizes[i] }
    at = at + sizes[i]
    total = total + sizes[i]
  end
  if total ~= length then fail("%s: the parts take %d cells, not %d", what, total, length) end
  return out
end

local function place(node, x, y, w, h, out, path)
  if type(node) ~= "table" then fail("%s is not a table", path) end
  if node.cols or node.rows then
    local across = node.cols ~= nil
    local parts = node.cols or node.rows
    if type(parts) ~= "table" or #parts == 0 then fail("%s: an empty split", path) end
    local spans = split(parts, across and x or y, across and w or h, path)
    for i, p in ipairs(parts) do
      local at, size = spans[i][1], spans[i][2]
      local sub = ("%s.%s[%d]"):format(path, across and "cols" or "rows", i)
      if across then place(p, at, y, size, h, out, sub) else place(p, x, at, w, size, out, sub) end
    end
  else
    out[#out + 1] = { panel = node, x = x, y = y, w = w, h = h }
  end
  return out
end

function M.places(tree, x, y, w, h)
  return place(tree, x, y, w, h, {}, "layout")
end

---------------------------------------------------------------------------
-- Themes (themes.lua): applied before a layout's widgets are made (they
-- take their colours then)

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end
local Plain = {}                -- the defaults, as they were before any theme
local current_theme             -- the theme in use: its own colours for a panel, by name

-- A theme by name (themes.lua; "default": its default) or a table; nil: none
function M.theme(t)
  local themes = require "themes"
  if type(t) == "string" then
    local name = t
    t = themes[name]
    if type(t) == "string" then t = themes[t] end
    if type(t) ~= "table" then fail("no theme %s", name) end
  end
  if t ~= nil and type(t) ~= "table" then fail("a theme is a name or a table, not %s", tostring(t)) end
  local view = require "menuview"
  Plain.panel = Plain.panel or copy(M.Theme)
  Plain.keys = Plain.keys or copy(M.KeyColours)
  Plain.menu = Plain.menu or copy(view.Theme)
  for k in pairs(M.Theme) do M.Theme[k] = nil end
  for k, v in pairs(Plain.panel) do M.Theme[k] = v end
  for k in pairs(M.KeyColours) do M.KeyColours[k] = nil end
  for k, v in pairs(Plain.keys) do M.KeyColours[k] = v end
  for k in pairs(view.Theme) do view.Theme[k] = nil end
  for k, v in pairs(Plain.menu) do view.Theme[k] = v end
  current_theme = t
  if not t then return true end
  local names = {}
  for name in pairs(t.define or {}) do names[#names + 1] = name end
  table.sort(names)                             -- (the same places each time)
  for _, name in ipairs(names) do screen.define(name, t.define[name]) end
  for k, v in pairs(t.panel or {}) do M.Theme[k] = v end
  for k, v in pairs(t.keys or {}) do M.KeyColours[k] = v end
  for k, v in pairs(t.menu or {}) do view.Theme[k] = v end
  return true
end

-- A colour the theme gives a role (its names), or default
function M.colour(role, default)
  local n = current_theme and current_theme.names
  local v = n and n[role]
  if v == nil then return default end
  return v
end

---------------------------------------------------------------------------
-- Widgets. Each has rows, draw(self, s, col, row, width) (s the surface:
-- s:put(col, row, text, fg, bg) in the panel's inside), and if it changes,
-- every (frames) and update(self, s): drawing only what changed.

local Widget = {}
Widget.__index = Widget

local function widget(kind, t)
  t.kind = kind
  return setmetatable(t, Widget)
end

-- fn() safely: its value, or nil and "err" (logged once a widget)
local function call(w, fn, ...)
  local ok, v = pcall(fn, ...)
  if ok then w.failed = nil; return v end
  if not w.failed then log.warn("%s widget: %s", w.kind, tostring(v)) end
  w.failed = true
  return nil, "err"
end

local function fit(s, width, align)
  s = screen.cells(s)
  if #s >= width then return s:sub(1, width) end
  local pad = width - #s
  if align == "right" then return (" "):rep(pad) .. s end
  if align == "centre" or align == "center" then
    local l = floor(pad / 2)
    return (" "):rep(l) .. s .. (" "):rep(pad - l)
  end
  return s .. (" "):rep(pad)
end

local function opt_colour(c, what)
  if c == nil then return nil end
  local ok, n = pcall(screen.colour, c)
  if not ok then fail("%s: %s is not a colour", what, tostring(c)) end
  return n
end

local function every(o, default)
  local e = o.every or default
  if type(e) ~= "number" or e % 1 ~= 0 or e < 1 then fail("every %s is not a whole number of frames", tostring(e)) end
  return e
end

local function check_fn(fn, what)
  if type(fn) ~= "function" then fail("%s: %s is not a function", what, tostring(fn)) end
end

function M.label(text, o)
  o = o or {}
  return widget("label", { rows = 1, text = tostring(text), fg = opt_colour(o.fg, "label"),
                           align = o.align, width = o.width })
end
function Widget.draw_label(w, s, col, row, width)
  s:put(col, row, screen.raw(fit(w.text, width, w.align)), w.fg)
end

function M.gap(rows)
  rows = rows or 1
  if type(rows) ~= "number" or rows % 1 ~= 0 or rows < 1 then fail("gap %s is not a number of rows", tostring(rows)) end
  return widget("gap", { rows = rows })
end
function Widget.draw_gap() end

function M.picture(art, o)
  o = o or {}
  if type(art) == "string" then
    local t, err = screen.picture(art)
    if not t then fail("picture: %s", tostring(err)) end
    art = t
  end
  if type(art) ~= "table" or type(art.rows) ~= "table" or #art.rows == 0 then fail("picture: not a picture (no rows)") end
  if o.colours ~= nil and type(o.colours) ~= "table" then fail("picture: colours is not a table") end
  local map = {}
  for k, v in pairs(o.colours or {}) do
    if type(k) ~= "number" or k % 1 ~= 0 or k < 0 or k > 255 then fail("picture: colours: %s is not a palette place", tostring(k)) end
    map[k] = opt_colour(v, "picture")
  end
  local per = art.colours == 256 and 2 or 1
  local rows, w = {}, 0
  for i, r in ipairs(art.rows) do
    local chars, attrs = type(r) == "table" and r[1], type(r) == "table" and r[2]
    if type(chars) ~= "string" or type(attrs) ~= "string" or #attrs < #chars * per then
      fail("picture: row %d is not { chars, attrs }", i)
    end
    local fg, bg = {}, {}
    for k = 1, #chars do
      if per == 1 then
        local b = attrs:byte(k)
        fg[k], bg[k] = b % 16, floor(b / 16)
      else
        fg[k], bg[k] = attrs:byte(2 * k - 1), attrs:byte(2 * k)
      end
    end
    rows[i] = { chars = chars, fg = fg, bg = bg }
    if #chars > w then w = #chars end
  end
  return widget("picture", { rows = #rows, cells = rows, w = art.w or w, map = map,
                             align = o.align })
end
function Widget.draw_picture(w, s, col, row, width)
  local off = 0
  if w.align == "right" then off = width - w.w
  elseif w.align == "centre" or w.align == "center" then off = floor((width - w.w) / 2) end
  if off < 0 then off = 0 end
  local panel_bg = s.bg or 0
  local out = {}
  for i, r in ipairs(w.cells) do
    local n = math.min(#r.chars, width - off)
    if n > 0 then
      local attrs = {}
      for k = 1, n do
        local f, b = r.fg[k], r.bg[k]
        f = w.map[f] or f
        if b == 0 then b = panel_bg else b = w.map[b] or b end
        attrs[2 * k - 1], attrs[2 * k] = string.char(f), string.char(b)
      end
      out[i] = { r.chars:sub(1, n), table.concat(attrs) }
    else
      out[i] = { "", "" }
    end
  end
  screen.blit(s.pane, s.ox + col + off, s.oy + row, { colours = 256, rows = out })
end

local function format_value(o, v)
  if v == nil then return "" end
  local f = o.format
  if type(f) == "function" then return tostring(f(v)) end
  if type(f) == "string" then
    local ok, s = pcall(string.format, f, v)
    return ok and s or tostring(v)
  end
  return tostring(v)
end

local function colour_of(list, v, default)
  if list and type(v) == "number" then
    for _, c in ipairs(list) do
      if v <= c[1] then return c[2] end
    end
    return list[#list][2]
  end
  return default
end

local function colour_list(list, what)
  if list == nil then return nil end
  if type(list) ~= "table" or #list == 0 then fail("%s: colours is not a list", what) end
  local out = {}
  for i, c in ipairs(list) do
    if type(c) ~= "table" or type(c[1]) ~= "number" then fail("%s: colours %d is not { up to, colour }", what, i) end
    out[i] = { c[1], opt_colour(c[2], what) }
  end
  return out
end

function M.value(label, fn, o)
  o = o or {}
  check_fn(fn, "value " .. tostring(label))
  return widget("value", { rows = 1, label = tostring(label), fn = fn, format = o.format,
                           colours = colour_list(o.colours, "value"), fg = opt_colour(o.fg, "value"),
                           label_width = o.label_width, width = o.width, every = every(o, 5) })
end
function Widget.draw_value(w, s, col, row, width)
  local lw = w.label_width or (#screen.cells(w.label) + 1)
  s:put(col, row, screen.raw(fit(w.label, min(lw, width))), s.label)
  w.at, w.vw = col + lw, max(0, width - lw)
  w.shown = nil
  Widget.update_value(w, s)
end
function Widget.update_value(w, s)
  if w.vw == nil then return end
  local v, err = call(w, w.fn)
  local text = err or format_value(w, v)
  local fg = err and "bright_red" or colour_of(w.colours, v, w.fg)
  if text == w.shown and fg == w.shown_fg then return end
  w.shown, w.shown_fg = text, fg
  if w.vw > 0 then s:put(w.at, w.row, screen.raw(fit(text, w.vw)), fg) end
end

-- lit: fn's value (a bool), or a count's change held for hold frames
local function lit(w, st, v, frames)
  if type(v) == "number" then
    if st.count ~= nil and v ~= st.count then st.left = w.hold end
    st.count = v
    st.left = max(0, (st.left or 0) - frames)
    return st.left > 0 or (frames == 0 and st.lit) or false
  end
  return v and true or false
end

local function indicator_opts(w, o, what)
  w.on, w.off = opt_colour(o.on, what), opt_colour(o.off, what)
  w.hold = o.hold or 6
  if type(w.hold) ~= "number" or w.hold < 1 then fail("%s: hold %s is not a number of frames", what, tostring(w.hold)) end
  w.every = every(o, 1)
end

function M.indicators(items, o)
  o = o or {}
  if type(items) ~= "table" or #items == 0 then fail("indicators: items is not a list") end
  for i, it in ipairs(items) do
    if type(it) ~= "table" then fail("indicators: item %d is not { label, fn }", i) end
    check_fn(it[2], "indicators " .. tostring(it[1]))
  end
  local columns = o.columns or #items
  local w = widget("indicators", { items = items, columns = columns, cell = o.width,
                                   heading = o.heading, rows = math.ceil(#items / columns), state = {} })
  indicator_opts(w, o, "indicators")
  return w
end
function Widget.draw_indicators(w, s, col, row, width)
  local cell = w.cell
  if not cell then
    cell = 0
    for _, it in ipairs(w.items) do cell = max(cell, #screen.cells(it[1]) + 2) end
  end
  -- the squares in a column lined up: after its longest label
  local longest = {}
  for i, it in ipairs(w.items) do
    local k = (i - 1) % w.columns
    longest[k] = max(longest[k] or 0, #screen.cells(it[1]))
  end
  w.where, w.s = {}, s
  for i, it in ipairs(w.items) do
    local k = (i - 1) % w.columns
    local r = row + floor((i - 1) / w.columns)
    local c = col + k * cell
    local at = min(c + longest[k], col + width - 1)
    if at > c then
      local text = screen.cells(it[1]):sub(1, at - c)
      s:put(c, r, screen.raw(text), s.label)
      w.where[i] = { at, r }
    end
  end
  if w.heading then
    local hc = col + min(#w.items, w.columns) * cell
    if hc < col + width then s:put(hc, row, screen.raw(fit(w.heading, col + width - hc)), s.label) end
  end
  for _, st in pairs(w.state) do st.shown = nil end
  Widget.update_indicators(w, s, 0)
end
function Widget.update_indicators(w, s, frames)
  if not w.where then return end
  for i, it in ipairs(w.items) do
    local st = w.state[i] or {}
    w.state[i] = st
    local v, err = call(w, it[2])
    local on = not err and lit(w, st, v, frames or 1)
    st.lit = on
    local fg = err and "bright_red" or on and (w.on or s.on) or (w.off or s.off)
    if w.where[i] and fg ~= st.shown then
      st.shown = fg
      s:put(w.where[i][1], w.where[i][2], screen.raw(M.Square), fg)
    end
  end
end

local Names = "123456789ABCDEFG"

function M.channels(fn, o)
  o = o or {}
  check_fn(fn, "channels")
  local w = widget("channels", { fn = fn, rows = 2, heading = o.heading, state = {} })
  indicator_opts(w, o, "channels")
  return w
end
function Widget.draw_channels(w, s, col, row, width)
  local n = min(16, width)
  s:put(col, row, Names:sub(1, n), s.label)
  w.at, w.row2, w.n = col, row + 1, n
  local heading = w.heading
  if type(heading) == "string" then heading = { heading } end
  if heading and col + 17 < col + width then
    for i, line in ipairs(heading) do
      if i <= 2 then s:put(col + 17, row + i - 1, screen.raw(fit(line, width - 17)), s.label) end
    end
  end
  for _, st in pairs(w.state) do st.shown = nil end
  Widget.update_channels(w, s, 0)
end
function Widget.update_channels(w, s, frames)
  if not w.n then return end
  for ch = 1, w.n do
    local st = w.state[ch] or {}
    w.state[ch] = st
    local v, err = call(w, w.fn, ch)
    local on = not err and lit(w, st, v, frames or 1)
    st.lit = on
    local fg = err and "bright_red" or on and (w.on or s.on) or (w.off or s.off)
    if fg ~= st.shown then
      st.shown = fg
      s:put(w.at + ch - 1, w.row2, screen.raw(M.Square), fg)
    end
  end
end

M.VuColours = { { 0.6, "green" }, { 0.85, "yellow" }, { 1, "bright_red" } }
M.VuDim = { 22, 58, 52 }        -- (xterm: dark green, olive, dark red)

function M.vu(label, fn, o)
  o = o or {}
  check_fn(fn, "vu " .. tostring(label))
  local colours = colour_list(o.colours or M.VuColours, "vu")
  local dim = {}
  for i = 1, #colours do dim[i] = opt_colour((o.dim or M.VuDim)[i] or 237, "vu") end
  local function opt(k, default, least)
    local v = o[k] == nil and default or o[k]
    if type(v) ~= "number" or v < least then fail("vu: %s %s is not a number from %s", k, tostring(v), least) end
    return v
  end
  local range = opt("range", 48, 1)
  return widget("vu", { rows = 1, label = tostring(label), fn = fn, range = range,
                        colours = colours, dim = dim, attack = opt("attack", 0, 0),
                        release = opt("release", 20, 0.1), hold = opt("hold", 1000, 0),
                        peak_release = opt("peak_release", o.release or 20, 0.1),
                        every = every(o, 1), db = -range, peak_db = -range, held = 0 })
end

-- A source for a VU meter: the output's channel (1 left, 2 right), its
-- loudest sample since the meter last looked (md_out_peak, read with reset)
function M.output(channel)
  local native = require "native"
  return function() return max(0, native.md_out_peak(channel, 1)) end
end
function Widget.draw_vu(w, s, col, row, width)
  local l = screen.cells(w.label)
  s:put(col, row, screen.raw(l), s.label)
  w.at, w.row, w.width = col + #l, row, max(0, width - #l)
  w.shown = nil
  Widget.update_vu(w, s, 0)
end
-- dB as cells of the meter (0-width, in halves)
local function cells_of(w, db)
  local f = max(0, min(1, (db + w.range) / w.range))
  return floor(f * w.width * 2 + 0.5) / 2
end
-- The meter's dynamics, in dB and seconds (frames at the screen's rate):
-- a rise followed at once (attack 0) or over attack ms (a time constant),
-- a fall of release dB a second; the peak held hold ms, then falling
-- peak_release dB a second
function Widget.update_vu(w, s, frames)
  if not w.width or w.width == 0 then return end
  frames = frames or 1
  local dt = frames / (shown and shown.fps or 30)
  local v, err = call(w, w.fn)
  local floor_db = -w.range
  local now = (not err and type(v) == "number" and v > 0) and max(floor_db, 20 * math.log10(v)) or floor_db
  if dt > 0 then
    if now > w.db then
      w.db = w.attack > 0 and w.db + (now - w.db) * (1 - math.exp(-dt * 1000 / w.attack)) or now
    else
      w.db = max(now, w.db - w.release * dt)
    end
    if now >= w.peak_db then w.peak_db, w.held = now, w.hold / 1000
    else
      w.held = w.held - dt
      if w.held < 0 then          -- (falling only for the time past the hold)
        w.peak_db = max(w.db, w.peak_db - w.peak_release * min(dt, -w.held))
      end
    end
  end
  w.level, w.peak = cells_of(w, w.db), cells_of(w, max(w.db, w.peak_db))
  local key = w.level * 4096 + w.peak
  if key == w.shown then return end
  w.shown = key
  local runs, last, text = {}, nil, {}
  local peak = math.ceil(w.peak) - 1
  for i = 0, w.width - 1 do
    local seg = 1
    while seg < #w.colours and (i + 0.5) / w.width > w.colours[seg][1] do seg = seg + 1 end
    local ch, fg
    if i + 1 <= w.level then ch, fg = Full, w.colours[seg][2]
    elseif i + 0.5 <= w.level then ch, fg = Half, w.colours[seg][2]
    elseif i == peak and w.peak > 0 then ch, fg = Full, w.colours[seg][2]
    else ch, fg = Full, w.dim[seg] end
    if fg ~= last and #text > 0 then
      runs[#runs + 1] = screen.raw(table.concat(text)); runs[#runs + 1] = last
      text = {}
    end
    text[#text + 1], last = ch, fg
  end
  if #text > 0 then runs[#runs + 1] = screen.raw(table.concat(text)); runs[#runs + 1] = last end
  s:put(w.at, w.row, runs)
end

-- A bar's runs: width cells, full (in halves) from from (default 0: the
-- left end; a signed value's bar grows from its 0 mark) to fraction, text
-- over its middle (in the bar's colours swapped where it is full); its
-- empty cells in empty_fg (default fg). ticks: the number of values the
-- bar has (a few steps): an empty cell where one of them ends the fill is
-- a detent mark, where they are at least 2 cells apart
local function clamp01(x)
  if type(x) ~= "number" or x ~= x then return 0 end
  return max(0, min(1, x))
end
function M.bar_runs(width, fraction, text, fg, bg, from, empty_fg, ticks)
  local a, b = clamp01(from or 0), clamp01(fraction)
  local tick
  if ticks and ticks > 2 and width / (ticks - 1) >= 2 then
    tick = {}
    for k = 1, ticks - 2 do
      tick[math.ceil(k / (ticks - 1) * width) - 1] = true
    end
  end
  if a > b then a, b = b, a end
  local h0, h1 = floor(a * width * 2 + 0.5), floor(b * width * 2 + 0.5)
  text = screen.cells(text or "")
  if #text > width then text = "" end
  local t0 = floor((width - #text) / 2)
  local runs, cur, attr = {}, {}, nil
  local function emit(ch, f, b)
    local a = f + 256 * b
    if attr ~= nil and a ~= attr then
      runs[#runs + 1] = screen.raw(table.concat(cur)); runs[#runs + 1] = { attr % 256, floor(attr / 256) }
      cur = {}
    end
    cur[#cur + 1], attr = ch, a
  end
  for i = 0, width - 1 do
    local left = 2 * i >= h0 and 2 * i < h1
    local right = 2 * i + 1 >= h0 and 2 * i + 1 < h1
    local full = left and right
    local k = i - t0
    if k >= 0 and k < #text then
      if full then emit(text:sub(k + 1, k + 1), bg, fg)
      else emit(text:sub(k + 1, k + 1), fg, bg) end
    elseif full then emit(Full, fg, bg)
    elseif left then emit(Half, fg, bg)
    elseif right then emit(RightHalf, fg, bg)
    elseif tick and tick[i] then emit(Tick, empty_fg or fg, bg)
    else emit(Empty, empty_fg or fg, bg) end
  end
  if #cur > 0 then runs[#runs + 1] = screen.raw(table.concat(cur)); runs[#runs + 1] = { attr % 256, floor(attr / 256) } end
  return runs
end

function M.bar(label, fn, o)
  o = o or {}
  check_fn(fn, "bar " .. tostring(label))
  local lo, hi = o.min or 0, o.max or 1
  if type(lo) ~= "number" or type(hi) ~= "number" or hi <= lo then fail("bar %s: min and max", tostring(label)) end
  return widget("bar", { rows = o.inline and 1 or 2, inline = o.inline, label = tostring(label), fn = fn,
                         lo = lo, hi = hi, format = o.format, fg = opt_colour(o.fg, "bar"),
                         every = every(o, 2) })
end
function Widget.draw_bar(w, s, col, row, width)
  local l = screen.cells(w.label)
  if w.inline then
    s:put(col, row, screen.raw(l), s.label)
    w.at, w.row, w.width = col + #l + 1, row, max(0, width - #l - 1)
  else
    s:put(col, row, screen.raw(fit(l, width)), s.label)
    w.at, w.row, w.width = col, row + 1, width
  end
  w.shown = nil
  Widget.update_bar(w, s)
end
function Widget.update_bar(w, s)
  if not w.width or w.width < 3 then return end
  local v, err = call(w, w.fn)
  local f = type(v) == "number" and (v - w.lo) / (w.hi - w.lo) or 0
  local text = err or (w.format and format_value(w, v)) or ("%d%%"):format(floor(f * 100 + 0.5))
  local key = text .. "/" .. floor(f * (w.width - 2) * 2 + 0.5)
  if key == w.shown then return end
  w.shown = key
  local fg = w.fg or s.fg
  local runs = M.bar_runs(w.width - 2, f, text, fg, s.bg)
  table.insert(runs, 1, "[")
  table.insert(runs, 2, s.label)
  runs[#runs + 1] = "]"
  runs[#runs + 1] = s.label
  s:put(w.at, w.row, runs)
end

-- A keyboard. Its keys' notes, from a source: fn(state, level) given two
-- uint8_t[128], zeroed, to fill (as md_tg_notes: state 3 the key down, 2
-- held by a pedal, 1 sounding after its key came up; level 0-255)
local IsBlack = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }

M.KeyColours = {
  white = 251, black = 238, gap = nil,              -- (gap: the panel's background)
  down = "bright_green", black_down = 34, held = 39, black_held = 25,
  release = { { 60, 94 }, { 100, 130 }, { 140, 172 }, { 255, 214 } },     -- (a note held: 150-180)
}

-- A keys widget's source: the notes of the TGs in the list tgs (or a
-- function giving it), or those on MIDI channel channel (1-16, and those
-- in omni), or else every TG that plays
function M.notes(o)
  o = o or {}
  local native, synth = require "native", require "synth"
  local Omni = require("channels").Omni
  local tgs, ch = o.tgs, o.channel
  return function(state, level)
    local list = type(tgs) == "function" and tgs() or tgs
    if list then
      for _, tg in ipairs(list) do native.md_tg_notes(tg, state, level) end
    else
      for tg = 1, synth.tg_count() do
        local c = ch and synth.channel(tg)
        if not ch or c == ch or c == Omni then native.md_tg_notes(tg, state, level) end
      end
    end
  end
end

function M.keys(o)
  o = o or {}
  local first, last = o.first or 21, o.last or 108
  if type(first) ~= "number" or type(last) ~= "number" or first < 0 or last > 127 or first > last then
    fail("keys: first %s and last %s are not notes 0-127, first to last", tostring(first), tostring(last))
  end
  local rows = o.rows or 2
  if type(rows) ~= "number" or rows % 1 ~= 0 or rows < 1 or rows > 8 then fail("keys: rows %s is not 1 to 8", tostring(rows)) end
  local source = o.source or M.notes(o)
  check_fn(source, "keys")
  local c = {}
  for _, k in ipairs({ "white", "black", "gap", "down", "black_down", "held", "black_held" }) do
    local v = o[k]
    if v == nil then v = M.KeyColours[k] end
    c[k] = opt_colour(v, "keys")
  end
  return widget("keys", { rows = rows, first = first, last = last, source = source, c = c,
                          release = colour_list(o.release or M.KeyColours.release, "keys"),
                          every = every(o, 1), state = ffi.new("uint8_t[128]"),
                          level = ffi.new("uint8_t[128]") })
end

-- Where each key goes: w.cells[note] = { { col, row, text }, ... }. In 2
-- rows or more, if each white key can have 2 columns: as a piano, the
-- white keys side by side in the lowest row, the black keys over their
-- gaps in the rows above; else in one row, a key (or more) a column. A key's last column is a
-- half block, the gap after it
function Widget.draw_keys(w, s, col, row, width)
  local cells = {}
  local function add(n, c, r, text)
    cells[n] = cells[n] or {}
    table.insert(cells[n], { c, r, screen.raw(text) })
  end
  local whites = 0
  for n = w.first, w.last do if not IsBlack[n % 12] then whites = whites + 1 end end
  local ww = whites > 0 and floor(width / whites) or 0
  if w.rows >= 2 and ww >= 2 then
    local x0 = col + floor((width - whites * ww) / 2)
    local owner, last_of = {}, {}     -- the upper row's cells: whose; a white key's last
    local j = 0
    for n = w.first, w.last do
      if not IsBlack[n % 12] then
        for k = 0, ww - 1 do owner[x0 + j * ww + k] = n end
        last_of[x0 + j * ww + ww - 1] = true
        add(n, x0 + j * ww, row + w.rows - 1, Full:rep(ww - 1) .. Half)
        j = j + 1
      end
    end
    local bw = ww - 1
    j = 0
    for n = w.first, w.last do
      if IsBlack[n % 12] then         -- over the gap before white key j
        local at = x0 + j * ww - floor(bw / 2)
        for k = at, at + bw - 1 do if k >= col and k < col + width then owner[k] = n end end
      else j = j + 1 end
    end
    local k = x0
    while k < x0 + whites * ww do
      local n, text = owner[k], {}
      while owner[k] == n and k < x0 + whites * ww do
        text[#text + 1] = (last_of[k] and not IsBlack[n % 12]) and Half or Full
        k = k + 1
      end
      for r = row, row + w.rows - 2 do add(n, k - #text, r, table.concat(text)) end
    end
  else
    local count = w.last - w.first + 1
    local kw = max(1, floor(width / count))
    local fits = min(count, floor(width / kw))
    local n0 = w.first + floor((count - fits) / 2)
    local x0 = col + floor((width - fits * kw) / 2)
    for i = 0, fits - 1 do
      add(n0 + i, x0 + i * kw, row, kw >= 2 and Full:rep(kw - 1) .. Half or Full)
    end
  end
  w.cells, w.shown = cells, {}
  Widget.update_keys(w, s)
end
function Widget.update_keys(w, s)
  if not w.cells then return end
  ffi.fill(w.state, 128)
  ffi.fill(w.level, 128)
  local _, err = call(w, w.source, w.state, w.level)
  local c, gap = w.c, w.c.gap or s.bg
  for n = w.first, w.last do
    local where = w.cells[n]
    if where then
      local st, black = err and 0 or w.state[n], IsBlack[n % 12]
      local fg
      if st == 3 then fg = black and c.black_down or c.down
      elseif st == 2 then fg = black and c.black_held or c.held
      elseif st == 1 then fg = colour_of(w.release, w.level[n])
      else fg = black and c.black or c.white end
      if fg ~= w.shown[n] then
        w.shown[n] = fg
        for _, p in ipairs(where) do s:put(p[1], p[2], p[3], fg, gap) end
      end
    end
  end
end

function M.row(...)
  local list = { ... }
  if #list == 0 then fail("row: no widgets") end
  local rows = 1
  for i, w in ipairs(list) do
    if getmetatable(w) ~= Widget or w.kind == "log" then fail("row: part %d is not a widget", i) end
    rows = max(rows, w.rows)
  end
  return widget("row", { rows = rows, parts = list })
end
function Widget.draw_row(w, s, col, row, width)
  local fixed, free = 0, 0
  for _, p in ipairs(w.parts) do
    if p.width then fixed = fixed + p.width else free = free + 1 end
  end
  local share = free > 0 and floor(max(0, width - fixed) / free) or 0
  local c = col
  for _, p in ipairs(w.parts) do
    local pw = min(p.width or share, col + width - c)
    if pw > 0 then p.row = row; Widget.draw(p, s, c, row, pw) end
    c = c + (p.width or share)
  end
end

function M.log(o)
  o = o or {}
  return widget("log", { rows = 0, heading = o.heading, level = o.level or "none",
                         source = o.source, wrap = o.wrap })
end

-- The screen's Lua console (screenconsole.lua): a log with an input row
-- under it (a pane of its own)
function M.console(o)
  local w = M.log(o)
  w.input = true
  return w
end

-- The menus as an outline (menuview.lua): the rows left. Redrawn at the
-- next frame after the menus write the display (the menu.shown hook), and
-- every frames (default 10) for values changed from elsewhere (MIDI)
function M.menu(o)
  o = o or {}
  local ok, st = pcall(require("menuview").style, o)
  if not ok then fail("menu: %s", tostring(st)) end
  return widget("menu", { rows = 1, fill = true, every = 1, often = every(o, 10), style = st })
end
function Widget.draw_menu(w, s, col, row, width)
  w.at, w.width, w.cache, w.state, w.seen = col, width, {}, w.state or {}, nil
  Widget.update_menu(w, s, 0)
end
function Widget.update_menu(w, s, frames)
  if not w.width or w.width < 4 then return end
  w.since_draw = (w.since_draw or 0) + frames
  local view = require "menuview"
  if w.seen == view.writes and w.since_draw < w.often then return end
  w.seen, w.since_draw = view.writes, 0
  local rows, err = call(w, view.rows, w.width, w.height, w.style, w.state)
  if err then return end
  for r = 1, w.height do
    local x = rows[r]
    if x and w.cache[r] ~= x.key then
      s:put(w.at, w.row + r - 1, x.runs)
      w.cache[r] = x.key
    end
  end
end

function Widget.draw(w, s, col, row, width)
  w.row = row
  Widget["draw_" .. w.kind](w, s, col, row, width)
end

local function changes(w)
  if w.kind == "row" then
    for _, p in ipairs(w.parts) do if changes(p) then return true end end
    return false
  end
  return Widget["update_" .. w.kind] ~= nil
end

---------------------------------------------------------------------------
-- Panels

local Panel = {}
Panel.__index = Panel

function Panel:print(text, fg)
  if self.disabled then return end
  if not self.log_pane then fail("panel %s has no log", self.name or "?") end
  self.log_pane:print(text, fg)
end

local building, task, frame = false, nil, 0

-- A surface: a pane, the panel's inside at (ox, oy) in it
local Surface = {}
Surface.__index = Surface
function Surface:put(col, row, text, fg, bg)
  return self.pane:put(self.ox + col, self.oy + row, text, fg or self.fg, bg or self.bg)
end

local function make(p, x, y, w, h, i)
  local spec = p.panel
  local own = current_theme and current_theme.panels and spec.name and current_theme.panels[spec.name] or {}
  local function c(name)
    local v = spec[name]
    if v == nil then v = own[name] end
    if v == nil and (name == "border_fg" or name == "title_fg") then v = own.accent or M.Theme.accent end
    if v == nil then v = M.Theme[name] end
    return opt_colour(v, "panel " .. (spec.name or i))
  end
  local panel = setmetatable({ name = spec.name, spec = spec, x = x, y = y, w = w, h = h,
                               fg = c("fg"), bg = c("bg"), label = c("label"), on = c("on"),
                               off = c("off"), border_fg = c("border_fg"), border_bg = c("border_bg"),
                               title_fg = c("title_fg") }, Panel)
  local pad = spec.pad or 1
  if type(pad) ~= "number" or pad % 1 ~= 0 or pad < 0 then fail("panel %s: pad %s", spec.name or i, tostring(pad)) end
  local ix, iy, iw, ih = x + 1, y + 1, w - 2, h - 2
  panel.ix, panel.iy, panel.iw, panel.ih, panel.pad = ix, iy, iw, ih, pad
  if spec.name and off[spec.name] then          -- (its frame and title, blank inside)
    panel.placed, panel.top, panel.disabled = {}, 0, true
    return panel, {}
  end
  local widgets = spec.widgets or {}
  if type(widgets) ~= "table" then fail("panel %s: widgets is not a list", spec.name or i) end
  local row, dynamic, logw = 0, false, nil
  panel.placed = {}
  for k, wd in ipairs(widgets) do
    if getmetatable(wd) ~= Widget then fail("panel %s: widget %d is not a widget", spec.name or i, k) end
    if logw then fail("panel %s: the log is its last widget", spec.name or i) end
    if wd.fill then             -- (the menu: the rows left)
      if widgets[k + 1] then fail("panel %s: the %s is its last widget", spec.name or i, wd.kind) end
      wd.rows = max(1, ih - row)
      wd.height = wd.rows
    end
    if wd.kind == "log" then
      logw = wd
      if wd.heading then panel.placed[#panel.placed + 1] = { w = M.label(wd.heading), row = row }; row = row + 1 end
    else
      if row + wd.rows <= ih then
        panel.placed[#panel.placed + 1] = { w = wd, row = row }
        dynamic = dynamic or changes(wd)
      end
      row = row + wd.rows
    end
  end
  panel.top = min(row, ih)                         -- the rows the widgets take
  local panes = {}
  if dynamic then
    panes[#panes + 1] = { name = spec.name and (spec.name .. ".widgets"), kind = "text",
                          x = ix, y = iy, w = iw, h = logw and panel.top or ih,
                          fg = panel.fg, bg = panel.bg }
  end
  if logw then
    local input = logw.input and 1 or 0
    if ih - panel.top - input < 1 then fail("panel %s: no rows left for its log", spec.name or i) end
    panes[#panes + 1] = { name = spec.name and (spec.name .. ".log"), kind = "log",
                          x = ix + pad, y = iy + panel.top, w = max(1, iw - 2 * pad),
                          h = ih - panel.top - input, fg = panel.fg, bg = panel.bg, level = logw.level,
                          source = logw.source, wrap = logw.wrap }
    if logw.input then
      panes[#panes + 1] = { name = spec.name and (spec.name .. ".input"), kind = "text",
                            x = ix + pad, y = iy + ih - 1, w = max(1, iw - 2 * pad), h = 1,
                            fg = panel.fg, bg = panel.bg }
      panel.input_first = true  -- (the last pane: the input row)
    end
  end
  return panel, panes
end

-- Frames, titles and (on a panel with no text pane) the widgets, on the
-- background
local function draw_background()
  for _, panel in ipairs(shown.list) do
    local s = panel.spec
    screen.box(panel.x, panel.y, panel.w, panel.h,
               { style = s.border or M.Theme.border, fg = panel.border_fg, bg = panel.border_bg,
                 join = false })
  end
  for _, panel in ipairs(shown.list) do
    local s = panel.spec
    local blank = (" "):rep(panel.iw)
    for r = 0, panel.ih - 1 do screen.text(panel.ix, panel.iy + r, blank, panel.fg, panel.bg) end
    if s.title then
      screen.box(panel.x, panel.y, panel.w, panel.h,
                 { style = "none", title = panel.disabled and (s.title .. " (off)") or s.title, align = s.align or "centre",
                   title_fg = panel.title_fg, bg = panel.border_bg })
    end
    if not panel.text_pane then
      local sf = setmetatable({ pane = screen.background, ox = panel.ix + panel.pad, oy = panel.iy,
                                fg = panel.fg, bg = panel.bg, label = panel.label, on = panel.on,
                                off = panel.off }, Surface)
      for _, pl in ipairs(panel.placed) do Widget.draw(pl.w, sf, 0, pl.row, panel.iw - 2 * panel.pad) end
    end
  end
end

local function on_layout(panes)
  if building then return end
  if not shown then return end
  if panes ~= shown.panes then M.stop(); shown = nil; return end
  draw_background()
end

local function draw_panes()
  for _, panel in ipairs(shown.list) do
    if panel.text_pane then
      local sf = panel.surface
      for _, pl in ipairs(panel.placed) do Widget.draw(pl.w, sf, 0, pl.row, panel.iw - 2 * panel.pad) end
    end
  end
end

function M.show(tree)
  local cols = screen.size()
  if cols == 0 then return nil, "panels: no screen" end
  local ax, ay, aw, ah = screen.area()
  local ok, list, panes = pcall(function()
    local list, panes, by_name = {}, {}, {}
    for i, p in ipairs(M.places(tree, ax, ay, aw, ah)) do
      local panel, own = make(p, p.x, p.y, p.w, p.h, i)
      if panel.name then
        if by_name[panel.name] then fail("two panels named %s", panel.name) end
        by_name[panel.name] = panel
      end
      for k, pane in ipairs(own) do
        panes[#panes + 1] = pane
        if panel.input_first and k == #own then panel.input_index = #panes
        elseif pane.kind == "text" then panel.text_index = #panes else panel.log_index = #panes end
      end
      list[i] = panel
    end
    return list, panes
  end)
  if not ok then return nil, list end
  if #panes > screen.MaxPanes then
    return nil, ("panels: %d panes (a text pane for each panel whose widgets change, and one for each log), %d at most")
                :format(#panes, screen.MaxPanes)
  end
  M.stop()
  shown = nil
  hooks.on("screen.layout", on_layout, { name = "panels" })      -- (again: a script's may have gone)
  building = true
  local done, err = screen.layout(panes)
  building = false
  if not done then return nil, err end
  local by_name = {}
  for _, panel in ipairs(list) do
    if panel.text_index then
      panel.text_pane = screen.pane(panel.text_index)
      panel.surface = setmetatable({ pane = panel.text_pane, ox = panel.pad, oy = 0, fg = panel.fg,
                                     bg = panel.bg, label = panel.label, on = panel.on,
                                     off = panel.off }, Surface)
    end
    if panel.log_index then panel.log_pane = screen.pane(panel.log_index) end
    if panel.input_index then panel.input_pane = screen.pane(panel.input_index) end
    if panel.name then by_name[panel.name] = panel end
  end
  local fps = config.current and config.current.screen and config.current.screen.fps or 30
  shown = { list = list, by_name = by_name, panes = screen.panes, tree = tree, fps = fps }
  draw_background()
  draw_panes()
  local views = 0               -- (the keys work the menus as a view shows them: menukeys.lua)
  for _, panel in ipairs(list) do
    for _, pl in ipairs(panel.placed) do if pl.w.kind == "menu" then views = views + 1 end end
  end
  if views > 0 then require("menuview").views = views end
  for _, panel in ipairs(list) do         -- (the first console's: screenconsole.lua)
    if panel.input_pane then require("screenconsole").attach(panel) break end
  end
  frame = 0
  task = sched.every(1000 / fps, function() M.update(1) end)
  return true
end

-- The margins changed: the panels shown laid out again within them
screen.on_area = function()
  if not shown then return false end
  local ok, err = M.show(shown.tree)
  if not ok then log.warn("%s (the margins changed)", tostring(err)) end
  return ok
end

-- A panel switched on or off, by name (on: true or false): off, its frame
-- and title ("(off)") stay, its inside is blank, and it has no panes and no
-- widgets: nothing of it is drawn or updated, and its log's prints are
-- dropped. The screen is laid out again at once if a layout is shown (the
-- log panes take the log's lines again; lines printed to a panel's log and
-- text a script put in a pane go). It
-- holds for every layout after, until switched back. true, or nil and why
function M.enable(name, on)
  if type(name) ~= "string" then return nil, "panels: a panel's name is a string" end
  if on == nil then on = true end
  local was = not off[name]
  off[name] = (not on) or nil
  if was == (on and true or false) or not shown then return true end
  local tree = shown.tree
  return M.show(tree)
end
function M.disable(name) return M.enable(name, false) end
-- true unless the panel is switched off (also a name no layout has)
function M.enabled(name) return not off[name] end
-- The names switched off, sorted
function M.disabled()
  local list = {}
  for n in pairs(off) do list[#list + 1] = n end
  table.sort(list)
  return list
end

function M.stop()
  if task then task:cancel(); task = nil end
  local sc = package.loaded.screenconsole
  if sc then sc.attach(nil) end
  local view = package.loaded.menuview
  if view then view.views = 0 end
end

function M.get(name)
  return shown and shown.by_name[name]
end

local function update(w, s, frames)
  if w.kind == "row" then
    for _, p in ipairs(w.parts) do update(p, s, frames) end
    return
  end
  local u = Widget["update_" .. w.kind]
  if not u then return end
  w.since = (w.since or 0) + frames
  if w.since >= w.every then
    u(w, s, w.since)
    w.since = 0
  end
end

function M.update(frames)
  if not shown then return end
  frames = frames or 1
  frame = frame + frames
  for _, panel in ipairs(shown.list) do
    local sf = panel.surface
    if sf then
      for _, pl in ipairs(panel.placed) do update(pl.w, sf, frames) end
    end
  end
end

return M
