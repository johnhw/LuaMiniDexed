-- panels/widgets.lua: the widgets of the HDMI screen's panels: what each of panels.lua's takes, and draws (notes/hdmi.md).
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
--   panels.widget({ name, rows, width, every, draw, update })   a widget of your own, rows rows high (default 1):
--           draw(s) as a layout is shown, update(s, ms) every ms after it (default 80; ms: since its last). Either may be
--           left out. s: its place: s.width and s.rows, the panel's colours (s.fg, bg, label, on, off, active, error),
--           and s:put(col, row, text [, fg, bg]), from 0, cut at its edges: text, or a screen.raw. Draw what changed only
--
-- widgets.install(M, E): them into panels.lua's table M. E: the theme in use, { themed, resolve, has_named, theme_menu }.
-- What panels.lua needs of them: { Widget, draw, tick }

local ffi = require "ffi"
local screen = require "screen"
local hooks = require "hooks"
local util = require "util"
local fault = require "fault"
local native = require "native"
local synth = require "synth"
local channels = require "channels"
local screenfont = require "screenfont"
local menuview = require "menuview"

local floor, max, min = math.floor, math.max, math.min
local Square = screen.raw(screen.Square)
local Full, Half = screen.Glyphs.full, screen.Glyphs.half      -- █ ▌ (the meters and the keys)
local HalfRaw = screen.raw(Half)
local MenuLeast = 4             -- a menu's columns at least: 3 and its scroll marks
local checks = require "panels.checks"
local PanelColours = checks.PanelColours
local fail, bad, number, whole, Colour = checks.fail, checks.bad, checks.number, checks.whole, checks.Colour
local Any, Align, Lines = checks.Any, checks.Align, checks.Lines
local Char, Loop, Tgs, ColourList, Levels = checks.Char, checks.Loop, checks.Tgs, checks.ColourList, checks.Levels
local Recolour, options, Ms = checks.Recolour, checks.options, checks.Ms
local Named, Text, Fn, Bool = checks.Named, checks.Text, checks.Fn, checks.Bool

local Module = {}

function Module.install(M, E)
local themed, resolve, has_named = E.themed, E.resolve, E.has_named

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

-- A script's own: its place, as it sees it
local Place = {}
Place.__index = Place
function Place:put(col, row, text, fg, bg)
  if row < 0 or row >= self.rows then return end
  local cells = getmetatable(text) and text[1] or screen.cells(tostring(text))
  if col < 0 then cells, col = cells:sub(1 - col), 0 end
  cells = cells:sub(1, max(0, self.width - col))
  if cells == "" then return end
  self.on_panel:put(self.at + col, self.top + row, screen.raw(cells), resolve(fg), resolve(bg))
end

local OwnSpec = { name = Text, rows = { whole(1), 1 }, width = whole(1), every = { Ms, 80 }, draw = Fn, update = Fn }
local Own = kind("widget")
function M.widget(o)
  local own = options(OwnSpec, o, "widget")
  if not own.draw and not own.update then fail("widget: neither draw nor update") end
  local w = widget("widget", nil, { rows = own.rows, width = own.width, every = own.every, own = own, called = own.name })
  if not own.update then w.update = nil end
  return w
end
function Own.draw(w, s, col, row, width)
  local place = { on_panel = s, at = col, top = row, width = min(w.width or width, width), rows = w.rows }
  for _, k in ipairs(PanelColours) do place[k] = s[k] end
  w.place = setmetatable(place, Place)
  if w.own.draw then w.own.draw(w.place) end
end
function Own.update(w, _, ms) w.own.update(w.place, ms) end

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
  local o = util.copy(E.theme_menu() or {})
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

return { Widget = Widget, draw = draw, tick = tick }
end

return Module
