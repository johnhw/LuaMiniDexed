-- panels.lua: the HDMI screen as framed panels of widgets (notes/hdmi.md).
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
--                           layout before them comes back (screen.layout)
--   panels.overlay([keys])  a page over whatever is shown, which is back when
--                           the page is closed (MiniDexed's: the help page,
--                           the console's, the wiring's). keys: a handler for
--                           the PC keyboard while it is open (as
--                           pckeyboard.focus; it gives false for a key that
--                           should do what it always does). Pages lie over
--                           each other, the last opened on top. A layout
--                           shown meanwhile (panels.show, a script's own)
--                           closes them, and the keys go with each
--     page:open(tree)       shown, on top: true, or nil and why (all as it was)
--     page:update(tree)     another tree in its place, wherever it lies: as open
--     page:close()          gone: true, or nil and why (what is under it can no
--                           longer be shown: then what is under that)
--     page:shown()          true while it is on top
--     page.is_open          true until it is closed, shown or under another
--   panels.stop()           the panels forgotten: no longer updated or laid
--                           out again (what they drew stays until the next
--                           layout)
--   panels.get(name)        a panel shown, or nil: panel:print(text, fg, key)
--                           into its log; panel.fg, bg, label, on, off,
--                           error its colours
--   panels.page(pages [, name])   the tables shown (panels.table; in the
--                           panel name, or all) with more rows than fit,
--                           paged on (back if pages is negative), past the
--                           last to the first; held there for their hold.
--                           The actions table_page_down and table_page_up
--                           do it (amount: whole pages, default 1;
--                           pckeyboard.lua: Ctrl+Page Down, Ctrl+Page Up).
--                           true, or nil and why (pages not a whole number
--                           or 0, no such table shown: then the action
--                           gives false, the key not used)
--   panels.enabled(name)    false if the panel is switched off
--   panels.set_enabled(name, on)   a panel switched off (on false) or on
--                           again: off, its frame and title "(off)" stay,
--                           its inside is blank, and nothing of it is drawn
--                           or updated (no panes, no widgets; prints to it
--                           dropped). The screen is laid out again at once
--                           (what was printed to its log before is back with it). It holds
--                           for later layouts too, until switched back or
--                           the script that switched it off (each that
--                           did) goes. true, or nil and why
--   panels.update(frames)   the widgets' work for this many frames at the
--                           screen's frame rate (screen.fps), for tests (a
--                           task runs it at that rate, by the time that
--                           really passed, within panels.StepMs; not while the screen
--                           is blank). update: every widget, whatever it takes
--   panels.places(tree, x, y, w, h)   where each panel goes: a list of
--                           { panel, x, y, w, h } (the frame's outside)
--   panels.theme()          the name of the colour theme in use (nil: none,
--                           no panels shown): the last one set, else the
--                           setting's (screen.theme)
--   panels.set_theme(name)  a colour theme (themes.lua) by name ("default":
--                           themes.Default), over the setting's; nil: the
--                           caller's gone. A layout shown is
--                           drawn again in it. It belongs to the script
--                           that sets it, and goes with it (the palette
--                           places of its colours given back; the theme
--                           under it, set before or the setting's, is
--                           back). true, or nil
--                           and why: a theme not known or not valid, or
--                           whose colours cannot all be defined (the
--                           palette full), leaves the one before
--   panels.named(name, default)   a colour the theme names (its names:
--                           a layout's own, "title" say), else default: a
--                           colour for any widget's or panel's option (and
--                           a table's row_fg), looked up again at each
--                           layout, so a theme set later recolours it
--   panels.StepMs           all widgets' updates in a frame stop after this
--                           (those left go first in the next frame)
--   panels.SlowMs           a widget whose update takes longer than this,
--                           fault.SlowTimes times in a row, is stopped (the
--                           main loop runs it: MIDI waits), and its panel's title says so
--   panels.RetryMs, RetryMost   it is tried again after this long, each time twice as long, to
--                           RetryMost: quick enough again, it goes on
--
-- The tree:
--   { cols = { part, ... } }, { rows = { part, ... } }   a split; each part a
--           split or a panel, with size = cells (its frame's outside, 3 at
--           least) or weight = a share of the rest (default 1)
--   a panel { name, title, align ("left", "centre" (default), "right"),
--           widgets = { widget, ... }, pad (columns inside the frame,
--           default 1), role (what the theme colours it as: themes.lua's
--           roles), and its colours: fg, bg (its text, its fill), label
--           (the labels'), on, off (lit and unlit squares), active (those
--           of a thing in use), error (a
--           source's "err"), border ("single", "double"), border_fg,
--           border_bg, title_fg, accent (both border_fg and title_fg) }
--
-- Colours by name or number, as screen.lua's. One a panel or widget does
-- not give comes from the theme (its panels[name], then roles[role], then
-- panel), else from these defaults (a script may change them):
-- panels.Theme (every panel's, as above), panels.KeyColours (the keys'),
-- panels.VuColours ({ colours, dim }: the meters'), menuview.Theme (the
-- menu's). They, and panels.named's, are looked up as a layout is shown.
--
-- Widgets: panels/widgets.lua, and a script's own (panels.widget).
--
-- A panel takes a text pane only if it has a widget that changes, and a
-- log pane for its log; frames, titles and fixed widgets are drawn on the
-- background (screen.layout's hook), so they cost no pane. A screen has
-- config.platform.MaxPanes panes at most.

local screen = require "screen"
local hooks = require "hooks"
local config = require "config"
local sched = require "sched"
local util = require "util"
local fault = require "fault"
local themes = require "themes"
local menuview = require "menuview"
local screenconsole = require "screenconsole"
local pckeyboard = require "pckeyboard"
local actions = require "actions"
require "menukeys"              -- (the PC keyboard's keys on the menus a view shows)

local floor, max, min = math.floor, math.max, math.min

local checks = require "panels.checks"
local PanelColours = checks.PanelColours
local fail, number, whole, Colour, Any = checks.fail, checks.number, checks.whole, checks.Colour, checks.Any
local Align, Border, ColourList = checks.Align, checks.Border, checks.ColourList
local Levels, options, Named, Text = checks.Levels, checks.options, checks.Named, checks.Text

local M = {}

M.SlowMs = 20
M.RetryMs, M.RetryMost = 5000, 60000
M.StoppedText = " (stopped)"
M.Cut, M.CutLeast = "\175", 8     -- » at the end of a text that is cut, in so many columns or more
M.StepMs = 25                   -- the widgets' updates of a frame, together; those
                                -- left over go first in the next (SC6)

M.Theme = {
  fg = "bright_white", bg = 234, label = 243, on = "bright_green", off = 237,
  active = "bright_green",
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

local Least = 3                 -- a part's cells at least: its frame and one inside
local MenuLeast = 4             -- a menu's columns at least: 3 and its scroll marks
local MaxStepMs = 1000          -- the time a frame's work is given at most (after a stall)

local shown     -- the panels on the screen: { list, by_name, panes, tree, owner,
                -- updates (the widgets that change: { w, s its surface, owed
                -- the ms since its last update }), warned (step) }
local off = {}  -- the panels switched off: name -> who did it, a chain { owner
                -- (false: MiniDexed), replaced }, one entry an owner
local task      -- the widgets' work at the frame rate
local showing = false           -- (show running: not again from inside, a widget's)
local build_id = 0              -- (each layout made: a widget placed twice is seen)
local theme, theme_name         -- the theme in use (themes.lua)
local themes_set                -- those set, the last first: a chain { theme, name,
                                -- owner, replaced }, one an owner (nil: the
                                -- setting's, while panels are shown)
local theme_defined = {}        -- the colours it defined (screen.define)

---------------------------------------------------------------------------
-- Where the panels go

local function split(parts, at, length, what)
  local fixed, weights = 0, 0
  for i, p in ipairs(parts) do
    if type(p) ~= "table" then fail("%s part %d is not a table", what, i) end
    if p.size ~= nil then
      if type(p.size) ~= "number" or p.size % 1 ~= 0 or p.size < Least then
        fail("%s part %d: size %s is not a whole number from %d", what, i, tostring(p.size), Least)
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
    if sizes[i] < Least then
      fail("%s part %d: %d cells, too small (%d at least)", what, i, sizes[i], Least)
    end
    out[i] = { at, sizes[i] }
    at = at + sizes[i]
    total = total + sizes[i]
  end
  if total ~= length then fail("%s: the parts take %d cells, not %d", what, total, length) end
  return out
end

local SplitFields = { cols = Any, rows = Any, size = Any, weight = Any }        -- (split checks them)
local PanelFields = { name = Text, title = Text, align = Align, widgets = Any, pad = whole(0), role = Text,
                      border = Border, accent = Colour, size = Any, weight = Any }
for _, key in ipairs(PanelColours) do PanelFields[key] = Colour end

local MaxDepth = 32             -- splits within splits (a tree that holds itself: an error)

local function place(node, x, y, w, h, out, path, depth)
  if type(node) ~= "table" then fail("%s is not a table", path) end
  if depth > MaxDepth then fail("%s: splits more than %d deep", path, MaxDepth) end
  if node.cols or node.rows then
    options(SplitFields, node, path)
    if node.cols and node.rows then fail("%s: cols or rows, not both", path) end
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

function M.named(name, default)
  Text(name, "named", "name")
  Colour(default, "named " .. name, "default")          -- (checked now)
  return setmetatable({ name = name, default = default }, Named)
end

local function has_named(v)
  if getmetatable(v) == Named then return true end
  if type(v) == "table" and getmetatable(v) == nil then
    for _, x in pairs(v) do if has_named(x) then return true end end
  end
  return false
end

-- v with each panels.named in it as the theme's colour now, a palette place
-- (tables with one copied)
local function resolve(v)
  if getmetatable(v) == Named then
    local names = theme and theme.names
    local c = names and names[v.name]
    if c == nil then c = v.default end
    return c ~= nil and screen.colour(c) or nil         -- (the theme's names are checked)
  end
  if not has_named(v) then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = resolve(x) end
  return out
end

-- A theme's sections, and the checks of their keys that are not colours
local PanelChecks = { border = Border, accent = Colour }
for _, key in ipairs(PanelColours) do PanelChecks[key] = Colour end
local OtherSections = { define = true, panels = true, roles = true }
local Sections = { panel = PanelChecks, keys = { release = Levels },
                   vu = { colours = Levels, dim = ColourList }, menu = {}, names = {} }

-- Raises if anything of the theme t (in use: its own colours defined) is
-- not valid
local function validate(t)
  local function section(s, where, checks)
    if s == nil then return end
    if type(s) ~= "table" then fail("theme: %s is not a table", where) end
    for k, v in pairs(s) do
      local check = checks[k]
      if not check and checks == PanelChecks then fail("theme: %s has no %s", where, tostring(k)) end
      (check or Colour)(v, "theme", where .. "." .. tostring(k))
    end
  end
  for name in pairs(t) do
    if not Sections[name] and not OtherSections[name] then fail("theme: no section %s", tostring(name)) end
  end
  for name, checks in pairs(Sections) do section(t[name], name, checks) end
  for _, group in ipairs { "panels", "roles" } do
    if t[group] ~= nil and type(t[group]) ~= "table" then
      fail("theme: %s is not a table", group)
    end
    for name, p in pairs(t[group] or {}) do
      section(p, group .. "." .. tostring(name), PanelChecks)
    end
  end
end

-- chain with entry (owner and what it is) in front, in place of its
-- owner's before
local function put_first(chain, entry)
  entry.owner = hooks.owner_now() or false
  entry.replaced = util.unstack(chain, entry.owner)
  return entry
end

-- The theme t (nil: none) in use, its colours defined, the last's given back
-- (a name both define keeps its palette place, recoloured: screen.define)
local function apply_theme(t, name)
  local next_names = t and type(t.define) == "table" and t.define or {}
  local kept = {}
  for _, n in ipairs(theme_defined) do
    if next_names[n] ~= nil then kept[#kept + 1], kept[n] = n, true else screen.undefine(n, false) end
  end
  theme_defined = kept
  theme, theme_name = t, name
  if not (t and t.define) then return true end
  if type(t.define) ~= "table" then
    apply_theme(nil)
    return nil, ("panels: theme %s: define is not a table"):format(name)
  end
  local names = {}
  for n in pairs(t.define) do names[#names + 1] = n end
  -- (the same places each time)
  table.sort(names, function(a, b) return tostring(a) < tostring(b) end)
  for _, n in ipairs(names) do
    local ok, place_or_err, why = pcall(screen.define, n, t.define[n], false)
    if not ok or not place_or_err then
      apply_theme(nil)
      return nil, ("panels: theme %s: %s"):format(name, tostring(ok and why or place_or_err))
    end
    if not kept[n] then theme_defined[#theme_defined + 1] = n end
  end
  return true
end

-- screen.reset forgot every colour defined: the theme's again (SC3: the
-- panels could not be shown after it, "fg theme_text is not a colour")
hooks.on("screen.reset", function()
  theme_defined = {}
  if theme then apply_theme(theme, theme_name) end
end, { name = "panels", owner = false })

-- The theme called name: its table and name, or nil and why
local function find_theme(name)
  if name == "default" then name = themes.Default end
  if type(themes[name]) == "table" then return themes[name], name end
  local names = {}
  for k, t in pairs(themes) do if type(t) == "table" then names[#names + 1] = k end end
  table.sort(names)
  return nil, ("panels: no theme %s (there are %s)"):format(tostring(name), table.concat(names, ", "))
end

-- The theme t in use, checked: true, or nil and why
local function try_theme(t, name)
  local ok, err = apply_theme(t, name)
  if not ok then return nil, err end
  ok, err = pcall(validate, t)
  if ok then return true end
  return nil, ("%s (theme %s)"):format(tostring(err), name)
end

-- The theme to use now in use: the last set, else while panels are shown
-- the setting's (screen.theme; one not there or not valid is a problem, told
-- once, and themes.Default is used), else none (its colours' palette places
-- are free)
local told                      -- the setting's name told of
local function use_theme(panels_shown)
  if themes_set then
    if theme ~= themes_set.theme then
      local ok, err = apply_theme(themes_set.theme, themes_set.name)
      if not ok then fault.warn("panels", err) end
    end
    return
  end
  if not panels_shown then apply_theme(nil) return end
  local name = config.get("screen.theme")
  local t, called = find_theme(name ~= "" and name or "default")
  if t and t == theme then return end
  local ok, err = t, called
  if t then ok, err = try_theme(t, called) end
  if not ok then
    if told ~= name then fault.warn("screen.theme", err) end
    told = name
    apply_theme(find_theme("default"))
  end
end

local show, relayout            -- (below: the panels laid out)

function M.theme()
  return theme_name
end

function M.set_theme(name)
  if name == nil then                           -- (the caller's gone)
    themes_set = util.unstack(themes_set, hooks.owner_now() or false)
    use_theme(shown ~= nil)
    if shown then return relayout("the theme before") end
    return true
  end
  local t, called = find_theme(name)
  if not t then return nil, called end
  name = called
  local was, was_name = theme, theme_name
  local ok, err = try_theme(t, name)
  local function put_back() apply_theme(was, was_name) end
  if not ok then
    put_back()
    if shown then relayout("the theme put back") end
    return nil, err
  end
  if shown then
    ok, err = relayout("the theme", put_back)
    if not ok then return nil, err end
  end
  themes_set = put_first(themes_set, { theme = t, name = name })
  return true
end

local widgets = require("panels.widgets").install(M, { themed = themed, resolve = resolve, has_named = has_named,
  theme_menu = function() return theme and theme.menu end })
local Widget, draw, tick = widgets.Widget, widgets.draw, widgets.tick

---------------------------------------------------------------------------
-- Panels

local Panel = {}
Panel.__index = Panel

-- (a panel of a layout since gone: the panel of its name now, if any)
function Panel:print(text, fg, key)
  local p = self
  if p.gone then
    p = shown and p.name and shown.by_name[p.name]
    if not p then return end
  end
  if p.disabled then return end
  if not p.log_pane then fail("panel %s has no log", p.name or "?") end
  p.log_pane:print(text, fg, nil, key)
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

-- A widget (and a row's parts) taken for this layout: raises if it is
-- already placed in it
local function claim(w, what, k)
  if w.built == build_id then fail("%s: widget %d is placed twice", what, k) end
  w.built = build_id
  for _, p in ipairs(w.parts or {}) do claim(p, what, k) end
end

-- A widget's colours taken, and where it is (for its reports)
local function prepare(w, panel)
  w.where = ("panels %s %s"):format(panel.called, w.called or w.kind)
  w.owner = hooks.owner_now()   -- (the layout's: hooks.call runs it as theirs)
  for k, v in pairs(w.given or {}) do w[k] = resolve(v) end
  if w.prepare then w.prepare(w, panel) end
  for _, p in ipairs(w.parts or {}) do prepare(p, panel) end
end

-- A panel placed at p: the panel, and its panes { field, spec } (field:
-- the panel's for the pane made: text_pane, log_pane, input_pane)
local function make(p, i)
  local spec = p.panel
  local called = tostring(spec.name or spec.title or i)
  local what = "panel " .. called
  options(PanelFields, spec, what)
  -- its colours: its own, the theme's for its name, for its role, else for
  -- every panel (themed); each with accent for border_fg and title_fg
  local from = { spec, theme and theme.panels and spec.name and theme.panels[spec.name],
                 theme and theme.roles and spec.role and theme.roles[spec.role],
                 theme and theme.panel }
  local function value(key)
    for k = 1, 4 do
      local t = from[k]
      local v = t and t[key]
      if v == nil and t and (key == "border_fg" or key == "title_fg") then v = t.accent end
      if v ~= nil then return v end
    end
    return themed("panel", key)
  end
  local panel = setmetatable({ name = spec.name, spec = spec, called = called, x = p.x, y = p.y,
                               w = p.w, h = p.h }, Panel)
  for _, key in ipairs(PanelColours) do panel[key] = resolve(Colour(value(key), what, key)) end
  panel.border = Border(value("border"), what, "border")
  local ix, iy, iw, ih = p.x + 1, p.y + 1, p.w - 2, p.h - 2
  local pad = util.clamp(floor(spec.pad or 1), 0, floor((iw - 1) / 2))          -- (a column left between)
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
    claim(wd, what, k)
    if logw then fail("%s: the log is its last widget", what) end
    if wd.fill then             -- (the menu: the rows left)
      if widgets[k + 1] then fail("%s: the %s is its last widget", what, wd.kind) end
      wd.rows = max(1, ih - row)
    end
    if wd.kind == "log" then
      logw = wd
      if wd.heading then
        local heading = M.label(wd.heading)
        prepare(heading, panel)
        panel.placed[#panel.placed + 1] = { w = heading, row = row }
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
    local lx, lw = ix + pad, iw - 2 * pad
    pane("log_pane", "log", { kind = "log", x = lx, y = iy + top, w = lw, h = ih - top - input,
                       level = logw.level, source = logw.source, wrap = logw.wrap,
                       source_width = logw.source_width })
    if logw.input then
      panel.console_view = logw.view
      pane("input_pane", "input", { kind = "text", x = lx, y = iy + ih - 1, w = lw, h = 1 })
    end
  end
  return panel, panes
end

-- The panels of tree within the margins, and their panes
local function build(tree)
  build_id = build_id + 1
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

-- A panel's frame and title: "Menu (stopped)", in the error colour, while a widget of it is
local function draw_frame(panel)
  local title = panel.spec.title
  if panel.stopped then title = (title or panel.spec.name or "") .. M.StoppedText
  elseif title and panel.disabled then title = title .. " (off)" end
  screen.box(panel.x, panel.y, panel.w, panel.h,
             { style = panel.border, fg = panel.border_fg, bg = panel.border_bg, join = false,
               title = title, align = panel.spec.align or "centre",
               title_fg = panel.stopped and panel.error or panel.title_fg })
end

local function is_stopped(w)
  if w.broken then return true end
  if w.parts then
    for _, p in ipairs(w.parts) do if is_stopped(p) then return true end end
  end
  return false
end

-- The title again, if a widget of the panel was stopped or goes on
local function look_at(panel)
  local stopped = false
  for _, pl in ipairs(panel.placed) do stopped = stopped or is_stopped(pl.w) end
  if stopped == (panel.stopped or false) then return end
  panel.stopped = stopped
  draw_frame(panel)
end

local function draw_widgets(panel, s)
  local width = panel.iw - 2 * panel.pad
  for _, pl in ipairs(panel.placed) do draw(pl.w, s, 0, pl.row, width) end
  look_at(panel)
end

-- Frames, titles and (on a panel with no text pane) the widgets, on the
-- background
-- (panels share no frame line: each drawn over what is there)
local function draw_background()
  for _, panel in ipairs(shown.list) do
    draw_frame(panel)
    local blank = (" "):rep(panel.iw)
    for r = 0, panel.ih - 1 do screen.text(panel.ix, panel.iy + r, blank, panel.fg, panel.bg) end
    if panel.background then draw_widgets(panel, panel.background) end
  end
end

-- The panels gone from the screen: not updated, the console and menu
-- views no longer theirs, nor the setting's theme in use (but if relaid:
-- others take their place)
local function forget(relaid)
  if task then task:cancel(); task = nil end
  screenconsole.attach(nil)
  menuview.set_views(0)
  if shown then
    for _, panel in ipairs(shown.list) do panel.gone = true end
  end
  shown = nil
  if not relaid then use_theme(false) end
end
function M.stop()
  local top = shown and screen.top_layout()
  forget()
  if top then screen.drop_layouts(function(e) return e == top end, true) end
end

-- Each widget's update, from where the last frame's stopped: a frame's
-- take StepMs at most together (many slow ones held up MIDI and the menus
-- a frame at a time, none slow enough alone to be stopped: SC6). A widget
-- passed over is given the time it missed when it runs.
local next_at = 1
local function step(ms, all_now)
  if not shown then return end
  local layout, all = shown, shown.updates
  local n = #all
  if n == 0 then return end
  for i = 1, n do all[i].owed = all[i].owed + ms end
  if next_at > n then next_at = 1 end
  local t0, done = fault.clock(), 0
  while done < n do
    local e = all[(next_at - 1 + done) % n + 1]
    done = done + 1
    local was = is_stopped(e.w)
    tick(e.w, e.s, e.owed)
    if is_stopped(e.w) ~= was then look_at(e.panel) end
    e.owed = 0
    if not all_now and fault.clock() - t0 > M.StepMs * 1000 and done < n then
      if not layout.warned then         -- (once a layout)
        layout.warned = true
        fault.warn("panels", ("widgets' updates took over %d ms in a frame: the rest wait for the next")
          :format(M.StepMs))
      end
      break
    end
  end
  next_at = (next_at - 1 + done) % n + 1
end

function M.update(frames)
  step((frames or 1) * 1000 / config.get("screen.fps"), true)   -- (every widget: no StepMs)
end

-- The task, at the frame rate: the time that passed since it last ran
local function arm()
  if task then task:cancel() end
  local last = sched.now()
  task = sched.every(1000 / config.get("screen.fps"), function()
    local now = sched.now()
    if not screen.blanked() then step(min((now - last) / 1000, MaxStepMs)) end  -- (black: no work)
    last = now
  end)
  -- (kept through a System Reset: the panels stay shown. Not timed as one, or the script's
  -- task would be stopped for one slow widget, all the others with it: tick times each)
  task.keep, task.timed = true, false
end

-- The panels of a layout just made on the screen, their frames drawn
local function take_on(list, by_name, tree, owner)
  forget(true)
  local updates = {}
  for _, panel in ipairs(list) do
    for field, index in pairs(panel.panes) do panel[field] = screen.pane(index) end
    if panel.text_pane then
      local s = surface(panel, panel.text_pane, panel.pad, 0)
      panel.surface = s
      for _, pl in ipairs(panel.placed) do
        if pl.w.update then updates[#updates + 1] = { w = pl.w, s = s, owed = 0, panel = panel } end
      end
    else
      panel.background = surface(panel, screen.background, panel.ix + panel.pad, panel.iy)
    end
  end
  shown = { list = list, by_name = by_name, panes = screen.panes, tree = tree, owner = owner,
            updates = updates }
  draw_background()
end

local function lay_out(tree, owner)
  if screen.size() == 0 then return nil, "panels: no screen" end
  local ok, list, panes, by_name = pcall(build, tree)
  if not ok then return nil, list end
  if #panes > config.platform.MaxPanes then
    return nil, ("panels: %d panes (a text pane for each panel whose widgets change, and one "
                 .. "for each log), %d at most"):format(#panes, config.platform.MaxPanes)
  end
  local taken, drawn, why
  local done, err = screen.set_panes(panes, {
    frames = function(on_screen)
      if not taken then                 -- (now that the panes are there)
        taken = true
        drawn, why = pcall(take_on, list, by_name, tree, owner)
      elseif shown and shown.panes == on_screen then draw_background() end
    end,
    covered = function() if not showing then forget() end end,  -- (showing: by panels again)
  })
  if not done then return nil, "screen: " .. err end    -- (the screen and the panels as they were)
  if not drawn then error(why, 0) end
  arm()
  -- the menu views (the keys work the menus as a view shows them:
  -- menukeys.lua; one too narrow to show any is none), the first console
  local views, first = 0, nil
  for _, panel in ipairs(list) do
    if panel.surface then draw_widgets(panel, panel.surface) end
    for _, pl in ipairs(panel.placed) do
      if pl.w.kind == "menu" and (pl.w.span or 0) >= MenuLeast then views = views + 1 end
    end
    first = first or (panel.input_pane and panel)
  end
  menuview.set_views(views)
  if first then screenconsole.attach(first) end
  return true
end

-- The panels laid out as tree, made as owner's (the task, the layout,
-- whoever's call it was: a relayout): true; or nil and why, and true after an
-- error once the layout is made: half of it is there, and screen.again() is due
show = function(tree, owner)
  if showing then return nil, "panels: shown again while being shown (from a widget?)" end
  showing = true
  local ok, done, err = hooks.as(owner, lay_out, tree, owner)
  showing = false
  if ok then return done, err end
  forget()
  local shown_ok, text = pcall(tostring, done)  -- (its __tostring may fail too)
  return nil, "panels: " .. (shown_ok and text or "an error that cannot be shown"), true
end

-- (tree shown, in the theme to use: there may have been no panels)
local function show_new(tree, owner)
  use_theme(true)
  local ok, err, broken = show(tree, owner)
  if not ok then use_theme(shown ~= nil) end
  return ok, err, broken
end

function M.show(tree)
  local owner = hooks.owner_now()
  return screen.put_layout { key = owner or false, owner = owner,
                             show = function() return show_new(tree, owner) end }
end

-- A page over the rest: it is its own entry of the screen's layouts
local Overlay = {}
Overlay.__index = Overlay

function M.overlay(keys)
  local o = setmetatable({ keys = keys, cover = true, is_open = false }, Overlay)
  o.key = o
  function o.show() return show_new(o.tree, nil) end
  function o.gone()
    o.is_open, o.tree = false, nil
    if keys then pckeyboard.leave(keys) end
  end
  return o
end

function Overlay:open(tree)
  local before = self.tree
  self.tree = tree
  local ok, err = screen.put_layout(self)
  if not ok then
    self.tree = self.is_open and before or nil
    return nil, err
  end
  self.is_open = true
  if self.keys then pckeyboard.take(self.keys) end
  return true
end

function Overlay:update(tree)
  if not self.is_open or self:shown() then return self:open(tree) end
  self.tree = tree              -- (shown once it is on top again)
  return true
end

function Overlay:close()
  if not self.is_open then return true end
  return screen.drop_layouts(function(e) return e == self end)
end

function Overlay:shown() return self.is_open and screen.top_layout() == self end

-- The panels shown, laid out again (for its owner), as reason says. If they cannot be: undo()
-- puts back what was changed, and they are laid out as before; with none it is reported
relayout = function(reason, undo)
  if not shown then return nil, "panels: none shown" end
  local ok, err, broken = show(shown.tree, shown.owner)
  if ok then return true end
  if undo then undo() else fault.warn("panels", ("%s (%s)"):format(tostring(err):gsub("^panels: ", ""), reason)) end
  if broken then screen.again() elseif undo then relayout(reason .. " put back") end
  return nil, err
end

function M.enabled(name)
  return off[name] == nil
end

function M.set_enabled(name, on)
  if type(name) ~= "string" then return nil, "panels: a panel's name is a string" end
  local before = off[name]
  if on then off[name] = nil else off[name] = put_first(before, {}) end
  if (before == nil) == (on and true or false) or not shown then return true end
  return relayout("the panel's switch", function() off[name] = before end)
end

function M.get(name)
  return shown and shown.by_name[name]
end

-- Each table widget of the panels shown (of the panel name, if given)
function M.page(pages, name)
  if type(pages) ~= "number" or pages % 1 ~= 0 or pages == 0 then
    return nil, "panels: pages is a whole number, not 0"
  end
  local any = false
  local function visit(w)
    if w.kind == "table" and w.n and w.n > w.lines_shown then  -- (its count at its last update)
      w.paged = (w.paged or 0) + pages
      w.since = w.every         -- (turned at the next frame)
      any = true
    end
    for _, p in ipairs(w.parts or {}) do visit(p) end
  end
  for _, panel in ipairs(shown and shown.list or {}) do
    if name == nil or panel.name == name then
      for _, pl in ipairs(panel.placed) do visit(pl.w) end
    end
  end
  if not any then return nil, "panels: no table to page" .. (name and (" in " .. name) or "") end
  return true
end

-- The actions: the tables shown, a page back (up) or on (down); amount
-- pages (default 1), times an encoder's steps. false (the key goes on to
-- its next use: actions.run) if nothing was paged
local function paging(sign)
  return function(amount, steps) return M.page(sign * (amount or 1) * (steps or 1)) or false end
end
actions.register("table_page_up", paging(-1), false)
actions.register("table_page_down", paging(1), false)

config.on_change({ "screen.margin_x", "screen.margin_y" }, function()
  if shown then relayout("the margins changed") end
end)
config.on_change("screen.theme", function()
  told = nil
  if themes_set or not shown then return end    -- (one set stands over it)
  use_theme(true)
  relayout("screen.theme changed")
end)
config.on_change("screen.fps", function()
  if shown then arm() end
end)

-- A script's panels, theme and panels switched off go with it: the theme
-- set before it is back, a panel is on once no other keeps it off
hooks.on_release("panels", function(owner)
  local changed = false
  for name, by in pairs(off) do
    off[name] = util.unstack(by, owner)
    changed = changed or off[name] == nil
  end
  local first = themes_set
  themes_set = util.unstack(first, owner)
  if themes_set ~= first then
    use_theme(shown ~= nil)
    changed = true
  end
  -- (its layout: screen.lua has the one before it back)
  if shown and shown.owner ~= owner and changed then relayout("its script went") end
end)

return M
