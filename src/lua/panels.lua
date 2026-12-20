-- panels.lua: the HDMI screen as framed panels of widgets (notes/hdmi-menu.md §7, §10a).
--
-- A layout is a tree: a panel, or a split of the screen into columns or
-- rows, each part of a fixed size or a share (weight) of what is left. The
-- tree fills the screen within its margins (screen.area()) whatever its
-- size, each panel in its own whole frame (no line shared, nothing
-- overlapping), and is laid out again when the margins change. A panel's
-- widgets are laid out down it, within whatever size it is given; a log
-- (if any) takes the rows left over.
--
--   panels.show(tree)       the screen laid out as tree: true, or nil and
--                           why (the screen and the panels as they were).
--                           The panels belong to the script that shows
--                           them: when it goes, so do they, and the
--                           setting's layout (screen.panes) comes back
--   panels.stop()           the panels forgotten: no longer updated or laid
--                           out again (what they drew stays until the next
--                           layout)
--   panels.get(name)        a panel shown, or nil: panel:print(text, fg)
--                           into its log; panel.fg, bg, label, on, off,
--                           error its colours
--   panels.enabled(name)    false if the panel is switched off
--   panels.set_enabled(name, on)   a panel switched off (on false) or on
--                           again: off, its frame and title "(off)" stay,
--                           its inside is blank, and nothing of it is drawn
--                           or updated (no panes, no widgets; prints to it
--                           dropped). The screen is laid out again at once
--                           (lines printed to a panel's log go). It holds
--                           for later layouts too, until switched back or
--                           the script that switched it off goes. true, or
--                           nil and why
--   panels.update(frames)   the widgets' work for this many frames (a task
--                           at the screen's frame rate, screen.fps, runs
--                           it; tests call it)
--   panels.places(tree, x, y, w, h)   where each panel goes: a list of
--                           { panel, x, y, w, h } (the frame's outside)
--   panels.theme()          the colour theme's name (nil: none)
--   panels.set_theme(name)  a colour theme (themes.lua) by name ("default":
--                           its default; nil: none). A layout shown is
--                           drawn again in it. It belongs to the script
--                           that sets it, and goes with it (the palette
--                           places of its colours given back). true, or nil
--                           and why: a theme not known or not valid leaves
--                           the one before; one whose colours cannot all be
--                           defined (the palette full) leaves none
--   panels.role(role, default)   the colour the theme gives a role (its
--                           names: a layout's own, "title" say), else
--                           default
--
-- The tree:
--   { cols = { part, ... } }, { rows = { part, ... } }   a split; each part a
--           split or a panel, with size = cells (its frame's outside) or
--           weight = a share of the rest (default 1)
--   a panel { name, title, align ("left", "centre" (default), "right"),
--           widgets = { widget, ... }, pad (columns inside the frame,
--           default 1), and its colours: fg, bg (its text, its fill),
--           label (the labels'), on, off (lit and unlit squares), error
--           (a source's "err"), border ("single", "double"), border_fg,
--           border_bg, title_fg }
--
-- Colours by name or number, as screen.lua's. One a panel or widget does
-- not give comes from the theme, else from these defaults (a script may
-- change them): panels.Theme (every panel's, as above; accent, if set,
-- both the frame's and the title's), panels.KeyColours (the keys'),
-- panels.VuColours ({ colours, dim }: the meters'), menuview.Theme (the
-- menu's). They are looked up as a layout is shown.
--
-- Widgets (each draws only when what it shows changes; fn is a function,
-- called at the widget's rate, every = frames; one that fails shows "err"
-- in the error colour, and is reported once: the menu's Problems):
--   panels.label(text, { fg, align })        a row of text
--   panels.gap(rows)                         blank rows (default 1)
--   panels.picture(art, { align, colours })  a picture (screen.picture's
--           table, or its path), as many rows as it has, cut at the
--           panel's width; align "left" (default), "centre" or "right".
--           Its black background is the panel's; colours maps its palette
--           places to others (fg and bg), e.g. { [15] = 208, [7] = 130 }
--           to tint a white picture with a theme's colours
--   panels.value(label, fn, { width, label_width, fg, format, colours, every })
--           "label value": fn() -> the value, shown by format (a string
--           for string.format, or a function) in fg; colours a list of
--           { up to, colour }, the first the value is at most (for
--           numbers). The label takes label_width columns (default: its
--           length and a space); width: the widget's in a row
--   panels.indicators(items, { columns, width, heading, on, off, hold, every })
--           items { { label, fn }, ... }: the label and a square, lit while
--           fn() is true, or for hold frames (default 6) from when a number
--           fn() gives changes (a count of events); in columns of width
--           cells, or in one row, the squares of a column lined up after
--           its longest label; heading after them, in the labels' colour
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
--   panels.bar(label, fn, { min, max, format, fg, inline, every })
--           the label, then under it [█████24%░░░░] (one row with
--           inline = true): fn() -> a value; format as value's (default:
--           a percentage of min-max)
--   panels.keys({ first, last, rows, source, tgs, channel, white, black,
--           gap, down, black_down, held, black_held, release, every })
--           a keyboard, notes first-last (default 21-108: a piano's 88),
--           in rows (default 2) as a piano (each white key 2 columns or
--           more, the black keys in the rows above the lowest), or in one
--           row (a key a column, or more); each key's colour its note's
--           state: not playing (white, black), its key down (down), held by
--           a pedal (held), sounding after its key came up (release: a list
--           of { level up to (0-255), colour }). Its notes from source
--           (default panels.notes(o))
--   panels.notes({ tgs, channel })           a keys widget's source: the
--           TGs in the list tgs (or a function giving it), or those on MIDI
--           channel channel (or in omni), or every TG (md_tg_notes)
--   panels.row(widget, ...)                  widgets side by side, each
--           its own width (or an equal share); not a menu or a log
--   panels.menu({ inline, every, colours... })   the rows left: the menus
--           as an outline (menuview.lua: its Theme's names for colours),
--           redrawn as the menus change, and every frames (default 10) for
--           values changed from elsewhere; inline: each value beside its
--           label, not under it. The panel's last widget
--   panels.console(o)                        a log (as panels.log's o) with
--           an input row under it: the screen's Lua console
--           (screenconsole.lua), focused with F12. The panel's last widget
--   panels.log({ heading, level, source, wrap })   the rows left: a log
--           pane (level "none" by default: only what is printed to it,
--           panel:print(text, fg)); heading a row above it
--
-- A panel takes a text pane only if it has a widget that changes, and a
-- log pane for its log; frames, titles and fixed widgets are drawn on the
-- background (screen.layout's hook), so they cost no pane. A screen has
-- config.MaxPanes panes at most.

local ffi = require "ffi"
local screen = require "screen"
local hooks = require "hooks"
local config = require "config"
local sched = require "sched"
local util = require "util"
local fault = require "fault"
local native = require "native"
local synth = require "synth"
local channels = require "channels"
local themes = require "themes"
local view = require "menuview"
local console = require "screenconsole"

local floor, max, min = math.floor, math.max, math.min

local M = {}

M.SlowMs = 20                   -- a widget whose update takes longer, M.SlowTimes
M.SlowTimes = 3                 -- frames in a row, is stopped (the main loop: MIDI)

M.Theme = {
  fg = "bright_white", bg = 234, label = 243, on = "bright_green", off = 237,
  error = "bright_red", border = "single", border_fg = 245, border_bg = 0,
  title_fg = "bright_white",
}
M.KeyColours = {
  white = 251, black = 238, gap = nil,              -- (gap: the panel's background)
  down = "bright_green", black_down = 34, held = 39, black_held = 25,
  release = { { 60, 94 }, { 100, 130 }, { 140, 172 }, { 255, 214 } },     -- (a note held: 150-180)
}
M.VuColours = {
  colours = { { 0.6, "green" }, { 0.85, "yellow" }, { 1, "bright_red" } },
  dim = { 22, 58, 52 },         -- (xterm: dark green, olive, dark red)
}

local Square = screen.raw(screen.Square)
local Full, Half = screen.Glyphs.full, screen.Glyphs.half      -- █ ▌ (the meters and the keys)
local HalfRaw = screen.raw(Half)
local Borders = { single = true, double = true }
local Aligns = { left = true, centre = true, center = true, right = true }
local PanelColours = { "fg", "bg", "label", "on", "off", "error", "border_fg", "border_bg",
                       "title_fg" }

local shown     -- the panels on the screen: { list, by_name, panes, tree, owner }
local off = {}  -- the panels switched off: name -> who did it (false: MiniDexed)
local task      -- M.update at the frame rate
local frame_s   -- a frame's seconds (screen.fps)
local building = false          -- (laying out: the screen.layout hook is ours)
local showing = false           -- (show running: not again from inside, a widget's)
local theme, theme_name, theme_owner    -- the theme in use (themes.lua)
local theme_defined = {}        -- the colours it defined (screen.define)

local function fail(fmt, ...)
  error("panels: " .. fmt:format(...), 0)
end

---------------------------------------------------------------------------
-- Where the panels go

local function split(parts, at, length, what)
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
      if type(w) ~= "number" or w <= 0 then
        fail("%s part %d: weight %s is not above 0", what, i, tostring(w))
      end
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
  table.sort(shares, function(a, b)
    if a.left ~= b.left then return a.left > b.left end
    return a.i < b.i
  end)
  for k = 1, (weights > 0 and rest - given or 0) do sizes[shares[k].i] = sizes[shares[k].i] + 1 end
  local out, total = {}, 0
  for i = 1, #parts do
    if sizes[i] < 3 then fail("%s part %d: %d cells, too small (3 at least)", what, i, sizes[i]) end
    out[i] = { at, sizes[i] }
    at = at + sizes[i]
    total = total + sizes[i]
  end
  if total ~= length then fail("%s: the parts take %d cells, not %d", what, total, length) end
  return out
end

local MaxDepth = 32             -- splits within splits (a tree that holds itself: an error)

local function place(node, x, y, w, h, out, path, depth)
  if type(node) ~= "table" then fail("%s is not a table", path) end
  if depth > MaxDepth then fail("%s: splits more than %d deep", path, MaxDepth) end
  if node.cols or node.rows then
    local across = node.cols ~= nil
    local parts = node.cols or node.rows
    if type(parts) ~= "table" or #parts == 0 then fail("%s: an empty split", path) end
    local spans = split(parts, across and x or y, across and w or h, path)
    for i, p in ipairs(parts) do
      local at, size = spans[i][1], spans[i][2]
      local sub = ("%s.%s[%d]"):format(path, across and "cols" or "rows", i)
      if across then place(p, at, y, size, h, out, sub, depth + 1)
      else place(p, x, at, w, size, out, sub, depth + 1) end
    end
  else
    out[#out + 1] = { panel = node, x = x, y = y, w = w, h = h }
  end
  return out
end

function M.places(tree, x, y, w, h)
  return place(tree, x, y, w, h, {}, "layout", 1)
end

---------------------------------------------------------------------------
-- Themes (themes.lua)

local Defaults = { panel = "Theme", keys = "KeyColours", vu = "VuColours" }

-- A colour (or the like) of a theme's section, else the default's
local function themed(section, key)
  local t = theme and theme[section]
  local v = t and t[key]
  if v == nil then v = M[Defaults[section]][key] end
  return v
end

-- Raises if anything of a theme is not a colour (its own defined names
-- count), or a border not one
local function check_theme(t)
  local function colour(v, where)
    if type(v) == "string" and t.define and t.define[v] ~= nil then return end
    if not pcall(screen.colour, v) then fail("%s: %s is not a colour", where, tostring(v)) end
  end
  local function section(s, where)
    if s == nil then return end
    if type(s) ~= "table" then fail("%s is not a table", where) end
    for k, v in pairs(s) do
      local at = where .. "." .. tostring(k)
      if k == "border" then
        if not Borders[v] then fail("%s: %s is not single or double", at, tostring(v)) end
      elseif type(v) == "table" then          -- (a list: colours, or { up to, colour })
        for i, c in ipairs(v) do
          if type(c) == "table" then
            if type(c[1]) ~= "number" then fail("%s %d is not { up to, colour }", at, i) end
            colour(c[2], at)
          else
            colour(c, at)
          end
        end
      else
        colour(v, at)
      end
    end
  end
  if t.define ~= nil and type(t.define) ~= "table" then fail("define is not a table") end
  for _, name in ipairs { "panel", "keys", "vu", "menu", "names" } do section(t[name], name) end
  if t.panels ~= nil and type(t.panels) ~= "table" then fail("panels is not a table") end
  for name, p in pairs(t.panels or {}) do section(p, "panels." .. tostring(name)) end
end

-- The theme t (nil: none) in use, its colours defined, the last's given back
local function apply_theme(t, name, owner)
  for _, n in ipairs(theme_defined) do screen.undefine(n) end
  theme_defined = {}
  theme, theme_name, theme_owner = t, name, owner
  if not (t and t.define) then return true end
  local names = {}
  for n in pairs(t.define) do names[#names + 1] = n end
  table.sort(names)                             -- (the same places each time)
  for _, n in ipairs(names) do
    local ok, place_or_err, why = pcall(screen.define, n, t.define[n])
    if not ok or not place_or_err then
      apply_theme(nil)
      return nil, ("panels: theme %s: %s"):format(name, tostring(ok and why or place_or_err))
    end
    theme_defined[#theme_defined + 1] = n
  end
  return true
end

local relayout                  -- (below: the panels shown, laid out again)

function M.theme()
  return theme_name
end

function M.set_theme(name)
  local t
  if name ~= nil then
    local key = name
    if type(themes[key]) == "string" then key = themes[key] end      -- ("default": a name)
    t = themes[key]
    if type(t) ~= "table" then return nil, ("panels: no theme %s"):format(tostring(name)) end
    local ok, err = pcall(check_theme, t)
    if not ok then return nil, ("%s (theme %s)"):format(err, key) end
    name = key
  end
  local old, old_name, old_owner = theme, theme_name, theme_owner
  local ok, err = apply_theme(t, name, hooks.owner_now())
  if ok and shown then
    local done, why_not = relayout("the theme changed")
    if not done then                            -- (the theme as it was)
      apply_theme(old, old_name, old_owner)
      relayout("the theme put back")
      return nil, why_not
    end
  end
  return ok, err
end

function M.role(role, default)
  local v = theme and theme.names and theme.names[role]
  if v == nil then return default end
  return v
end

---------------------------------------------------------------------------
-- Widgets. Each has rows, w.draw(w, s, col, row, width) (s the surface:
-- s:put(col, row, text, fg, bg) in the panel's inside) and if it changes,
-- every (frames) and w.update(w, s, frames): drawing only what changed;
-- w.prepare(w, panel), if it has one, takes its colours as a layout is
-- made. They are Widget.draw_<kind>, update_<kind> and prepare_<kind>.

local Widget = {}
Widget.__index = Widget

local function widget(kind, t)
  t.kind, t.since = kind, 0
  t.draw, t.update, t.prepare = Widget["draw_" .. kind], Widget["update_" .. kind],
                                Widget["prepare_" .. kind]
  return setmetatable(t, Widget)
end

-- An error as text (its __tostring may fail too)
local function why(err)
  local ok, text = pcall(tostring, err)
  return ok and text or "(an error that cannot be shown)"
end

-- A widget that throws (an option or a value its drawing cannot take), or
-- whose update takes over M.SlowMs M.SlowTimes in a row, is stopped until
-- the panels are laid out again: said once, the others go on
local function stop(w, text)
  w.broken = true
  fault.warn("panels", ("%s: %s widget stopped: %s"):format(tostring(w.panel), w.kind, text))
end

local function draw(w, s, col, row, width)
  w.row, w.broken, w.slow = row, nil, 0
  local ok, err = pcall(w.draw, w, s, col, row, width)
  if not ok then stop(w, why(err)) end
end

-- w's update, if every frames have passed
local function tick(w, s, frames)
  if w.broken then return end
  w.since = w.since + frames
  if w.since >= w.every then
    local t0 = fault.clock()
    local ok, err = pcall(w.update, w, s, w.since)
    w.since = 0
    if not ok then return stop(w, why(err)) end
    if fault.clock() - t0 <= M.SlowMs * 1000 then
      w.slow = 0
    else
      w.slow = w.slow + 1
      if w.slow >= M.SlowTimes then
        stop(w, ("its update took over %d ms, %d times in a row"):format(M.SlowMs, M.SlowTimes))
      end
    end
  end
end

-- fn(...) safely: its value, or nil and "err" (each new message reported
-- once: a widget of many items, some failing, says each once)
local function call(w, fn, ...)
  local ok, v = pcall(fn, ...)
  if ok then return v end
  local text = why(v)
  if w.failed ~= text then
    w.failed = text
    fault.warn("panels", ("%s: %s widget: %s"):format(tostring(w.panel), w.kind, text))
  end
  return nil, "err"
end

-- The columns before a thing n wide, aligned in width
local function indent(n, width, align)
  local room = max(0, width - n)
  if align == "right" then return room end
  if align == "centre" or align == "center" then return floor(room / 2) end
  return 0
end

-- text as width cells, aligned
local function fit(text, width, align)
  width = max(0, width)
  if #text > 4 * width then text = text:sub(1, 4 * width) end     -- (a cell: 4 bytes at most)
  local s = screen.cells(text)
  if #s >= width then return screen.raw(s:sub(1, width)) end
  local l = indent(#s, width, align)
  return screen.raw((" "):rep(l) .. s .. (" "):rep(width - #s - l))
end

local function opt_colour(c, what)
  if c == nil then return nil end
  local ok, n = pcall(screen.colour, c)
  if not ok then fail("%s: %s is not a colour", what, tostring(c)) end
  return n
end

local function opt_align(a, what)
  if a ~= nil and not Aligns[a] then
    fail("%s: align %s is not left, centre or right", what, tostring(a))
  end
  return a
end

local function every(o, default)
  local e = o.every or default
  if type(e) ~= "number" or e % 1 ~= 0 or e < 1 then
    fail("every %s is not a whole number of frames", tostring(e))
  end
  return e
end

-- An option in cells (nil: none), a whole number from least; a heading,
-- text (nil: none; lines: or a list of lines)
local function cells_opt(v, least, what)
  if v ~= nil and (type(v) ~= "number" or v % 1 ~= 0 or v < least) then
    fail("%s %s is not a whole number from %d", what, tostring(v), least)
  end
  return v
end
local function heading_opt(v, what, lines)
  local ok = v == nil or type(v) == "string"
  if lines and type(v) == "table" then          -- (a list, a line each)
    ok = true
    for _, l in ipairs(v) do ok = ok and type(l) == "string" end
  end
  if not ok then fail("%s: heading %s is not text", what, tostring(v)) end
  return v
end

local function check_fn(fn, what)
  if type(fn) ~= "function" then fail("%s: %s is not a function", what, tostring(fn)) end
end

function M.label(text, o)
  o = o or {}
  return widget("label", { rows = 1, text = tostring(text), fg = opt_colour(o.fg, "label"),
                           align = opt_align(o.align, "label"), width = cells_opt(o.width, 1, "label: width") })
end
function Widget.draw_label(w, s, col, row, width)
  s:put(col, row, fit(w.text, width, w.align), w.fg)
end

function M.gap(rows)
  rows = rows or 1
  if type(rows) ~= "number" or rows % 1 ~= 0 or rows < 1 then
    fail("gap %s is not a number of rows", tostring(rows))
  end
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
  if type(art) ~= "table" or type(art.rows) ~= "table" or #art.rows == 0 then
    fail("picture: not a picture (no rows)")
  end
  if o.colours ~= nil and type(o.colours) ~= "table" then
    fail("picture: colours is not a table")
  end
  local map = {}
  for k, v in pairs(o.colours or {}) do
    if type(k) ~= "number" or k % 1 ~= 0 or k < 0 or k > 255 then
      fail("picture: colours: %s is not a palette place", tostring(k))
    end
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
      local f, b
      if per == 1 then
        local a = attrs:byte(k)
        f, b = a % 16, floor(a / 16)
      else
        f, b = attrs:byte(2 * k - 1), attrs:byte(2 * k)
      end
      fg[k], bg[k] = map[f] or f, b ~= 0 and (map[b] or b) or nil    -- (nil: the panel's)
    end
    rows[i] = { chars = chars, fg = fg, bg = bg }
    if #chars > w then w = #chars end
  end
  return widget("picture", { rows = #rows, cells = rows, w = art.w or w,
                             align = opt_align(o.align, "picture") })
end
-- (its cells as screen.blit takes them, made again only when the panel's
-- background or the width changes)
function Widget.draw_picture(w, s, col, row, width)
  local at = indent(w.w, width, w.align)
  local n = width - at
  if not w.art or w.art_bg ~= s.bg or w.art_n ~= n then
    local out = {}
    for i, r in ipairs(w.cells) do
      local cut = min(#r.chars, n)
      local attrs = {}
      for k = 1, cut do
        attrs[2 * k - 1], attrs[2 * k] = string.char(r.fg[k]), string.char(r.bg[k] or s.bg)
      end
      out[i] = { r.chars:sub(1, cut), table.concat(attrs) }
    end
    w.art, w.art_bg, w.art_n = { colours = 256, rows = out }, s.bg, n
  end
  screen.blit(s.pane, s.ox + col + at, s.oy + row, w.art)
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
    if type(c) ~= "table" or type(c[1]) ~= "number" then
      fail("%s: colours %d is not { up to, colour }", what, i)
    end
    out[i] = { c[1], opt_colour(c[2], what) }
  end
  return out
end

function M.value(label, fn, o)
  o = o or {}
  check_fn(fn, "value " .. tostring(label))
  return widget("value", { rows = 1, label = tostring(label), fn = fn, format = o.format,
                           colours = colour_list(o.colours, "value"),
                           fg = opt_colour(o.fg, "value"),
                           label_width = cells_opt(o.label_width, 0, "value: label_width"),
                           width = cells_opt(o.width, 1, "value: width"), every = every(o, 5) })
end
function Widget.draw_value(w, s, col, row, width)
  local lw = min(w.label_width or (#screen.cells(w.label) + 1), width)
  s:put(col, row, fit(w.label, lw), s.label)
  w.at, w.vw, w.shown = col + lw, width - lw, nil
  w.update(w, s, 0)
end
function Widget.update_value(w, s)
  local v, err = call(w, w.fn)
  local text = err or format_value(w, v)
  local fg = err and s.error or colour_of(w.colours, v, w.fg)
  if text == w.shown and fg == w.shown_fg then return end
  w.shown, w.shown_fg = text, fg
  if w.vw > 0 then s:put(w.at, w.row, fit(text, w.vw), fg) end
end

-- Indicators and channels: squares, each with its state { count, left
-- (frames it stays lit), shown (its colour drawn) }

local function lit(w, st, v, frames)
  if type(v) ~= "number" then return v and true or false end
  st.left = max(0, (st.left or 0) - frames)
  if st.count ~= nil and v ~= st.count then st.left = w.hold end
  st.count = v
  return st.left > 0
end

-- Square i at (col, row): lit by v, or in the error colour; drawn if changed
local function light(w, s, i, col, row, frames, v, err)
  local st = w.state[i]
  local on = not err and lit(w, st, v, frames)
  local fg = err and s.error or on and (w.on or s.on) or (w.off or s.off)
  if fg ~= st.shown then
    st.shown = fg
    s:put(col, row, Square, fg)
  end
end

local function squares(w, o, n, what)
  w.on, w.off = opt_colour(o.on, what), opt_colour(o.off, what)
  w.hold = o.hold or 6
  if type(w.hold) ~= "number" or w.hold < 1 then
    fail("%s: hold %s is not a number of frames", what, tostring(w.hold))
  end
  w.every = every(o, 1)
  w.state = {}
  for i = 1, n do w.state[i] = {} end
  return w
end

local function unshown(w)
  for _, st in ipairs(w.state) do st.shown = nil end
end

function M.indicators(items, o)
  o = o or {}
  if type(items) ~= "table" or #items == 0 then fail("indicators: items is not a list") end
  for i, it in ipairs(items) do
    if type(it) ~= "table" then fail("indicators: item %d is not { label, fn }", i) end
    check_fn(it[2], "indicators " .. tostring(it[1]))
  end
  local columns = cells_opt(o.columns, 1, "indicators: columns") or #items
  return squares(widget("indicators", { items = items, columns = columns,
                                        cell = cells_opt(o.width, 1, "indicators: width"),
                                        heading = heading_opt(o.heading, "indicators"),
                                        rows = math.ceil(#items / columns) }),
                 o, #items, "indicators")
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
  w.where = {}
  for i, it in ipairs(w.items) do
    local k = (i - 1) % w.columns
    local r = row + floor((i - 1) / w.columns)
    local c = col + k * cell
    local at = min(c + longest[k], col + width - 1)
    if at > c then
      s:put(c, r, screen.raw(screen.cells(it[1]):sub(1, at - c)), s.label)
      w.where[i] = { at, r }
    end
  end
  if w.heading then
    local hc = col + min(#w.items, w.columns) * cell
    if hc < col + width then s:put(hc, row, fit(w.heading, col + width - hc), s.label) end
  end
  unshown(w)
  w.update(w, s, 0)
end
function Widget.update_indicators(w, s, frames)
  for i, it in ipairs(w.items) do
    local at = w.where[i]
    if at then
      local v, err = call(w, it[2])
      light(w, s, i, at[1], at[2], frames, v, err)
    end
  end
end

local Names = "123456789ABCDEFG"        -- the MIDI channels

function M.channels(fn, o)
  o = o or {}
  check_fn(fn, "channels")
  return squares(widget("channels", { fn = fn, rows = 2, heading = heading_opt(o.heading, "channels", true) }),
                 o, #Names,
                 "channels")
end
function Widget.draw_channels(w, s, col, row, width)
  local n = min(#Names, width)
  s:put(col, row, Names:sub(1, n), s.label)
  w.at, w.n = col, n
  local heading = type(w.heading) == "string" and { w.heading } or w.heading
  local hc = #Names + 1                 -- (after the names and a space)
  if heading and hc < width then
    for i = 1, min(2, #heading) do
      s:put(col + hc, row + i - 1, fit(heading[i], width - hc), s.label)
    end
  end
  unshown(w)
  w.update(w, s, 0)
end
function Widget.update_channels(w, s, frames)
  for ch = 1, w.n do
    local v, err = call(w, w.fn, ch)
    light(w, s, ch, w.at + ch - 1, w.row + 1, frames, v, err)
  end
end

function M.vu(label, fn, o)
  o = o or {}
  check_fn(fn, "vu " .. tostring(label))
  local function opt(k, default, least)
    local v = o[k] == nil and default or o[k]
    if type(v) ~= "number" or v < least then
      fail("vu: %s %s is not a number from %s", k, tostring(v), least)
    end
    return v
  end
  if o.dim ~= nil and type(o.dim) ~= "table" then fail("vu: dim is not a list") end
  for _, c in ipairs(o.dim or {}) do opt_colour(c, "vu") end
  local range, release = opt("range", 48, 1), opt("release", 20, 0.1)
  return widget("vu", { rows = 1, label = tostring(label), fn = fn, range = range,
                        own_colours = colour_list(o.colours, "vu"), own_dim = o.dim,
                        attack = opt("attack", 0, 0), release = release,
                        hold = opt("hold", 1000, 0),
                        peak_release = opt("peak_release", release, 0.1),
                        every = every(o, 1), db = -range, peak_db = -range, held = 0,
                        runs = {}, nruns = 0 })
end

-- A source for a VU meter: the output's channel (1 left, 2 right), its
-- loudest sample since the meter last looked (md_audio_peak, read with reset)
function M.output(channel)
  local md_audio_peak = native.md_audio_peak
  return function() return max(0, md_audio_peak(channel, 1)) end
end

function Widget.prepare_vu(w, panel)
  w.colours = w.own_colours or colour_list(themed("vu", "colours"), "vu")
  local dim = w.own_dim or themed("vu", "dim")
  w.dim = {}
  for i = 1, #w.colours do w.dim[i] = opt_colour(dim[i], "vu") or panel.off end
end
function Widget.draw_vu(w, s, col, row, width)
  local l = screen.cells(w.label)
  s:put(col, row, screen.raw(l), s.label)
  w.at, w.width = col + #l, max(0, width - #l)
  w.seg = {}                    -- each cell's part of the colours
  local seg = 1
  for i = 0, w.width - 1 do
    while seg < #w.colours and (i + 0.5) / w.width > w.colours[seg][1] do seg = seg + 1 end
    w.seg[i] = seg
  end
  w.level, w.peak = nil, nil
  w.update(w, s, 0)
end

-- dB as cells of the meter (0-width, in halves)
local function cells_of(w, db)
  local f = max(0, min(1, (db + w.range) / w.range))
  return floor(f * w.width * 2 + 0.5) / 2
end

-- n full cells as one run's text (made once for each n)
local fulls = {}
local function full_run(n)
  local r = fulls[n]
  if not r then
    r = screen.raw(Full:rep(n))
    fulls[n] = r
  end
  return r
end

local function push(runs, n, text, fg)
  runs[n + 1], runs[n + 2] = text, fg
  return n + 2
end

-- The meter's dynamics, in dB and seconds (frames at the screen's rate):
-- a rise followed at once (attack 0) or over attack ms (a time constant),
-- a fall of release dB a second; the peak held hold ms, then falling
-- peak_release dB a second. Its runs are kept and reused (no garbage)
function Widget.update_vu(w, s, frames)
  if w.width == 0 then return end
  local dt = frames * frame_s
  local v, err = call(w, w.fn)
  local floor_db = -w.range
  -- (0 dB at most: inf, a sound gone wrong, would hold it at the top for good)
  local now = (not err and type(v) == "number" and v > 0) and min(0, max(floor_db, 20 * math.log10(v)))
              or floor_db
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
  local level, peak = cells_of(w, w.db), cells_of(w, max(w.db, w.peak_db))
  if level == w.level and peak == w.peak then return end
  w.level, w.peak = level, peak
  local runs, n, fg, count = w.runs, 0, nil, 0
  local top = math.ceil(peak) - 1               -- (the peak's cell)
  for i = 0, w.width - 1 do
    local seg = w.seg[i]
    local c, half = w.colours[seg][2], false
    if i + 1 <= level then                      -- (lit; the peak's cell too)
    elseif i + 0.5 <= level then half = true
    elseif not (i == top and peak > 0) then c = w.dim[seg] end
    if count > 0 and (half or c ~= fg) then
      n, count = push(runs, n, full_run(count), fg), 0
    end
    if half then n = push(runs, n, HalfRaw, c)
    else fg, count = c, count + 1 end
  end
  if count > 0 then n = push(runs, n, full_run(count), fg) end
  for k = n + 1, w.nruns do runs[k] = nil end
  w.nruns = n
  s:put(w.at, w.row, runs)
end

function M.bar(label, fn, o)
  o = o or {}
  check_fn(fn, "bar " .. tostring(label))
  local lo, hi = o.min or 0, o.max or 1
  if type(lo) ~= "number" or type(hi) ~= "number" or hi <= lo then
    fail("bar %s: min %s and max %s are not numbers, min below max", tostring(label),
         tostring(lo), tostring(hi))
  end
  return widget("bar", { rows = o.inline and 1 or 2, inline = o.inline, label = tostring(label),
                         fn = fn, lo = lo, hi = hi, format = o.format,
                         fg = opt_colour(o.fg, "bar"), every = every(o, 2) })
end
-- [ and ] drawn once; the cells between them as the value changes
function Widget.draw_bar(w, s, col, row, width)
  local l = screen.cells(w.label)
  if w.inline then
    s:put(col, row, screen.raw(l), s.label)
    col, width = col + #l + 1, max(0, width - #l - 1)
  else
    s:put(col, row, fit(l, width), s.label)
    row = row + 1
  end
  w.at, w.bar_row, w.width, w.shown = col + 1, row, width - 2, nil
  if w.width < 1 then return end
  s:put(col, row, "[", s.label)
  s:put(col + width - 1, row, "]", s.label)
  w.update(w, s, 0)
end
function Widget.update_bar(w, s)
  if w.width < 1 then return end
  local v, err = call(w, w.fn)
  local f = type(v) == "number" and (v - w.lo) / (w.hi - w.lo) or 0
  if f ~= f then f = 0 else f = max(0, min(1, f)) end          -- (NaN, and out of range)
  local text = err or (w.format and format_value(w, v)) or ("%d%%"):format(floor(f * 100 + 0.5))
  local halves = floor(f * w.width * 2 + 0.5)
  if text == w.shown and halves == w.halves then return end
  w.shown, w.halves = text, halves
  s:put(w.at, w.bar_row, screen.bar_runs(w.width, f, text, w.fg or s.fg, s.bg))
end

-- A keyboard. Its keys' notes, from a source: fn(state, level) given two
-- arrays 0-127, zeroed, to fill (as md_tg_notes: state 3 the key down, 2
-- held by a pedal, 1 sounding after its key came up; level 0-255)
local IsBlack = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
local KeyNames = { "white", "black", "gap", "down", "black_down", "held", "black_held" }

-- A keys widget's source: the notes of the TGs in the list tgs (or a
-- function giving it), or those on MIDI channel channel (1-16, and those
-- in omni), or else every TG that plays
function M.notes(o)
  o = o or {}
  local tgs, ch = o.tgs, o.channel
  local md_tg_notes = native.md_tg_notes
  return function(state, level)
    local list = type(tgs) == "function" and tgs() or tgs
    if list then
      for _, tg in ipairs(list) do md_tg_notes(tg, state, level) end
    else
      for tg = 1, synth.tg_count() do
        local c = ch and synth.channel(tg)
        if not ch or c == ch or c == channels.Omni then md_tg_notes(tg, state, level) end
      end
    end
  end
end

function M.keys(o)
  o = o or {}
  local first, last = o.first or 21, o.last or 108
  if type(first) ~= "number" or type(last) ~= "number" or first < 0 or last > 127
     or first > last then
    fail("keys: first %s and last %s are not notes 0-127, first to last", tostring(first),
         tostring(last))
  end
  local rows = o.rows or 2
  if type(rows) ~= "number" or rows % 1 ~= 0 or rows < 1 or rows > 8 then
    fail("keys: rows %s is not 1 to 8", tostring(rows))
  end
  local source = o.source or M.notes(o)
  check_fn(source, "keys")
  -- panels.notes's are md_tg_notes's arrays; a script's source has tables
  -- 0-127 (a note out of range written there harms nothing)
  local state, level
  if o.source then state, level = {}, {}
  else state, level = ffi.new("uint8_t[128]"), ffi.new("uint8_t[128]") end
  local own = {}
  for _, k in ipairs(KeyNames) do own[k] = opt_colour(o[k], "keys") end
  return widget("keys", { rows = rows, first = first, last = last, source = source, own = own,
                          own_release = colour_list(o.release, "keys"), every = every(o, 1),
                          state = state, level = level })
end
function Widget.prepare_keys(w)
  w.c = {}
  for _, k in ipairs(KeyNames) do
    local v = w.own[k]
    if v == nil then v = opt_colour(themed("keys", k), "keys") end
    w.c[k] = v
  end
  w.release = w.own_release or colour_list(themed("keys", "release"), "keys")
end

-- Where each key goes: w.cells[note] = { { col, row, text }, ... }. In 2
-- rows or more, if each white key can have 2 columns: as a piano, the
-- white keys side by side in the lowest row, the black keys over their
-- gaps in the rows above; else in one row, a key (or more) a column. A
-- key's last column is a half block, the gap after it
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
  w.update(w, s, 0)
end
function Widget.update_keys(w, s)
  local state, level = w.state, w.level
  if type(state) == "table" then
    for n = 0, 127 do state[n], level[n] = 0, 0 end
  else
    ffi.fill(state, 128)
    ffi.fill(level, 128)
  end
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
  local rows, changes = 1, false
  for i, w in ipairs(list) do
    if getmetatable(w) ~= Widget or w.kind == "log" or w.fill then
      fail("row: part %d is not a widget for a row (a menu or a log is not)", i)
    end
    rows = max(rows, w.rows)
    changes = changes or w.update ~= nil
  end
  local w = widget("row", { rows = rows, parts = list, every = 1 })
  if not changes then w.update = nil end
  return w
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
    p.hidden = pw <= 0
    if not p.hidden then draw(p, s, c, row, pw) end
    c = c + (p.width or share)
  end
end
function Widget.update_row(w, s, frames)
  for _, p in ipairs(w.parts) do
    if p.update and not p.hidden then tick(p, s, frames) end
  end
end

function M.log(o)
  o = o or {}
  return widget("log", { rows = 0, heading = heading_opt(o.heading, "log"), level = o.level or "none",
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
-- every often frames for values changed from elsewhere (MIDI)
function M.menu(o)
  o = o or {}
  require "menukeys"            -- (the PC keyboard's keys on the menus a view shows)
  local ok, err = pcall(view.style, o)
  if not ok then fail("menu: %s", tostring(err)) end
  return widget("menu", { rows = 1, fill = true, every = 1, often = every(o, 10), o = o })
end
-- (its colours: its own over the theme's over menuview.Theme)
function Widget.prepare_menu(w)
  local o = util.copy(theme and theme.menu or {})
  for k, v in pairs(w.o) do o[k] = v end
  w.style = view.style(o)
end
function Widget.draw_menu(w, s, col, row, width)
  w.at, w.width, w.cache, w.state = col, width, {}, w.state or {}
  w.seen, w.since_draw = nil, 0
  w.update(w, s, 0)
end
function Widget.update_menu(w, s, frames)
  if w.width < 4 then return end
  w.since_draw = w.since_draw + frames
  if w.seen == view.writes and w.since_draw < w.often then return end
  w.seen, w.since_draw = view.writes, 0
  local rows, err = call(w, view.rows, w.width, w.rows, w.style, w.state)
  if err then return end
  for r = 1, w.rows do
    local x = rows[r]
    if x and w.cache[r] ~= x.key then
      s:put(w.at, w.row + r - 1, x.runs)
      w.cache[r] = x.key
    end
  end
end

---------------------------------------------------------------------------
-- Panels

local Panel = {}
Panel.__index = Panel

-- (a panel of a layout since gone: the panel of its name now, if any)
function Panel:print(text, fg)
  local p = self
  if p.gone then
    p = shown and p.name and shown.by_name[p.name]
    if not p then return end
  end
  if p.disabled then return end
  if not p.log_pane then fail("panel %s has no log", p.name or "?") end
  p.log_pane:print(text, fg)
end

-- A surface: a pane, the panel's inside at (ox, oy) in it, its colours
local Surface = {}
Surface.__index = Surface
function Surface:put(col, row, text, fg, bg)
  return self.pane:put(self.ox + col, self.oy + row, text, fg or self.fg, bg or self.bg)
end
local function surface(panel, pane, ox, oy)
  local s = setmetatable({ pane = pane, ox = ox, oy = oy }, Surface)
  for _, k in ipairs(PanelColours) do s[k] = panel[k] end
  return s
end

-- A widget's colours taken, and its panel's name (for its reports)
local function prepare(w, panel)
  w.panel = panel.name
  if w.prepare then w.prepare(w, panel) end
  for _, p in ipairs(w.parts or {}) do prepare(p, panel) end
end

-- A panel placed at p: the panel, and its panes { field, spec } (field:
-- the panel's for the pane made: text_pane, log_pane, input_pane)
local function make(p, i)
  local spec = p.panel
  local what = "panel " .. (spec.name or i)
  local own = theme and theme.panels and spec.name and theme.panels[spec.name] or {}
  local function value(key)
    local v = spec[key]
    if v == nil then v = own[key] end
    if v == nil and (key == "border_fg" or key == "title_fg") then
      v = own.accent or themed("panel", "accent")
    end
    if v == nil then v = themed("panel", key) end
    return v
  end
  local panel = setmetatable({ name = spec.name, spec = spec, x = p.x, y = p.y, w = p.w,
                               h = p.h }, Panel)
  for _, key in ipairs(PanelColours) do panel[key] = opt_colour(value(key), what) end
  panel.border = value("border")
  if not Borders[panel.border] then
    fail("%s: border %s is not single or double", what, tostring(panel.border))
  end
  opt_align(spec.align, what)
  if spec.title ~= nil and type(spec.title) ~= "string" then
    fail("%s: title %s is not text", what, tostring(spec.title))
  end
  local pad = spec.pad or 1
  if type(pad) ~= "number" or pad % 1 ~= 0 or pad < 0 then
    fail("%s: pad %s is not a whole number from 0", what, tostring(pad))
  end
  local ix, iy, iw, ih = p.x + 1, p.y + 1, p.w - 2, p.h - 2
  panel.ix, panel.iy, panel.iw, panel.ih, panel.pad = ix, iy, iw, ih, pad
  panel.placed = {}
  if spec.name and off[spec.name] ~= nil then   -- (its frame and title, blank inside)
    panel.disabled = true
    return panel, {}
  end
  local widgets = spec.widgets or {}
  if type(widgets) ~= "table" then fail("%s: widgets is not a list", what) end
  local row, dynamic, logw = 0, false, nil
  for k, wd in ipairs(widgets) do
    if getmetatable(wd) ~= Widget then fail("%s: widget %d is not a widget", what, k) end
    if logw then fail("%s: the log is its last widget", what) end
    if wd.fill then             -- (the menu: the rows left)
      if widgets[k + 1] then fail("%s: the %s is its last widget", what, wd.kind) end
      wd.rows = max(1, ih - row)
    end
    if wd.kind == "log" then
      logw = wd
      if wd.heading then
        panel.placed[#panel.placed + 1] = { w = M.label(wd.heading), row = row }
        row = row + 1
      end
    else
      if row + wd.rows <= ih then
        prepare(wd, panel)
        panel.placed[#panel.placed + 1] = { w = wd, row = row }
        dynamic = dynamic or wd.update ~= nil
      end
      row = row + wd.rows
    end
  end
  local top = min(row, ih)                      -- the rows the widgets take
  local panes = {}
  local function pane(field, suffix, t)    -- (named "<panel>.<suffix>")
    t.fg, t.bg = panel.fg, panel.bg
    t.name = spec.name and (spec.name .. "." .. suffix)
    panes[#panes + 1] = { field, t }
  end
  if dynamic then
    pane("text_pane", "widgets", { kind = "text", x = ix, y = iy, w = iw, h = logw and top or ih })
  end
  if logw then
    local input = logw.input and 1 or 0
    if ih - top - input < 1 then fail("%s: no rows left for its log", what) end
    local lx, lw = ix + pad, max(1, iw - 2 * pad)
    pane("log_pane", "log", { kind = "log", x = lx, y = iy + top, w = lw, h = ih - top - input,
                       level = logw.level, source = logw.source, wrap = logw.wrap })
    if logw.input then
      pane("input_pane", "input", { kind = "text", x = lx, y = iy + ih - 1, w = lw, h = 1 })
    end
  end
  return panel, panes
end

-- The panels of tree within the margins, and their panes
local function build(tree)
  local list, panes, by_name = {}, {}, {}
  for i, p in ipairs(M.places(tree, screen.area())) do
    local panel, own = make(p, i)
    if panel.name then
      if by_name[panel.name] then fail("two panels named %s", panel.name) end
      by_name[panel.name] = panel
    end
    panel.panes = {}
    for _, fp in ipairs(own) do
      panes[#panes + 1] = fp[2]
      panel.panes[fp[1]] = #panes
    end
    list[i] = panel
  end
  return list, panes, by_name
end

local function draw_widgets(panel, s)
  local width = max(0, panel.iw - 2 * panel.pad)        -- (a pad wider than the inside: none)
  for _, pl in ipairs(panel.placed) do draw(pl.w, s, 0, pl.row, width) end
end

-- Frames, titles and (on a panel with no text pane) the widgets, on the
-- background
local function draw_background()
  for _, panel in ipairs(shown.list) do
    screen.box(panel.x, panel.y, panel.w, panel.h,
               { style = panel.border, fg = panel.border_fg, bg = panel.border_bg, join = false })
  end
  for _, panel in ipairs(shown.list) do
    local s = panel.spec
    local blank = (" "):rep(panel.iw)
    for r = 0, panel.ih - 1 do screen.text(panel.ix, panel.iy + r, blank, panel.fg, panel.bg) end
    if s.title then
      screen.box(panel.x, panel.y, panel.w, panel.h,
                 { style = "none", title = panel.disabled and (s.title .. " (off)") or s.title,
                   align = s.align or "centre", title_fg = panel.title_fg, bg = panel.border_bg })
    end
    if panel.background then draw_widgets(panel, panel.background) end
  end
end

-- The panels gone from the screen: not updated, the console and menu
-- views no longer theirs
local function forget()
  if task then task:cancel(); task = nil end
  console.attach(nil)
  view.views = 0
  if shown then
    for _, panel in ipairs(shown.list) do panel.gone = true end
  end
  shown = nil
end
M.stop = forget

local function arm()
  if task then task:cancel() end
  local fps = config.get("screen.fps")
  frame_s = 1 / fps
  task = sched.every(1000 / fps, function() M.update(1) end)
  task.keep = true              -- (through a System Reset: the panels stay shown)
end

local function lay_out(tree, owner)
  if screen.size() == 0 then return nil, "panels: no screen" end
  local ok, list, panes, by_name = pcall(build, tree)
  if not ok then return nil, list end
  if #panes > config.MaxPanes then
    return nil, ("panels: %d panes (a text pane for each panel whose widgets change, and one "
                 .. "for each log), %d at most"):format(#panes, config.MaxPanes)
  end
  building = true
  local done, err = screen.layout(panes)
  building = false
  if not done then return nil, err end          -- (the screen and the panels as they were)
  forget()
  local views = 0               -- (the keys work the menus as a view shows them: menukeys.lua)
  for _, panel in ipairs(list) do
    for field, index in pairs(panel.panes) do panel[field] = screen.pane(index) end
    if panel.text_pane then
      panel.surface = surface(panel, panel.text_pane, panel.pad, 0)
    else
      panel.background = surface(panel, screen.background, panel.ix + panel.pad, panel.iy)
    end
  end
  shown = { list = list, by_name = by_name, panes = screen.panes, tree = tree, owner = owner }
  arm()                                   -- (before drawing: the meters need frame_s)
  draw_background()
  for _, panel in ipairs(list) do
    if panel.surface then draw_widgets(panel, panel.surface) end
  end
  for _, panel in ipairs(list) do         -- (a menu too narrow to show any is none)
    for _, pl in ipairs(panel.placed) do
      if pl.w.kind == "menu" and (pl.w.width or 0) >= 4 then views = views + 1 end
    end
  end
  view.views = views
  for _, panel in ipairs(list) do         -- (the first console's: screenconsole.lua)
    if panel.input_pane then console.attach(panel) break end
  end
  return true
end

-- The panels laid out as tree, made as owner's (the task, the layout,
-- whoever's call it was: a relayout); an error once the layout is made
-- leaves the setting's layout, not half of this one
local function show(tree, owner)
  if showing then return nil, "panels: shown again while being shown (from a widget?)" end
  local was = hooks.current
  hooks.current, showing = owner or false, true
  local ok, done, err = pcall(lay_out, tree, owner)
  hooks.current, showing, building = was, false, false
  if ok then return done, err end
  forget()
  screen.configure(config.current)
  return nil, "panels: " .. why(done)
end

function M.show(tree)
  return show(tree, hooks.owner_now())
end

-- The panels shown, laid out again (for its owner); a failure reported
relayout = function(why)
  if not shown then return nil, "panels: none shown" end
  local ok, err = show(shown.tree, shown.owner)
  if not ok then
    fault.warn("panels", ("%s (%s)"):format(tostring(err):gsub("^panels: ", ""), why))
  end
  return ok, err
end

function M.enabled(name)
  return off[name] == nil
end

function M.set_enabled(name, on)
  if type(name) ~= "string" then return nil, "panels: a panel's name is a string" end
  local before = off[name]
  local was = before == nil
  if on then off[name] = nil else off[name] = hooks.owner_now() or false end
  if was == (on and true or false) or not shown then return true end
  local ok, err = show(shown.tree, shown.owner)
  if not ok then off[name] = before end         -- (as it was: the layout as it was)
  return ok, err
end

function M.get(name)
  return shown and shown.by_name[name]
end

function M.update(frames)
  if not shown then return end
  frames = frames or 1
  for _, panel in ipairs(shown.list) do
    local s = panel.surface
    if s then
      for _, pl in ipairs(panel.placed) do
        if pl.w.update then tick(pl.w, s, frames) end
      end
    end
  end
end

-- The background drawn again (screen.redraw), or a layout not ours: the
-- panels gone
hooks.on("screen.layout", function(panes)
  if building or not shown then return end
  if panes ~= shown.panes then forget() return end
  local ok, err = pcall(draw_background)        -- (a hook that throws is dropped for good)
  if not ok then fault.warn("panels", "the frames: " .. why(err)) end
end, { name = "panels" })

config.on_change({ "screen.margin_x", "screen.margin_y" }, function()
  if shown then relayout("the margins changed") end
end)
config.on_change("screen.fps", function()
  if shown then arm() end
end)

-- A script's panels, theme and panels switched off go with it
hooks.on_release("panels", function(owner)
  local changed = false
  for name, by in pairs(off) do
    if by == owner then off[name], changed = nil, true end
  end
  if theme and theme_owner == owner then
    apply_theme(nil)
    changed = true
  end
  if shown and shown.owner == owner then
    forget()
    screen.configure(config.current)            -- (the setting's layout)
  elseif shown and changed then
    relayout("its script went")
  end
end)

return M
