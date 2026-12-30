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
-- Widgets. Each draws only when what it shows changes (a value or a
-- table's cell: its value or colour, so a format is of the value alone);
-- fn is a function, called at the widget's rate (every, in ms; 0: every
-- frame). A source that fails shows "err" in the error colour (reported:
-- the menu's Problems). A widget whose drawing fails is stopped until the next layout,
-- one that is too slow (SlowMs) until it is quick enough again (RetryMs); the others go on, and
-- its panel's title has M.StoppedText after it, in the error colour (its
-- script is told, hooks.failed, but not unloaded for it). Options are
-- checked as a widget is made: one that is not known, or of the wrong
-- kind, raises; a number out of range is clamped. A widget goes in one
-- place in a layout. Times are in ms.
--   panels.label(text, { fg, align, width })   a row of text; width: the
--           widget's in a row. text { left, centre, right }: three, each at
--           its place (those at the sides left out where there is no room)
--   panels.gap(rows)                         blank rows (default 1)
--   panels.big_text(text, { font, smaller, fg, bg, align, width, gap, every, highlight })
--           large CP437 lettering. text is a string, number, or fn() returning
--           one (nil: blank). font: a bundled name (default "compact"), an
--           SD:/ path or a loaded screenfont. smaller: a list
--           of other fonts, no higher, for a text that does not fit in it: the first
--           it fits in, else the last, where it ends in "..". every: ms (default 80).
--           Returns nil and why when a font cannot be loaded.
--   panels.indicator(label, fn, { off_text, fg, bg, off_fg, off_bg, align, width,
--           font, every, highlight })
--           a badge: label when fn() is truthy, off_text otherwise (default:
--           label). The badge fills its width (or the space allotted to it).
--           By default it uses the panel's 'on' colour as the lit background.
--           font: optional large lettering as in panels.big_text. nil, why if
--           the font cannot be loaded.
--   highlight = { when, fg, bg, period } for either widget: while when()
--           is truthy, highlight in these colours (default: swap fg and bg).
--           With no when, highlight big text whenever shown or a badge when lit.
--           period in ms: omit for steady highlight, otherwise alternate
--           highlighted and normal colours, half a period each. The highlighted
--           phase comes first whenever the condition turns on.
--   panels.picture(art, { align, recolour })   a picture (screen.picture's
--           table, or its path), as many rows as it has, cut at the
--           panel's width; align "left" (default), "centre" or "right".
--           Its black background is the panel's; recolour maps its palette
--           places to others (fg and bg), e.g. { [15] = 208, [7] = 130 }
--           to tint a white picture with a theme's colours. nil and why
--           for a picture that cannot be read or is not one
--   panels.scroller(art, { rows, speed, loop, gap, pause, align, recolour,
--           every })
--           a picture (as panels.picture's, of any height) scrolled up
--           through rows rows of the panel, speed rows of it a second
--           (default 4; below 0: down). loop true (default): round and
--           round, gap blank rows (default 0; as many as rows: it comes in
--           from nothing) after its last; "bounce": to its end and back;
--           false: once. pause: ms it stands still at the start, and at
--           each round or end. It scrolls by whole cells. w.speed may be
--           changed as it runs. nil and why as panels.picture
--   panels.value(label, fn, { width, label_width, fg, format, colours, fg_fn,
--           every })
--           "label value": fn() -> the value, shown by format (a string
--           for string.format, or a function) in fg; colours a list of
--           { up to, colour }, the first the value is at most (for
--           numbers); or fg_fn: fn() -> its colour now (a panels.named
--           too), or nil (fg). The label takes label_width columns (default: its
--           length and a space); width: the widget's in a row. every
--           default 160
--   panels.indicators(items, { columns, column_width, label_width, heading, char, on, off,
--           active, hold, every, there_every })
--           items { { label, fn [, busy] }, ... }: the label and a square, lit while
--           fn() is true, or for hold ms (default 200) from when a number
--           fn() gives changes (a count of events). With busy, a function
--           of the same kind: while fn's is lit, in the active colour as
--           busy() says (a thing there; and in use). In columns of
--           column_width cells, or in one row, the squares of a column
--           lined up after its longest label (or label_width columns
--           from its left, as a value's); heading after them, in the
--           labels' colour. char: another character for the square ("♥"),
--           one of code page 437's. there_every: ms between the calls of fn for the
--           items with a busy (default: every), if it is the slower to ask
--   panels.channels(fn, { heading, char, on, off, hold, every })
--           16 squares under 123456789ABCDEFG: fn(ch) for ch 1-16, as an
--           indicator's (char too); heading (a string or a list, a line
--           each) beside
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
--   panels.bar(label, fn, { min, max, format, fg, fg_fn, inline, every })
--           the label, then under it [█████24%░░░░] (one row with
--           inline = true; the bar alone if the label is ""): fn() -> a
--           value; format as value's (default: a percentage of min-max),
--           but asked for its text at each update; fg_fn as value's (the
--           rest of the bar is then in the panel's off colour);
--           every default 60
--   panels.table(columns, { count, lines, page, hold, range, row_fg, every })
--           a row for each of count (a number, or fn() -> it), its cells
--           from columns { { heading, fn, width, align, format, colours,
--           fg }, ... }: fn(i) -> row i's value, shown as a value's (format,
--           colours, fg); width its cells (default: an equal share of what
--           the others leave), a space between columns; the headings in a
--           row above, in the labels' colour (if any column has one).
--           lines: the rows shown (default: the rows left; then it is the
--           panel's last widget); more than fit are shown a page at a time,
--           as paged (panels.page), or the next every page ms (default 0:
--           only as paged; paged by hand, it stays for hold ms, default
--           30000, before it goes on). row_fg: fn(i) -> a colour for every
--           cell of row i (but an error's; a panels.named too), or nil (each
--           its own). range:
--           a format of the first row up, the last and count ("%d-%d/%d"),
--           shown at the right of the headings' row while paged (a table
--           with no headings, or a format that does not take three
--           numbers, is refused). every default 250
--   panels.keys({ first, last, rows, source, tgs, channel, white, black,
--           gap, down, black_down, held, black_held, release, every })
--           a keyboard, notes first-last (default 21-108: a piano's 88),
--           in rows (default 2, 8 at most) as a piano (each white key 2
--           columns or more, the black keys in the rows above the lowest),
--           or in one row (a key a column, or more); each key's colour its
--           note's state: not playing (white, black), its key down (down),
--           held by a pedal (held), sounding after its key came up
--           (release: a list of { level up to (0-255), colour }). Its notes
--           from source, or else panels.notes{ tgs, channel } (not both)
--   panels.notes({ tgs, channel })           a keys widget's source: the
--           TGs in the list tgs (or a function giving it), or those on MIDI
--           channel channel (or in omni), or every TG (md_tg_notes)
--   panels.row(widget, ...)                  widgets side by side, each
--           its own width (or an equal share); not a menu or a log
--   panels.menu({ inline, refresh, colours... })   the rows left: the menus
--           as an outline (menuview.lua: its Theme's names for colours),
--           redrawn as the menus change, and every refresh ms (default
--           330) for values changed from elsewhere; inline: each value
--           beside its label, not under it. The panel's last widget
--   panels.console(o)                        a log (as panels.log's o) with
--           an input row under it: the screen's Lua console
--           (screenconsole.lua), focused with F12. The panel's last widget.
--           view = true: the one over the whole screen (consoleview.lua)
--   panels.log({ heading, level, source, wrap, source_width })   the rows
--           left: a log pane (level "none" by default: only what is
--           printed to it, panel:print(text, fg, key): key as pane:print's);
--           heading a row above it; source_width as a screen pane's
--
-- A panel takes a text pane only if it has a widget that changes, and a
-- log pane for its log; frames, titles and fixed widgets are drawn on the
-- background (screen.layout's hook), so they cost no pane. A screen has
-- config.platform.MaxPanes panes at most.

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
local screenfont = require "screenfont"
local menuview = require "menuview"
local screenconsole = require "screenconsole"
local pckeyboard = require "pckeyboard"
local actions = require "actions"
require "menukeys"              -- (the PC keyboard's keys on the menus a view shows)

local floor, max, min = math.floor, math.max, math.min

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

local Square = screen.raw(screen.Square)
local Full, Half = screen.Glyphs.full, screen.Glyphs.half      -- █ ▌ (the meters and the keys)
local HalfRaw = screen.raw(Half)
local Borders = { single = true, double = true }
local Aligns = screen.Aligns
local PanelColours = { "fg", "bg", "label", "on", "off", "active", "error", "border_fg", "border_bg",
                       "title_fg" }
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

local function fail(fmt, ...)
  error("panels: " .. fmt:format(...), 0)
end

---------------------------------------------------------------------------
-- Options. Each check takes a value given (what and key name it in an
-- error) and returns it as it is kept: a number clamped, a colour as its
-- palette place; it raises for a value of the wrong kind.

local function bad(what, key, v, kind)
  fail("%s: %s %s is not %s", what, key, tostring(v), kind)
end

local function number(lo, hi, whole)
  hi = hi or math.huge
  return function(v, what, key)
    if type(v) ~= "number" or v ~= v then bad(what, key, v, "a number") end
    return util.clamp(whole and floor(v) or v, lo, hi)
  end
end
local function whole(lo, hi) return number(lo, hi, true) end
local Ms = number(0)

-- A colour the theme names (panels.named): kept as it is, its place looked
-- up at each layout (resolve)
local Named = {}

local function Colour(v, what, key)
  if v == nil or getmetatable(v) == Named then return v end
  local ok, n = pcall(screen.colour, v)
  if not ok then bad(what, key, v, "a colour") end
  return n
end

local function kind_of(t, name)
  return function(v, what, key)
    if type(v) ~= t then bad(what, key, v, name) end
    return v
  end
end
local Text, Fn, Bool = kind_of("string", "text"), kind_of("function", "a function"),
                       kind_of("boolean", "true or false")
local function Any(v) return v end         -- (the screen checks it, as the layout is made)

local function Align(v, what, key)
  if not Aligns[v] then bad(what, key, v, "left, centre or right") end
  return v
end

local function Border(v, what, key)
  if not Borders[v] then bad(what, key, v, "single or double") end
  return v
end

local function Lines(v, what, key)            -- text, or a list of lines
  if type(v) == "table" then
    for i, l in ipairs(v) do Text(l, what, key .. " " .. i) end
    return v
  end
  return Text(v, what, key)
end

local function Char(v, what, key)             -- one character, as its cell
  local c = screen.cells(Text(v, what, key))
  if #c ~= 1 then bad(what, key, v, "one character") end
  return screen.raw(c)
end

local function Loop(v, what, key)
  if type(v) ~= "boolean" and v ~= "bounce" then bad(what, key, v, "true, false or bounce") end
  return v
end

local function Tgs(v, what, key)              -- a list of TGs, or a function giving it
  if type(v) ~= "table" and type(v) ~= "function" then bad(what, key, v, "a list of TGs") end
  return v
end

local function ColourList(v, what, key)
  if type(v) ~= "table" then bad(what, key, v, "a list of colours") end
  local out = {}
  for i, c in ipairs(v) do out[i] = Colour(c, what, key .. " " .. i) end
  return out
end

local function Levels(v, what, key)           -- { { up to, colour }, ... }
  if type(v) ~= "table" or #v == 0 then bad(what, key, v, "a list of { up to, colour }") end
  local out = {}
  for i, c in ipairs(v) do
    if type(c) ~= "table" or type(c[1]) ~= "number" then
      bad(what, key .. " " .. i, c, "{ up to, colour }")
    end
    out[i] = { c[1], Colour(c[2], what, key .. " " .. i) }
  end
  return out
end

local function Recolour(v, what, key)        -- { [place] = colour }
  if type(v) ~= "table" then bad(what, key, v, "a table of palette places") end
  local out = {}
  for k, c in pairs(v) do
    if type(k) ~= "number" or k % 1 ~= 0 or k < 0 or k >= screen.PaletteSize then
      bad(what, key, k, "a palette place")
    end
    out[k] = Colour(c, what, key)
  end
  return out
end

-- o checked against spec (name -> check, or { check, default }): a table
-- of the values, the defaults filled in
local function options(spec, o, what)
  if o ~= nil and type(o) ~= "table" then bad(what, "options", o, "a table") end
  local out = {}
  for k, v in pairs(o or {}) do
    local check = spec[k]
    if not check then fail("%s: no option %s", what, tostring(k)) end
    out[k] = (type(check) == "table" and check[1] or check)(v, what, tostring(k))
  end
  for k, check in pairs(spec) do
    if out[k] == nil and type(check) == "table" then out[k] = check[2] end
  end
  return out
end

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

---------------------------------------------------------------------------
-- Widgets. Each kind (Kinds) has its options and functions: draw(w, s,
-- col, row, width) (s the surface: s:put(col, row, text, fg, bg) in the
-- panel's inside) and, if it changes, update(w, s, ms): drawing only what
-- changed, ms since its last update (0: just drawn); prepare(w, panel), if
-- it has one, takes its colours as a layout is made.

local Widget = {}
Widget.__index = Widget
local Kinds = {}

local function kind(name, spec)
  local k = { options = spec or {} }
  Kinds[name] = k
  return k
end

-- A widget of kind name: its options o checked (what: in an error), its
-- own fields
local function widget(name, o, fields, what)
  local k = Kinds[name]
  local w = options(k.options, o, what or name)
  local given = {}              -- (the options with a panels.named: resolved at each layout)
  for key, v in pairs(w) do if has_named(v) then given[key] = v end end
  w.given = next(given) and given
  for key, v in pairs(fields) do w[key] = v end
  w.kind, w.since = name, 0
  w.draw, w.update, w.prepare = k.draw, k.update, k.prepare
  return setmetatable(w, Widget)
end

local function draw_now(w, s, col, row, width)
  w.draw(w, s, col, row, width)
  if w.update then w.update(w, s, 0) end
end

-- A widget that throws (an option or a value its drawing cannot take) is stopped until the
-- panels are laid out again, one that is too slow until a try again (w.retry: the ms to it) is
-- quick: the others go on. Its drawing runs as the layout's owner's (w.owner), its
-- script told of a failure (w.timed false: hooks.call does not time it;
-- tick times its updates)
local function draw(w, s, col, row, width)
  w.row, w.broken, w.slow, w.timed, w.retry, w.try_every = row, nil, nil, false, nil, nil
  if not hooks.call(w, w.where, draw_now, w, s, col, row, width) then w.broken = true end
end

-- w's update, if every ms have passed
local function tick(w, s, ms)
  if w.broken and not w.retry or ms <= 0 then return end
  w.since = w.since + ms
  if w.since < (w.retry or w.every) then return end
  local t0 = fault.clock()
  -- (fault.call, not hooks.call: no garbage each frame; the task runs as
  -- the layout's owner's already)
  local ok = fault.call(w.where, w.update, w, s, w.since)
  w.since = 0
  local why
  if ok and w.retry then                -- (tried again. Too slow still: said already)
    if fault.clock() - t0 > M.SlowMs * 1000 then
      w.try_every = min(2 * w.try_every, max(M.RetryMost, M.RetryMs))
      w.retry = w.try_every
    else w.broken, w.retry = nil, nil end
    return
  end
  w.retry = nil
  if not ok then
    why = "its update failed"
  elseif not w.parts and fault.slow(w, fault.clock() - t0, M.SlowMs) then      -- (a row's parts: each its own)
    why = ("stopped: its update took over %d ms, %d times in a row"):format(M.SlowMs,
                                                                            fault.SlowTimes)
    fault.report(w.where, why)
    w.try_every = M.RetryMs
    w.retry = w.try_every
  end
  if why then
    w.broken = true
    if w.owner then hooks.failed(w.owner, ("%s: %s"):format(w.where, why)) end
  end
end

-- fn(...) safely: its value, or nil and "err" (the error reported)
local function call(w, fn, ...)
  local ok, v = fault.call(w.where, fn, ...)
  if ok then return v end
  return nil, "err"
end

local indent = screen.indent             -- the columns before a thing n wide, aligned in width

-- text as width cells, aligned; what is cut ends in M.Cut, where there is room for more than that
local function fit(text, width, align)
  width = max(0, width)
  if #text > 4 * width then text = text:sub(1, 4 * width) end     -- (a cell: 4 bytes at most)
  local s = screen.cells(text)
  if #s > width and width >= M.CutLeast then return screen.raw(s:sub(1, width - 1) .. M.Cut) end
  if #s >= width then return screen.raw(s:sub(1, width)) end
  local l = indent(#s, width, align)
  return screen.raw((" "):rep(l) .. s .. (" "):rep(width - #s - l))
end

-- Things side by side in width columns from col, gap between them: each its own width, or an
-- equal share of what the others leave. Where each is, its columns (cut at the edge: 0, none),
-- and the column after them all
local function side_by_side(things, col, width, gap)
  local fixed, free = gap * (#things - 1), 0
  for _, t in ipairs(things) do
    if t.width then fixed = fixed + t.width else free = free + 1 end
  end
  local share = free > 0 and floor(max(0, width - fixed) / free) or 0
  local at, span, x = {}, {}, col
  for i, t in ipairs(things) do
    local own = t.width or share
    at[i], span[i] = x, max(0, min(own, col + width - x))
    x = x + own + gap
  end
  return at, span, x
end

local Label = kind("label", { fg = Colour, align = Align, width = whole(1) })
function M.label(text, o)
  if type(text) ~= "table" then return widget("label", o, { rows = 1, text = tostring(text) }) end
  return widget("label", o, { rows = 1, text = tostring(text[2] or ""),
                              left = tostring(text[1] or ""), right = tostring(text[3] or "") })
end
function Label.draw(w, s, col, row, width)
  s:put(col, row, fit(w.text, width, w.left and "centre" or w.align), w.fg)
  if not w.left then return end
  local side = max(#screen.cells(w.left), #screen.cells(w.right))
  if #screen.cells(w.text) + 2 * (side + 1) > width then return end
  s:put(col, row, w.left, w.fg)
  s:put(col + width - #screen.cells(w.right), row, w.right, w.fg)
end

local function Highlight(v, what, key)
  if type(v) ~= "table" then bad(what, key, v, "a table") end
  return options({ when = Fn, fg = Colour, bg = Colour, period = number(400, 60000) },
                 v, what .. " highlight")
end

local function highlighted(w, ms, active, fg, bg)
  local h = w.highlight
  if h and h.when then active = call(w, h.when) end
  if not h or not active then
    w.phase = nil
    return fg, bg
  end
  if h.period then
    w.phase = w.phase and (w.phase + ms) % h.period or 0
    if w.phase >= h.period / 2 then return fg, bg end
  end
  return h.fg or bg, h.bg or fg, true
end

local function text_place(w, col, width)
  w.at, w.span = col, min(w.width or width, width)
  w.phase, w.last_text, w.last_fg, w.last_bg, w.last_ink = nil, nil, nil, nil, nil
end

-- The widget's font fixes its height before the layout is made.
local function set_font(w, name)
  local font, why = screenfont.load(name)
  if not font then return nil, why end
  w.font, w.rows = font, font.height
  return w
end

local function draw_text(w, s, text, fg, bg, ink)
  if text == w.last_text and fg == w.last_fg and bg == w.last_bg and ink == w.last_ink then
    return
  end
  w.last_text, w.last_fg, w.last_bg, w.last_ink = text, fg, bg, ink
  if not w.font then
    s:put(w.at, w.row, fit(text, w.span, w.align), fg, bg)
    return
  end
  local o = { width = w.span, height = w.rows, gap = w.gap, align = w.align, fg = ink, default_fg = fg, bg = bg, more = ".." }
  local art, why = screenfont.render(w.font, text, o)
  for _, font in ipairs(w.smaller or {}) do
    if art and art.cut then art, why = screenfont.render(font, text, o) end
  end
  if not art then fail("%s: %s", w.kind, why) end
  screen.blit(s.pane, s.ox + w.at, s.oy + w.row, art)
end

local BigText = kind("big_text", {
  font = Any, smaller = Any, fg = Colour, bg = Colour, align = Align, width = whole(1),
  gap = whole(0, 32), every = { Ms, 80 }, highlight = Highlight,
})

function M.big_text(text, o)
  local source = type(text)
  if source ~= "string" and source ~= "number" and source ~= "function" then
    bad("big_text", "text", text, "text, a number or a function")
  end
  local w = widget("big_text", o, { text = text })
  if source == "function" then w.fn = text end
  if not w.fn and not w.highlight then w.update = nil end
  local why
  w, why = set_font(w, w.font or "compact")
  if not w or not w.smaller then return w, why end
  if type(w.smaller) ~= "table" then bad("big_text", "smaller", w.smaller, "a list of fonts") end
  local fonts = {}
  for i, name in ipairs(w.smaller) do
    fonts[i], why = screenfont.load(name)
    if not fonts[i] then return nil, why end
    if fonts[i].height > w.rows then return nil, ("big_text: smaller: font %d is higher than the first"):format(i) end
  end
  w.smaller = fonts
  return w
end

function BigText.draw(w, s, col, row, width)
  text_place(w, col, width)
  if not w.update then draw_text(w, s, w.text, w.fg or s.fg, w.bg or s.bg, w.fg) end
end

function BigText.update(w, s, ms)
  local text, err = w.text, nil
  if w.fn then text, err = call(w, w.fn) end
  local fg, bg, active = w.fg or s.fg, w.bg or s.bg, false
  if err then fg = s.error
  else fg, bg, active = highlighted(w, ms, true, fg, bg) end
  draw_text(w, s, err and "ERR" or text or "", fg, bg, (active or err) and fg or w.fg)
end

local Indicator = kind("indicator", {
  off_text = Text, fg = Colour, bg = Colour, off_fg = Colour, off_bg = Colour, font = Any,
  align = { Align, "centre" }, width = whole(1), every = { Ms, 80 }, highlight = Highlight,
})

function M.indicator(label, fn, o)
  local what = "indicator " .. tostring(label)
  local w = widget("indicator", o, { rows = 1, text = tostring(label), fn = Fn(fn, what, "fn") }, what)
  if w.font then return set_font(w, w.font) end
  return w
end

function Indicator.draw(w, s, col, row, width) text_place(w, col, width) end

function Indicator.update(w, s, ms)
  local on, err = call(w, w.fn)
  local text = err and "ERR" or (not on and w.off_text) or w.text
  local fg, bg
  if err then fg, bg = s.error, s.bg
  elseif on then fg, bg = w.fg or s.bg, w.bg or s.on
  else fg, bg = w.off_fg or s.off, w.off_bg or s.bg end
  if not err then fg, bg = highlighted(w, ms, on, fg, bg) end
  draw_text(w, s, text, fg, bg, fg)
end

local Gap = kind("gap")
function M.gap(rows)
  return widget("gap", nil, { rows = rows and whole(1)(rows, "gap", "rows") or 1 })
end
function Gap.draw() end

-- A picture's (screen.picture's table or its path) cells as w's: true, or nil and why
local function art_of(w, art)
  if type(art) == "string" then
    local t, err = screen.picture(art)
    if not t then return nil, ("panels: %s %s: %s"):format(w.kind, art, tostring(err)) end
    art = t
  elseif type(art) ~= "table" then
    bad(w.kind, "art", art, "a picture or its path")
  end
  local per, cols = screen.art(art)
  if not per then return nil, ("panels: %s: %s"):format(w.kind, cols) end
  if #art.rows == 0 then return nil, ("panels: %s: no rows"):format(w.kind) end
  w.per, w.cols, w.lines = per, cols, art.rows          -- (per: attribute bytes a cell)
  return true
end

-- Row i of w's picture, n cells at most, as screen.blit takes it (colours = 256),
-- recoloured
local function art_row(w, i, n, bg)
  local chars, attrs = w.lines[i][1], w.lines[i][2]
  local map, a, char, cut = w.recolour or {}, {}, string.char, min(#chars, n)
  for k = 1, cut do
    local f, b
    if w.per == 1 then
      local x = attrs:byte(k)
      f, b = x % 16, floor(x / 16)
    else
      f, b = attrs:byte(2 * k - 1), attrs:byte(2 * k)
    end
    a[2 * k - 1], a[2 * k] = char(map[f] or f), char(b ~= 0 and (map[b] or b) or bg)
  end
  return { chars:sub(1, cut), table.concat(a) }         -- (black: the panel's background)
end

local Picture = kind("picture", { align = Align, recolour = Recolour })
function M.picture(art, o)
  local w = widget("picture", o, {})
  local ok, why = art_of(w, art)
  if not ok then return nil, why end
  w.rows = #w.lines
  return w
end
-- (its cells made again only when the panel's background or the width
-- changes, or at a layout: the theme's colours)
function Picture.prepare(w) w.art = nil end
function Picture.draw(w, s, col, row, width)
  local at = indent(w.cols, width, w.align)
  local n = width - at
  if not w.art or w.art_bg ~= s.bg or w.art_n ~= n then
    local out = {}
    for i = 1, #w.lines do out[i] = art_row(w, i, n, s.bg) end
    w.art, w.art_bg, w.art_n = { colours = 256, rows = out }, s.bg, n
  end
  screen.blit(s.pane, s.ox + col + at, s.oy + row, w.art)
end

-- A picture scrolled through rows rows. Its rows' cells are made as each is first
-- up (a tall picture's all at once would hold up the main loop) and kept; a
-- step makes no garbage, and C++ draws the cells that changed
local Scroller = kind("scroller", { rows = whole(1), speed = { number(-1000, 1000), 4 },
                                    loop = { Loop, true }, gap = { whole(0), 0 },
                                    pause = { Ms, 0 }, align = Align, recolour = Recolour,
                                    every = { Ms, 0 } })
function M.scroller(art, o)
  local w = widget("scroller", o, {})
  if not w.rows then fail("scroller: rows: how many it shows") end
  local ok, why = art_of(w, art)
  if not ok then return nil, why end
  -- pos: the row of the picture at the top, from 0, in fractions of one
  w.total = #w.lines + w.gap                    -- (round and round: the rows till the first again)
  w.last = max(0, #w.lines - w.rows)            -- (from end to end: the last pos)
  w.pos, w.way, w.wait = (w.loop ~= true and w.speed < 0) and w.last or 0, 1, w.pause
  return w
end
function Scroller.prepare(w) w.made = nil end
function Scroller.draw(w, s, col, row, width)
  local at = indent(w.cols, width, w.align)
  local n = min(width - at, w.cols)
  if not w.made or w.made_bg ~= s.bg or w.made_n ~= n then
    w.made, w.made_bg, w.made_n = {}, s.bg, n
    w.blank = { (" "):rep(n), string.char(0, s.bg):rep(n) }
    w.view = { colours = 256, rows = {} }
  end
  w.at, w.top = col + at, nil
end
-- Row i of the picture, as wide as the scroller: it covers the one before
local function scroller_row(w, i)
  local r = w.made[i]
  if not r then
    r = art_row(w, i, w.made_n, w.made_bg)
    local short = w.made_n - #r[1]
    if short > 0 then
      r = { r[1] .. w.blank[1]:sub(1, short), r[2] .. w.blank[2]:sub(1, 2 * short) }
    end
    w.made[i] = r
  end
  return r
end
local Near = 1e-6               -- (frames' fractions of a ms do not add up exactly)
-- pos after ms: the wait at an end first (pause)
local function scroll(w, ms)
  if w.wait > Near then
    w.wait = w.wait - ms
    if w.wait > Near then return end
    ms = max(0, -w.wait)
  end
  w.wait = 0
  local by = w.speed * w.way * ms / 1000
  if by == 0 then return end
  local was = w.pos
  local pos = was + by
  if w.loop == true then
    -- round to the first row again: there it waits (from 0 back is a round begun)
    local round = pos >= w.total - Near or by < 0 and was > Near and pos <= Near
    pos = pos % w.total
    if round and w.pause > 0 then pos, w.wait = 0, w.pause end
  elseif by < 0 and pos <= Near or by > 0 and pos >= w.last - Near then
    pos = by < 0 and 0 or w.last
    if w.loop == "bounce" then w.way, w.wait = -w.way, w.pause end
  end
  w.pos = pos
end
function Scroller.update(w, s, ms)
  scroll(w, ms)
  local top = floor(w.pos + Near)
  if top == w.top then return end
  w.top = top
  local rows, lines = w.view.rows, #w.lines
  for r = 1, w.rows do
    local i = top + r
    if w.loop == true then i = (i - 1) % w.total + 1 end
    rows[r] = i <= lines and scroller_row(w, i) or w.blank
  end
  screen.blit(s.pane, s.ox + w.at, s.oy + w.row, w.view)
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

local function Format(v, what, key)
  if type(v) ~= "string" and type(v) ~= "function" then
    bad(what, key, v, "a format or a function")
  end
  return v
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

-- Cells (a value's, a table's): each keeps the value it shows (shown[k],
-- shown_fg[k]), so one that has not changed is neither formatted nor drawn
-- (a format depends on the value alone)
local Unset = {}                -- (a cell to draw again: no value is this)
local Failed = {}               -- (a cell showing its source's error)

-- Cell k of w: v (or err) at (x, y), span cells wide, as o (format,
-- colours, fg, align) has it, if it changed
local function cell(w, s, o, k, v, err, x, y, span, row_fg)
  local fg = err and s.error or row_fg or colour_of(o.colours, v, o.fg)
  local now = err and Failed or v
  if now == w.shown[k] and fg == w.shown_fg[k] then return end
  w.shown[k], w.shown_fg[k] = now, fg
  s:put(x, y, fit(err or format_value(o, v), span, o.align), fg)
end

-- The colour a widget's fg_fn gives now, or nil (none, or it failed)
local function colour_now(w)
  local c = w.fg_fn and call(w, w.fg_fn) or nil
  if getmetatable(c) == Named then c = resolve(c) end
  return c
end

local Value = kind("value", { width = whole(1), label_width = whole(0), fg = Colour,
                              format = Format, colours = Levels, fg_fn = Fn,
                              every = { Ms, 160 } })
function M.value(label, fn, o)
  local what = "value " .. tostring(label)
  return widget("value", o, { rows = 1, label = tostring(label), fn = Fn(fn, what, "fn") }, what)
end
function Value.draw(w, s, col, row, width)
  local lw = min(w.label_width or (#screen.cells(w.label) + 1), width)
  s:put(col, row, fit(w.label, lw), s.label)
  w.at, w.vw, w.shown, w.shown_fg = col + lw, width - lw, { Unset }, {}
end
function Value.update(w, s)
  if w.vw == 0 then return end
  local v, err = call(w, w.fn)
  cell(w, s, w, 1, v, err, w.at, w.row, w.vw, colour_now(w))
end

-- Indicators and channels: squares, each with its state { count, left
-- (ms it stays lit), shown (its colour drawn) }

local function lit(w, st, v, ms)
  if type(v) ~= "number" then return v and true or false end
  st.left = max(0, (st.left or 0) - ms)
  if v == v then                                -- (NaN: no change)
    if st.count ~= nil and v ~= st.count then st.left = w.hold end
    st.count = v
  end
  return st.left >= 1           -- (frames' fractions of a ms do not add up exactly)
end

-- Square i (or the widget's char) at (col, row): lit by v, or in the error colour; busy: in the
-- active one; drawn if changed
local function light(w, s, i, col, row, ms, v, err, busy)
  local st = w.state[i]
  local on = not err and lit(w, st, v, ms)
  local fg = err and s.error or on and busy and (w.active or s.active)
             or on and (w.on or s.on) or (w.off or s.off)
  if fg ~= st.shown then
    st.shown = fg
    s:put(col, row, w.char or Square, fg)
  end
end

local function squares(n)
  local state = {}
  for i = 1, n do state[i] = {} end
  return state
end

local function unshown(w)
  for _, st in ipairs(w.state) do st.shown = nil end
end

local Indicators = kind("indicators", { columns = whole(1), column_width = whole(1),
                                        label_width = whole(1),
                                        heading = Text, char = Char, on = Colour, off = Colour,
                                        active = Colour, there_every = { Ms, 0 },
                                        hold = { Ms, 200 }, every = { Ms, 0 } })
function M.indicators(items, o)
  if type(items) ~= "table" or #items == 0 then bad("indicators", "items", items, "a list") end
  for i, it in ipairs(items) do
    if type(it) ~= "table" then bad("indicators", "item " .. i, it, "{ label, fn }") end
    Fn(it[2], "indicators " .. tostring(it[1]), "fn")
    if it[3] ~= nil then Fn(it[3], "indicators " .. tostring(it[1]), "busy") end
  end
  local w = widget("indicators", o, { items = items, state = squares(#items) })
  w.columns = min(w.columns or #items, #items)
  w.rows = math.ceil(#items / w.columns)
  return w
end
function Indicators.draw(w, s, col, row, width)
  local cell = w.column_width
  if not cell then
    cell = 0
    for _, it in ipairs(w.items) do
      cell = max(cell, (w.label_width or #screen.cells(it[1])) + 2)
    end
  end
  -- the squares in a column lined up: after its longest label
  local longest = {}
  for i, it in ipairs(w.items) do
    local k = (i - 1) % w.columns
    longest[k] = max(longest[k] or 0, #screen.cells(it[1]))
  end
  w.spots = {}
  for i, it in ipairs(w.items) do
    local k = (i - 1) % w.columns
    local r = row + floor((i - 1) / w.columns)
    local c = col + k * cell
    local at = min(c + (w.label_width or longest[k]), col + width - 1)
    if at > c then
      s:put(c, r, screen.raw(screen.cells(it[1]):sub(1, min(at - c, longest[k]))), s.label)
      w.spots[i] = { at, r }
    end
  end
  if w.heading then
    local hc = col + w.columns * cell
    if hc < col + width then s:put(hc, row, fit(w.heading, col + width - hc), s.label) end
  end
  unshown(w)
  w.ask_in = 0
end
function Indicators.update(w, s, ms)
  w.ask_in = w.ask_in - ms
  local ask = w.ask_in <= 0             -- (fn of the items with a busy: there_every)
  if ask then w.ask_in = w.there_every end
  for i, it in ipairs(w.items) do
    local at, st = w.spots[i], w.state[i]
    if at then
      local busy = false
      if ask or not it[3] then st.v, st.err = call(w, it[2]) end
      if it[3] then
        local b, err = call(w, it[3])
        st.busy = st.busy or {}
        busy = lit(w, st.busy, b, ms)   -- (always asked: its count kept up)
        st.err = st.err or err
      end
      light(w, s, i, at[1], at[2], ms, st.v, st.err, busy)
    end
  end
end

local Names = "123456789ABCDEFG"        -- the MIDI channels

local Channels = kind("channels", { heading = Lines, char = Char, on = Colour, off = Colour,
                                    hold = { Ms, 200 }, every = { Ms, 0 } })
function M.channels(fn, o)
  return widget("channels", o, { fn = Fn(fn, "channels", "fn"), rows = 2,
                                 state = squares(#Names) })
end
function Channels.draw(w, s, col, row, width)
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
end
function Channels.update(w, s, ms)
  for ch = 1, w.n do
    local v, err = call(w, w.fn, ch)
    light(w, s, ch, w.at + ch - 1, w.row + 1, ms, v, err)
  end
end

local Vu = kind("vu", { range = { number(1), 48 }, colours = Levels, dim = ColourList,
                        attack = { Ms, 0 }, release = { number(0.1), 20 }, hold = { Ms, 1000 },
                        peak_release = number(0.1), every = { Ms, 0 } })
function M.vu(label, fn, o)
  local what = "vu " .. tostring(label)
  local w = widget("vu", o, { rows = 1, label = tostring(label), fn = Fn(fn, what, "fn"),
                              held = 0, runs = {}, nruns = 0 }, what)
  w.peak_release = w.peak_release or w.release
  w.db, w.peak_db = -w.range, -w.range
  return w
end

-- A source for a VU meter: the output's channel (1 left, 2 right), its
-- loudest sample since the meter last looked (md_audio_peak, read with reset)
function M.output(channel)
  local md_audio_peak = native.md_audio_peak
  return function() return max(0, md_audio_peak(channel, 1)) end
end

-- (its colours lit and unlit: its own, else the theme's)
function Vu.prepare(w, panel)
  w.lit = w.colours or Levels(themed("vu", "colours"), "vu", "colours")
  local dim = w.dim or ColourList(themed("vu", "dim"), "vu", "dim")
  w.unlit = {}
  for i = 1, #w.lit do w.unlit[i] = dim[i] or panel.off end
end
function Vu.draw(w, s, col, row, width)
  local l = screen.cells(w.label):sub(1, width)
  s:put(col, row, screen.raw(l), s.label)
  w.at, w.span = col + #l, width - #l
  w.seg = {}                    -- each cell's part of the colours
  local seg = 1
  for i = 0, w.span - 1 do
    while seg < #w.lit and (i + 0.5) / w.span > w.lit[seg][1] do seg = seg + 1 end
    w.seg[i] = seg
  end
  w.level, w.peak = nil, nil
end

-- dB as cells of the meter (0-span, in halves)
local function cells_of(w, db)
  local f = max(0, min(1, (db + w.range) / w.range))
  return floor(f * w.span * 2 + 0.5) / 2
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

-- The meter's dynamics, in dB and seconds: a rise followed at once (attack
-- 0) or over attack ms (a time constant), a fall of release dB a second;
-- the peak held hold ms, then falling peak_release dB a second. Its runs
-- are kept and reused (no garbage)
function Vu.update(w, s, ms)
  if w.span == 0 then return end
  local dt = ms / 1000
  local v, err = call(w, w.fn)
  local floor_db = -w.range
  -- (0 dB at most: inf, a sound gone wrong, would hold it at the top for good)
  local now = (not err and type(v) == "number" and v > 0)
              and min(0, max(floor_db, 20 * math.log10(v))) or floor_db
  if dt > 0 then
    if now > w.db then
      w.db = w.attack > 0 and w.db + (now - w.db) * (1 - math.exp(-ms / w.attack)) or now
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
  for i = 0, w.span - 1 do
    local seg = w.seg[i]
    local c, half = w.lit[seg][2], false
    if i + 1 <= level then                      -- (lit; the peak's cell too)
    elseif i + 0.5 <= level then half = true
    elseif not (i == top and peak > 0) then c = w.unlit[seg] end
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

local Bar = kind("bar", { min = { number(-math.huge), 0 }, max = { number(-math.huge), 1 },
                          format = Format, fg = Colour, fg_fn = Fn, inline = Bool,
                          every = { Ms, 60 } })
function M.bar(label, fn, o)
  local what = "bar " .. tostring(label)
  local w = widget("bar", o, { label = tostring(label), fn = Fn(fn, what, "fn") }, what)
  if w.max <= w.min then fail("%s: min %s is not below max %s", what, w.min, w.max) end
  w.rows = w.inline and 1 or 2
  return w
end
-- [ and ] drawn once; the cells between them as the value changes
function Bar.draw(w, s, col, row, width)
  if w.inline then
    local l = screen.cells(w.label):sub(1, width)
    if #l > 0 then
      s:put(col, row, screen.raw(l), s.label)
      col, width = col + #l + 1, max(0, width - #l - 1)
    end
  else
    s:put(col, row, fit(w.label, width), s.label)
    row = row + 1
  end
  w.at, w.bar_row, w.span, w.shown = col + 1, row, width - 2, nil
  if w.span < 1 then return end
  s:put(col, row, "[", s.label)
  s:put(col + width - 1, row, "]", s.label)
end
function Bar.update(w, s)
  if w.span < 1 then return end
  local v, err = call(w, w.fn)
  local f = type(v) == "number" and (v - w.min) / (w.max - w.min) or 0
  if f ~= f then f = 0 else f = max(0, min(1, f)) end          -- (NaN, and out of range)
  local text = err or (w.format and format_value(w, v)) or ("%d%%"):format(floor(f * 100 + 0.5))
  local halves = floor(f * w.span * 2 + 0.5)
  local now = colour_now(w)
  local fg = now or w.fg or s.fg
  if text == w.shown and halves == w.halves and fg == w.shown_fg then return end
  w.shown, w.halves, w.shown_fg = text, halves, fg
  s:put(w.at, w.bar_row, screen.bar_runs(w.span, f, text, fg, s.bg, 0, now and s.off))
end

-- A table: columns side by side, a row for each of count; its cells
-- (w.shown, w.shown_fg) flat, row by row
local MaxRows = 1e9             -- (a count past it: this; inf would not page)

local function Count(v, what, key)            -- a number, or a function giving it
  if type(v) == "function" then return v end
  return whole(0)(v, what, key)
end

local ColumnSpec = { heading = Text, fn = Fn, width = whole(1), align = Align, format = Format,
                     colours = Levels, fg = Colour }
local Table = kind("table", { count = Count, lines = whole(1), page = { Ms, 0 },
                              hold = { Ms, 30000 }, range = Text, row_fg = Fn,
                              every = { Ms, 250 } })
function M.table(columns, o)
  if type(columns) ~= "table" or #columns == 0 then bad("table", "columns", columns, "a list") end
  local cols, heading = {}, false
  for i, c in ipairs(columns) do
    local what = "table column " .. i
    cols[i] = options(ColumnSpec, c, what)
    Fn(cols[i].fn, what, "fn")
    heading = heading or cols[i].heading ~= nil
  end
  local w = widget("table", o, { cols = cols, heading = heading })
  if has_named(cols) then
    w.given = w.given or {}
    w.given.cols = cols
  end
  if w.count == nil then bad("table", "count", nil, "a number or a function") end
  if w.range and not (heading and pcall(string.format, w.range, 1, 1, 1)) then
    bad("table", "range", w.range, "a format of three numbers, with headings")
  end
  if w.lines then w.rows = w.lines + (heading and 1 or 0)
  else w.rows, w.fill = 1, true end     -- (the rows left, as the layout is made)
  return w
end
-- Where each column goes, and the headings
function Table.draw(w, s, col, row, width)
  local x
  w.at, w.span, x = side_by_side(w.cols, col, width, 1)
  for i, c in ipairs(w.cols) do
    if w.heading and w.span[i] > 0 then
      s:put(w.at[i], row, fit(c.heading or "", w.span[i], c.align), s.label)
    end
  end
  -- the rows up (range) in the heading row, after the columns
  w.range_at, w.range_w = x, w.range and max(0, col + width - x) or 0
  w.range_first, w.range_n = nil, nil
  w.range_row = row
  w.top = row + (w.heading and 1 or 0)
  w.lines_shown = max(0, w.rows - (w.heading and 1 or 0))
  w.shown, w.shown_fg = {}, {}
  for k = 1, w.lines_shown * #w.cols do w.shown[k] = Unset end
  w.first, w.page_left = w.first or 0, w.page    -- (the page up kept through a relayout)
  w.held, w.paged = w.held or 0, w.paged or 0
end
-- The page up: paged (panels.page) pages on, else the next every page ms
-- unless held (hold ms after paging by hand); the first again past the end
local function turn(w, n, lines, ms)
  if n <= lines then w.first, w.paged = 0, 0 return end
  local pages = math.ceil(n / lines)
  local page = floor(w.first / lines) % pages
  if w.paged ~= 0 then
    page, w.paged, w.held, w.page_left = (page + w.paged) % pages, 0, w.hold, w.page
  elseif w.held > 0 then w.held = w.held - ms
  elseif w.page > 0 then
    w.page_left = w.page_left - ms
    if w.page_left <= 0 then page, w.page_left = (page + 1) % pages, w.page end
  end
  w.first = page * lines
end
-- The cells that changed; rows past count blank; the range, if it changed
function Table.update(w, s, ms)
  local lines, ncols = w.lines_shown, #w.cols
  if lines == 0 then return end
  local n, err = w.count, nil
  if type(n) == "function" then n, err = call(w, n) end
  n = type(n) == "number" and n == n and util.clamp(floor(n), 0, MaxRows) or 0
  w.n = n
  turn(w, n, lines, ms)
  if w.range_w > 0 and (w.first ~= w.range_first or n ~= w.range_n) then
    w.range_first, w.range_n = w.first, n
    local text = n > lines and w.range:format(w.first + 1, min(n, w.first + lines), n) or ""
    s:put(w.range_at, w.range_row, fit(text, w.range_w, "right"), s.label)
  end
  for r = 1, lines do
    local i, base = w.first + r, (r - 1) * ncols
    local rfg = w.row_fg and not err and i <= n and call(w, w.row_fg, i) or nil
    if getmetatable(rfg) == Named then rfg = resolve(rfg) end
    for k = 1, ncols do
      local c, span = w.cols[k], w.span[k]
      if span > 0 then
        local v, e
        if err then e = r == 1 and k == 1 and err or nil      -- (the count failed)
        elseif i <= n then v, e = call(w, c.fn, i) end
        cell(w, s, c, base + k, v, e, w.at[k], w.top + r - 1, span, rfg)
      end
    end
  end
end

-- A keyboard. Its keys' notes, from a source: fn(state, level) given two
-- arrays 0-127, zeroed, to fill (as md_tg_notes: state 3 the key down, 2
-- held by a pedal, 1 sounding after its key came up; level 0-255)
local IsBlack = { [1] = true, [3] = true, [6] = true, [8] = true, [10] = true }
local KeyNames = { "white", "black", "gap", "down", "black_down", "held", "black_held" }

-- The sources panels.notes made: they take md_tg_notes's arrays (a
-- script's own source is given tables)
local Native = setmetatable({}, { __mode = "k" })

-- A keys widget's source: the notes of the TGs in the list tgs (or a
-- function giving it), or those on MIDI channel channel (1-16, and those
-- in omni), or else every TG that plays
function M.notes(o)
  o = options({ tgs = Tgs, channel = whole(1, 16) }, o, "notes")
  local tgs, ch = o.tgs, o.channel
  local md_tg_notes = native.md_tg_notes
  local fn = function(state, level)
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
  Native[fn] = true
  return fn
end

local KeyOptions = { first = { whole(0, 127), 21 }, last = { whole(0, 127), 108 },
                     rows = { whole(1, 8), 2 }, source = Fn, tgs = Tgs, channel = whole(1, 16),
                     release = Levels, every = { Ms, 0 } }
for _, k in ipairs(KeyNames) do KeyOptions[k] = Colour end
local Keys = kind("keys", KeyOptions)
function M.keys(o)
  local w = widget("keys", o, {})
  if w.first > w.last then fail("keys: first %d is above last %d", w.first, w.last) end
  if w.source and (w.tgs or w.channel) then fail("keys: source or tgs/channel, not both") end
  w.source = w.source or M.notes { tgs = w.tgs, channel = w.channel }
  if Native[w.source] then w.state, w.level = ffi.new("uint8_t[128]"), ffi.new("uint8_t[128]")
  else w.state, w.level = {}, {} end    -- (a note out of range written there harms nothing)
  return w
end
-- (its colours: its own, else the theme's)
function Keys.prepare(w)
  w.c = {}
  for _, k in ipairs(KeyNames) do
    local v = w[k]
    if v == nil then v = Colour(themed("keys", k), "keys", k) end
    w.c[k] = v
  end
  w.c.release = w.release or Levels(themed("keys", "release"), "keys", "release")
end

-- Where each key goes: w.cells[note] = { { col, row, text }, ... }. In 2
-- rows or more, if each white key can have 2 columns: as a piano, the
-- white keys side by side in the lowest row, the black keys over their
-- gaps in the rows above; else in one row, a key (or more) a column. A
-- key's last column is a half block, the gap after it
function Keys.draw(w, s, col, row, width)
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
end
function Keys.update(w, s)
  local state, level = w.state, w.level
  if type(state) == "table" then
    for n = 0, 127 do state[n], level[n] = 0, 0 end
  else
    ffi.fill(state, 128)
    ffi.fill(level, 128)
  end
  local _, err = call(w, w.source, state, level)
  local c, gap = w.c, w.c.gap or s.bg
  for n = w.first, w.last do
    local where = w.cells[n]
    if where then
      local st, black = err and 0 or state[n], IsBlack[n % 12]
      local fg
      if st == 3 then fg = black and c.black_down or c.down
      elseif st == 2 then fg = black and c.black_held or c.held
      elseif st == 1 then fg = colour_of(c.release, level[n])
      else fg = black and c.black or c.white end
      if fg ~= w.shown[n] then
        w.shown[n] = fg
        for _, p in ipairs(where) do s:put(p[1], p[2], p[3], fg, gap) end
      end
    end
  end
end

local Row = kind("row")
function M.row(...)
  local list = { ... }
  if #list == 0 then fail("row: no widgets") end
  local rows, changes = 1, false
  for i, w in ipairs(list) do
    if getmetatable(w) ~= Widget or w.kind == "log" or w.fill then
      fail("row: part %d is not a widget for a row (a menu, a log or a table that fills is not)", i)
    end
    rows = max(rows, w.rows)
    changes = changes or w.update ~= nil
  end
  local w = widget("row", nil, { rows = rows, parts = list, every = 0 })
  if not changes then w.update = nil end
  return w
end
function Row.draw(w, s, col, row, width)
  local at, span = side_by_side(w.parts, col, width, 0)
  for i, p in ipairs(w.parts) do
    p.hidden = span[i] == 0
    if not p.hidden then draw(p, s, at[i], row, span[i]) end
  end
end
function Row.update(w, s, ms)
  for _, p in ipairs(w.parts) do
    if p.update and not p.hidden then tick(p, s, ms) end
  end
end

kind("log", { heading = Text, level = Any, source = Any, wrap = Any, source_width = Any,
              view = Bool })
function M.log(o)
  local w = widget("log", o, { rows = 0 })
  w.level = w.level or "none"
  return w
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
-- every refresh ms for values changed from elsewhere (MIDI). Its colours
-- are options by menuview.Theme's names
local Menu = kind("menu", setmetatable({ inline = Bool, refresh = { Ms, 330 } }, {
  __index = function(_, k) if menuview.Theme[k] ~= nil then return Colour end end }))
function M.menu(o)
  return widget("menu", o, { rows = 1, fill = true, every = 0 })
end
-- (its colours: its own over the theme's over menuview.Theme)
function Menu.prepare(w)
  local o = util.copy(theme and theme.menu or {})
  for k in pairs(menuview.Theme) do
    if w[k] ~= nil then o[k] = w[k] end
  end
  o.inline = w.inline
  w.style = menuview.style(o)
end
function Menu.draw(w, s, col, row, width)
  w.at, w.span, w.cache, w.state = col, width, {}, w.state or {}
  w.seen, w.since_draw = nil, 0
end
function Menu.update(w, s, ms)
  if w.span < MenuLeast then return end
  w.since_draw = w.since_draw + ms
  if w.seen == menuview.writes and w.since_draw < w.refresh then return end
  w.seen, w.since_draw = menuview.writes, 0
  local rows, err = call(w, menuview.rows, w.span, w.rows, w.style, w.state)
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
  w.where = ("panels %s %s"):format(panel.called, w.kind)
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
