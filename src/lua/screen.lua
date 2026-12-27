-- screen.lua: the HDMI console (notes/hdmi.md; C++: core/screenconsole.cpp).
--
-- The screen is a grid of cells (192 x 60 at 1080p), counted from 0, each a
-- character of code page 437 in a colour. A layout splits it into panes, up
-- to config.platform.MaxPanes (the setting screen.panes; nil: one log pane named
-- "log", the whole screen within the margins screen.margin_x and margin_y:
-- screen.area()):
--   log panes   the log's lines, filtered by severity and source, and lines
--               printed to them; they scroll by themselves
--   text panes  what scripts put there, at places in the pane
-- Every cell no pane has is the background (screen.background): frames,
-- titles, and whatever a script draws there.
--
--   screen.configure(cfg)   applies cfg.screen: the rate, the log's colours,
--                           the layout (main.lua's boot)
--   screen.area()           x, y, w, h: the part within the margins (cells)
--   screen.layout(panes)    a layout (the setting's form, below; nil: the
--                           setting's again); true, or nil and why (the
--                           old layout stays). Every cell is cleared, then
--                           the frames and titles drawn, then the hook
--                           screen.layout run (below). The layout belongs
--                           to the script that sets it, and lies over those
--                           before it: when the script goes, the one under it
--                           is back, and under them all is the setting's. A
--                           script has one: another takes its place. With nil
--                           and no script (the console), the others are
--                           forgotten
--   screen.pane(name)       a pane, by name or number (1 on), or nil: of the
--                           layout shown, or of the script's own while
--                           another lies over it (the help page)
--   screen.layout_owner()   the script whose layout is on top (it set it,
--                           or panels.show did as it ran; a page over it, the
--                           help's, does not count), or nil
--   screen.put_layout(entry), screen.drop_layouts(out), screen.top_layout(),
--   screen.again(), screen.set_panes(list)   for panels.lua: the layouts
--                           beside those of screen.layout (at "Layouts")
--   screen.panes            the layout's panes, in order
--   screen.background       pane 0: every cell no pane has (places are the
--                           screen's)
--   screen.redraw()         the background again: frames, titles, the hook
--   screen.reset()          as at the start: the palette's colours, the
--                           background's, the setting's layout (for tests:
--                           a full reset does the same in C++ and the boot)
--   screen.size()           columns, rows (0, 0: no screen)
--   screen.blank(on)        the screen black (on true: burn-in on a stage
--                           TV or an OLED panel) or shown again (false).
--                           Blank, C++ sends the black out once and then
--                           draws nothing; the cells, the log and layouts
--                           change as ever behind it, and all of it is
--                           back at once when shown (a splash is not held
--                           while blank). screenui.lua blanks it after a
--                           time with no input (screen.blank_after_ms)
--   screen.blanked()        true while blank: what only draws (panels'
--                           widgets) need not
--   screen.stats(reset)     the console's counts (md_screen_info: see
--                           lua_support/luaapi.h), for tests and benches;
--                           reset: from 0 again
--
-- When the margins change, the setting's layout is made again if it is the
-- one shown (a script that lays out within them watches them itself:
-- panels.lua).
--
-- Panes (pane objects; col and row from 0, in the pane; text is UTF-8, see
-- below; fg and bg are colours, default the pane's own):
--   pane:put(col, row, text, fg, bg)  cells from (col, row), cut at the
--                           pane's edge; returns the column after them.
--                           text may be a list of runs, each text then its
--                           colour (a colour or { fg, bg }):
--                             pane:put(0, 3, { "Vol ", "dim", "100", "bright_white" })
--   pane:print(text, fg, bg, key)     a line (or lines) into a log pane;
--                           key (any value, for one line): the same as
--                           the pane's last line's, and it takes that
--                           line's place (a value changing, in place, as
--                           a sweep of one control), if no other line
--                           came to the pane since
--   pane:clear(fg, bg)      every cell blank; fg and bg become the pane's
--                           (a log pane forgets its lines)
--   pane:page(pages)        a log pane paged a page (its rows less one)
--                           at a time: forward, to newer lines (< 0: back;
--                           nil: following the log again); the rows it is
--                           back (0: following). Paged back, it stays at
--                           its rows as lines come (its rows gone from the
--                           log kept, at the oldest left)
--   pane:back()             the rows a log pane is paged back (0: following)
--   pane:read(col, row, n)  the cells there, as code page 437: chars, attrs
--   pane:field(row, label, value, fg, bg)  "label value" on a row, padded to
--                           the pane's width (the label in M.LabelColour)
--   pane:bar(col, row, width, fraction, fg, bg)  a bar, in half cells
--   pane.gone               true once its layout has gone: then its
--                           methods do nothing (a script's task may
--                           outlive the layout it drew in). While another
--                           layout only lies over its own, what it is
--                           given is kept, and shows when that one goes
--   pane.name, kind, x, y, w, h, fg, bg   as laid out (x, y, w, h: its
--                           inside, the screen's cells)
--   pane.level, pane.source   a log pane's filter as C++ takes it: the
--                           severity as a number (0: none, only what is
--                           printed to it; config.LogLevels), the sources
--                           as "a,b" ("": every one)
-- Writing what a cell has already draws nothing, so a status pane can be
-- written in full each time.
--
-- The background (screen.background is a pane as well; x and y are the
-- screen's):
--   screen.text(x, y, text, fg, bg)
--   screen.box(x, y, w, h, { style = "single"|"double"|"none", fg, bg,
--                fill = true, title, title_fg, align = "left"|"centre"|"right",
--                join = false })   its lines joined with those there (┬ ├ ┼),
--                           unless join is false: then drawn over them (faster)
--   screen.hline(x, y, w, style, fg, bg), screen.vline(x, y, h, style, fg, bg)
--   screen.blit(pane_or_nil, x, y, art, first)  a picture: { w, h, rows =
--                           { { chars, attrs }, ... } } (w and h: its size
--                           in cells, optional), raw code page 437;
--                           attrs a byte a cell (fg | bg << 4, the 16
--                           colours) or, with colours = 256, two (fg, bg),
--                           from its row first (default 1; to scroll a tall
--                           one), cut at the pane's edges; nil: the
--                           background
--   screen.picture(path)    a picture file (tools/ansi2lua.py makes them from
--                           ANSI art; SD:/pictures has some): its table, or
--                           nil and why
--   screen.art(picture)     whether a table is one: the attribute bytes a cell
--                           (1 or 2) and its width; or nil and why
--   screen.MaxPictureBytes, screen.MaxPictureInstructions   the most a
--                           picture file may be, and run (more is not a
--                           picture: the boot's splash runs before the
--                           synth is made)
--   screen.splash(picture, ms, row)   a picture (or its path) alone on the
--                           screen, centred across it, row rows down
--                           (default screen.splash_row), shown at once and
--                           held for ms (default screen.splash_ms; C++
--                           keeps it to 10 s); the layout is back behind it
--                           at once (the same pane objects; the hook
--                           screen.layout is not run), and the log and
--                           scripts go on as ever, showing when it ends.
--                           true, or nil and why
--   screen.boot_splash()    the splash at power on (the kernel calls it after
--                           the screen starts, before the sound does): the
--                           picture screen.splash ("": none), centred,
--                           splash_row down, faded in from white over
--                           splash_fade_ms (eased: splash_ease), held
--                           splash_ms; the boot waits
--   screen.bar_runs(width, fraction, text, fg, bg, from, empty_fg, ticks)
--                           a bar's cells as runs for pane:put, in half
--                           cells, full from from (default 0) to fraction,
--                           text over its middle (in the bar's colours
--                           swapped where it is full); ticks > 2: a detent
--                           mark (·) in the empty cells where each of
--                           ticks - 2 steps ends, if they are 2 cells apart
--   screen.Square           ■ as a cell's byte (screen.raw it)
--   screen.Glyphs           the bars' cells' bytes, the same way: full █,
--                           half ▌, right_half ▐, empty ░, tick ·
--   screen.Aligns           the alignments: left, centre, right
--   screen.indent(n, width, align)   the columns before a thing n wide,
--                           aligned in width
-- A line drawn onto another joins it: the cell's arms are added (┬ ├ ┼ ╦,
-- and the nearest where code page 437 has none for a mix of single and
-- double), the new line's arms replacing the old's where both have one.
--
-- Colours: by name (screen.colours: black, red, green, yellow, blue,
-- magenta, cyan, white, then bright_ of each; grey and dim are
-- bright_black) or by the palette's place, 0 to screen.PaletteSize - 1:
-- the 16 named, then xterm's 256-colour set (16-231 a 6 x 6 x 6 cube,
-- 232-255 greys)
--   screen.colour(c)        c's palette place (a name or a place)
--   screen.define(name, 0xRRGGBB)   a colour of a script's own, by name:
--                           it takes a palette place of its own (from 255
--                           down, so the top greys are taken first; the
--                           same RGB again shares one; a name defined
--                           again keeps its place where it can); returns
--                           the place, or nil and why (a built-in name, no
--                           place left). A layout's design keeps its exact
--                           colours this way. One that another has defined
--                           (a script, the theme) is its again once this goes
--   screen.undefine(name)   the caller's definition gone: another's is back,
--                           else its place has its own RGB again once no
--                           name has it. true, or nil and why
--   screen.attr(fg, bg)     the cell attribute, fg + 256 * bg
--   screen.palette(colour, 0xRRGGBB)   a place's RGB (every cell drawn again)
--                           (what a script defined or set goes with it, and
--                           what was before is back)
--   screen.LabelColour      pane:field's labels
--   screen.TitleColour      a frame's title, unless given one
--   screen.LogColours       the log's lines, by severity: panic, error,
--                           warning, notice, debug (a colour, or { fg, bg }
--                           for panic; notice false: the pane's own), and
--                           prefix (the time and source). Sent by
--                           screen.configure and screen.reset
--
-- Text: strings are UTF-8; each character code page 437 has (┌─┐│, ═║╔,
-- █▀▄▌▐░▒▓, é, →, ♪, ...) becomes its cell, any other M.Missing, and a
-- control character (a tab, a newline) a space. The log's lines are
-- mapped the same way in C++.
--   screen.cells(text)      the cells' bytes
--   screen.raw(bytes)       bytes already cells: passed as they are
--
-- The setting (screen.panes), and screen.layout's list: each pane a table
--   name     its name, for screen.pane (optional)
--   kind     "log" (default) or "text"
--   x, y, w, h   its place and size in cells, the frame's outside if it
--            has one; the content may not overlap another pane's, but
--            frames may share their lines
--   fg, bg   its colours (default white on black)
--   level    log: the log's lines up to this severity: "error",
--            "warning", "notice" or "debug" (default), or "none" (only
--            what is printed to it)
--   source   log: only lines from these sources: "lua" or { "lua", "midi" }
--            (default every one)
--   wrap     log: false cuts long lines (default: they wrap)
--   source_width  log: the columns of each line's source, its ": " in
--            them (longer cut), so the text lines up; wrapped rows start
--            under the text (if 24 columns are left for it). 0: the
--            source as long as it is, wrapped rows at the left (default 12)
--   border   "single", "double" or "none" (default)
--   border_fg, border_bg   the frame's colours (default white on black)
--   title    on the frame's top line; title_fg its colour (TitleColour),
--            align "left" (default), "centre" or "right"
--
-- The hook screen.layout (panes) runs after a layout's frames are drawn,
-- and whenever its handlers change: what a script draws on the background
-- (headers, pictures), it draws there, so the screen can always be made
-- again. The hook screen.reset () runs in screen.reset, once the colours
-- defined are forgotten and before the layout is back: a script defines
-- its own again there. Every call here does nothing if there is no screen.
--
-- Errors: an argument of the wrong kind (a place or size that is not a
-- whole number from 0, a colour or line style that is not one, a picture
-- with no rows to screen.blit, text to a pane that is not a log) is a
-- mistake in the calling code: an error "screen: ...". What may come from
-- a file or a setting gives nil and why: screen.layout (any layout it
-- refuses), screen.picture, screen.splash (a picture it cannot show), and
-- screen.define and undefine. Places and sizes past the screen's edges are
-- cut there.

local ffi = require "ffi"
local bit = require "bit"
local native = require "native"
local config = require "config"
local hooks = require "hooks"
local fault = require "fault"
local util = require "util"
local cp437 = require "cp437"
local datafile = require "datafile"

local byte, char, floor, min, max = string.byte, string.char, math.floor, math.min, math.max
local clamp = util.clamp

local M = {}

M.Missing = "?"                 -- a character code page 437 lacks
M.LabelColour = "bright_black"  -- pane:field's labels
M.TitleColour = "bright_white"  -- a frame's title, unless given one
M.LogColours = { panic = { "bright_white", "red" }, error = "bright_red",
                 warning = "bright_yellow", notice = false, debug = "grey", prefix = "grey" }
M.Square = "\254"               -- ■

M.PaletteSize = native.constants.PaletteSize            -- the palette's places

M.colours = {
  black = 0, red = 1, green = 2, yellow = 3, blue = 4, magenta = 5, cyan = 6, white = 7,
  bright_black = 8, bright_red = 9, bright_green = 10, bright_yellow = 11,
  bright_blue = 12, bright_magenta = 13, bright_cyan = 14, bright_white = 15,
  grey = 8, dim = 8,
}
local Builtin = {}              -- the names above: screen.define leaves them be
for name in pairs(M.colours) do Builtin[name] = true end
local Fg, Bg = M.colours.white, M.colours.black         -- a pane's, unless given

local function fail(fmt, ...)
  error("screen: " .. fmt:format(...), 0)
end

local function colour(c, default)
  if c == nil then return default end
  local n = c
  if type(c) == "string" then n = M.colours[c] or M.colours[c:lower()] end
  if type(n) ~= "number" or n % 1 ~= 0 or n < 0 or n >= M.PaletteSize then
    fail("%s is not a colour", tostring(c))
  end
  return n
end
M.colour = colour

function M.attr(fg, bg)
  return colour(fg, Fg) + 256 * colour(bg, Bg)
end

local function rgb_of(rgb)
  if type(rgb) ~= "number" or rgb % 1 ~= 0 or rgb < 0 or rgb > 0xFFFFFF then
    fail("%s is not 0xRRGGBB", tostring(rgb))
  end
  return rgb
end

local recoloured = {}           -- the places given an RGB (M.palette): place -> a chain
                                -- { owner (false: MiniDexed), rgb, replaced }, one an owner

function M.palette(c, rgb)
  local n, owner = colour(c), hooks.owner_now() or false
  native.md_screen_palette(n, rgb_of(rgb))
  recoloured[n] = { owner = owner, rgb = rgb, replaced = util.unstack(recoloured[n], owner) }
end

-- The colours scripts defined: name -> place; the places in use, place ->
-- { rgb =, users = names }, and RGB -> place. Places are taken from 255
-- down, as far as 16, and those given back first (screen.reset forgets
-- them all)
local defined, places, by_rgb, free, next_place
local definer                   -- name -> who defined it, a chain as recoloured's

local function forget_defined()
  for name in pairs(defined or {}) do M.colours[name] = nil end
  defined, places, by_rgb, free, next_place = {}, {}, {}, {}, M.PaletteSize - 1
  definer, recoloured = {}, {}
end
forget_defined()

-- A place for rgb (shared if one has it), or nil
local function take(rgb)
  local n = by_rgb[rgb]
  if n then
    places[n].users = places[n].users + 1
    return n
  end
  n = table.remove(free)
  if not n then
    if next_place < 16 then return nil end
    n, next_place = next_place, next_place - 1
  end
  places[n], by_rgb[rgb] = { rgb = rgb, users = 1 }, n
  native.md_screen_palette(n, rgb)
  return n
end

-- A name's place given back: its own RGB again once no name has it
local function give(n)
  local p = places[n]
  p.users = p.users - 1
  if p.users > 0 then return end
  places[n], by_rgb[p.rgb] = nil, nil
  free[#free + 1] = n
  native.md_screen_palette(n, 0xFFFFFFFF)
end

-- The name's place in rgb: the place, or nil and why
local function in_colour(name, rgb)
  local old = defined[name]
  if old and places[old].rgb == rgb then return old end
  local n
  if old and places[old].users == 1 and not by_rgb[rgb] then     -- (its place, recoloured)
    n = old
    by_rgb[places[n].rgb], by_rgb[rgb], places[n].rgb = nil, n, rgb
    native.md_screen_palette(n, rgb)
  else
    n = take(rgb)
    if not n then return nil, ("screen: no palette place left for %s"):format(name) end
    if old then give(old) end
  end
  defined[name], M.colours[name] = n, n
  return n
end

-- (owner: whose it is, false MiniDexed's, a theme's; nil: whoever calls)
local function whose(owner)
  if owner == nil then owner = hooks.owner_now() end
  return owner or false
end

function M.define(name, rgb, owner)
  if type(name) ~= "string" or name == "" then fail("%s is not a colour's name", tostring(name)) end
  rgb = rgb_of(rgb)
  if Builtin[name] then return nil, ("screen: %s is a colour of the palette's own"):format(name) end
  local n, why = in_colour(name, rgb)
  if not n then return nil, why end
  owner = whose(owner)
  definer[name] = { owner = owner, rgb = rgb, replaced = util.unstack(definer[name], owner) }
  return n
end

function M.undefine(name, owner)
  local n = defined[name]
  if not n then return nil, ("screen: %s is not a defined colour"):format(tostring(name)) end
  local before = definer[name]
  local rest = util.unstack(before, whose(owner))
  definer[name] = rest
  if rest and rest ~= before then in_colour(name, rest.rgb)
  elseif not rest then
    defined[name], M.colours[name] = nil, nil
    give(n)
  end
  return true
end

---------------------------------------------------------------------------
-- Text

local ToByte = {}               -- Unicode -> code page 437 (above 0x7F)
for b = 255, 1, -1 do
  local u = cp437.chars[b + 1]
  if u >= 0x80 then ToByte[u] = b end
end

local Raw = {}
function M.raw(bytes)
  return setmetatable({ tostring(bytes) }, Raw)
end

function M.cells(s)
  if getmetatable(s) == Raw then return s[1] end
  s = tostring(s)
  if not s:find("[^\32-\126]") then return s end
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = byte(s, i)
    local u, len
    if c < 0x80 then u, len = c, 1
    elseif c >= 0xC2 and c < 0xE0 then u, len = c - 0xC0, 2
    elseif c >= 0xE0 and c < 0xF0 then u, len = c - 0xE0, 3
    elseif c >= 0xF0 and c < 0xF5 then u, len = c - 0xF0, 4
    else len = 1 end
    for k = 1, len - 1 do       -- (a sequence cut short: the bytes after it go on)
      local d = byte(s, i + k)
      if not d or d < 0x80 or d > 0xBF then u, len = nil, k; break end
      u = u * 64 + d - 0x80
    end
    if u and len > 1 and u < 0x80 then out[#out + 1] = M.Missing   -- (overlong: as C++, SC11)
    elseif u and (u < 0x20 or u == 0x7F) then out[#out + 1] = " "   -- (a tab, say)
    elseif u and u < 0x80 then out[#out + 1] = char(u)
    elseif u and ToByte[u] then out[#out + 1] = char(ToByte[u])
    else out[#out + 1] = M.Missing end
    i = i + len
  end
  return table.concat(out)
end

---------------------------------------------------------------------------
-- Bars

-- The bars' cells (code page 437), for widgets of their own too (panels.lua)
M.Glyphs = { full = "\219", half = "\221", right_half = "\222", empty = "\176",  -- █ ▌ ▐ ░
             tick = "\250" }                                                       -- ·
local Glyphs = M.Glyphs
local Full, Half, RightHalf, Empty, Tick = Glyphs.full, Glyphs.half, Glyphs.right_half,
                                           Glyphs.empty, Glyphs.tick
local MaxCells = 1024           -- a read's or a bar's most (wider than any screen)

local function whole(v, what)
  if type(v) ~= "number" or v % 1 ~= 0 or v < 0 then
    fail("%s: %s is not a whole number from 0", what, tostring(v))
  end
  return v
end

local function clamp01(x)
  if type(x) ~= "number" or x ~= x then return 0 end           -- (NaN)
  return clamp(x, 0, 1)
end

function M.bar_runs(width, fraction, text, fg, bg, from, empty_fg, ticks)
  width = min(whole(width, "width"), MaxCells)
  fg, bg = colour(fg, Fg), colour(bg, Bg)
  empty_fg = colour(empty_fg, fg)
  local a, b = clamp01(from), clamp01(fraction)
  local tick
  if ticks and ticks > 2 and width / (ticks - 1) >= 2 then
    tick = {}
    for k = 1, ticks - 2 do
      tick[math.ceil(k / (ticks - 1) * width) - 1] = true
    end
  end
  if a > b then a, b = b, a end
  local h0, h1 = floor(a * width * 2 + 0.5), floor(b * width * 2 + 0.5)
  text = M.cells(text or "")
  if #text > width then text = "" end
  local t0 = floor((width - #text) / 2)
  local runs, cur, attr = {}, {}, nil
  local function emit(ch, f, g)
    local at = f + 256 * g
    if attr ~= nil and at ~= attr then
      runs[#runs + 1] = M.raw(table.concat(cur))
      runs[#runs + 1] = { attr % 256, floor(attr / 256) }
      cur = {}
    end
    cur[#cur + 1], attr = ch, at
  end
  for i = 0, width - 1 do
    local left = 2 * i >= h0 and 2 * i < h1
    local right = 2 * i + 1 >= h0 and 2 * i + 1 < h1
    local k = i - t0
    if k >= 0 and k < #text then
      if left and right then emit(text:sub(k + 1, k + 1), bg, fg)
      else emit(text:sub(k + 1, k + 1), fg, bg) end
    elseif left and right then emit(Full, fg, bg)
    elseif left then emit(Half, fg, bg)
    elseif right then emit(RightHalf, fg, bg)
    elseif tick and tick[i] then emit(Tick, empty_fg, bg)
    else emit(Empty, empty_fg, bg) end
  end
  if #cur > 0 then
    runs[#runs + 1] = M.raw(table.concat(cur))
    runs[#runs + 1] = { attr % 256, floor(attr / 256) }
  end
  return runs
end

---------------------------------------------------------------------------
-- Panes

local Pane = {}
Pane.__index = Pane

local shown_specs, shown_n = ffi.new("md_pane_spec[1]"), 0    -- C++'s layout now

-- A place given to C++ (unsigned: 2^32 would become 0): one far past every
-- edge stays past it
local Far = 0xFFFF
local function near(v) return v < Far and v or Far end

-- Cells s into pane p at (col, row), in the attribute a or attrs (one each): on the
-- screen, or into what is kept of the pane (p.under) while another layout lies over its own
local function write(p, col, row, s, attrs, a)
  local under = p.under
  if not under then
    native.md_pane_put(p.index, near(col), near(row), s, #s, attrs, a)
  elseif under.chars and row < p.h then
    local at = row * p.w + col
    for i = 0, min(#s, p.w - col) - 1 do
      under.chars[at + i], under.attrs[at + i] = byte(s, i + 1), attrs and attrs[i] or a
    end
  end
end

-- text (or runs) at (col, row) of pane p in fg, bg; the column after it
local function put(p, col, row, text, fg, bg)
  if type(text) == "table" and getmetatable(text) ~= Raw then
    for i = 1, #text, 2 do
      local s, c = M.cells(text[i]), text[i + 1]
      local f, b = fg, bg
      if type(c) == "table" then f, b = colour(c[1], fg), colour(c[2], bg)
      elseif c ~= nil then f = colour(c) end
      write(p, col, row, s, nil, f + 256 * b)
      col = col + #s
    end
    return col
  end
  local s = M.cells(text)
  write(p, col, row, s, nil, fg + 256 * bg)
  return col + #s
end

function Pane:put(col, row, text, fg, bg)
  return put(self, whole(col, "col"), whole(row, "row"), text,
             colour(fg, self.fg), colour(bg, self.bg))
end

-- A key as md_pane_print's: a number from 1 (0 is none), FNV-1a of its
-- text (two keys alike are as rare as a 32-bit hash's clash)
local function key_of(key)
  if key == nil then return 0 end
  local h = 2166136261
  local s = tostring(key)
  for i = 1, #s do       -- (h * 16777619 as 2^24 + 403: a double holds it exactly)
    h = bit.bxor(h, s:byte(i))
    h = bit.tobit(bit.lshift(h, 24) + h * 403)
  end
  h = h % 4294967296
  return h ~= 0 and h or 1
end

local MaxLineBytes = 4 * native.constants.ScreenMaxText   -- (a cell is 4 bytes at most)

-- A line's cells into log pane p, or kept while another layout lies over its own (as many
-- as it shows)
local function print_line(p, s, a, key)
  if not p.under then native.md_pane_print(p.index, s, a, key) return end
  local lines = p.under.lines
  if key ~= 0 and #lines > 0 and lines[#lines][3] == key then lines[#lines] = nil end
  lines[#lines + 1] = { s, a, key }
  if #lines > p.h then table.remove(lines, 1) end
end

function Pane:print(text, fg, bg, key)
  if self.kind ~= "log" then fail("pane %s is not a log pane", self.name or self.index) end
  local a = colour(fg, self.fg) + 256 * colour(bg, self.bg)
  if getmetatable(text) == Raw then
    print_line(self, text[1], a, key_of(key))
    return
  end
  text = tostring(text)
  local k = key ~= nil and not text:find("\n", 1, true) and key_of(key) or 0
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    -- (more than C++ keeps is not made into cells: SC8)
    if #line > MaxLineBytes then line = line:sub(1, MaxLineBytes) end
    print_line(self, M.cells(line), a, k)
  end
end

function Pane:clear(fg, bg)
  self.fg, self.bg = colour(fg, self.fg), colour(bg, self.bg)
  local a = self.fg + 256 * self.bg
  -- (the panes are laid out again from these: after a splash, or what lay over them)
  if self.index > 0 then self.specs[self.index - 1].attr = a end
  local under = self.under
  if not under then native.md_pane_clear(self.index, a)
  elseif under.lines then under.lines, under.cleared = {}, true
  else
    ffi.fill(under.chars, self.w * self.h, 32)
    for i = 0, self.w * self.h - 1 do under.attrs[i] = a end
  end
end

-- (md_pane_scroll: rows back, < 0 forward; it gives the rows back after)
function Pane:page(pages)
  if self.under then return 0 end
  if pages == nil then return native.md_pane_scroll(self.index, -Far) end  -- (past the newest)
  if type(pages) ~= "number" or pages % 1 ~= 0 then
    fail("pages: %s is not a whole number", tostring(pages))
  end
  return native.md_pane_scroll(self.index, clamp(-pages * max(1, self.h - 1), -Far, Far))
end

function Pane:back()
  if self.under then return 0 end
  return native.md_pane_scroll(self.index, 0)
end

function Pane:read(col, row, n)
  n = min(whole(n or 1, "n"), MaxCells)
  local under = self.under
  if under then
    local got = under.chars and whole(row, "row") < self.h and max(0, min(n, self.w - whole(col, "col"))) or 0
    local at, attrs = row * self.w + col, {}
    for i = 1, got do attrs[i] = under.attrs[at + i - 1] end
    return got > 0 and ffi.string(under.chars + at, got) or "", attrs
  end
  local c, a = ffi.new("char[?]", n + 1), ffi.new("uint16_t[?]", n + 1)
  local got = native.md_pane_read(self.index, near(whole(col, "col")), near(whole(row, "row")),
                                  c, a, n)
  local attrs = {}
  for i = 1, got do attrs[i] = a[i - 1] end
  return ffi.string(c, got), attrs
end

function Pane:field(row, label, value, fg, bg)
  local l, v = M.cells(label) .. " ", M.cells(tostring(value))
  local b = colour(bg, self.bg)
  return put(self, 0, whole(row, "row"),
             { l, { colour(M.LabelColour), b },
               v .. (" "):rep(self.w - #l - #v), { colour(fg, self.fg), b } },
             self.fg, b)
end

function Pane:bar(col, row, width, fraction, fg, bg)
  if type(fraction) ~= "number" then fail("%s is not a fraction", tostring(fraction)) end
  return self:put(col, row,
                  M.bar_runs(width, fraction, nil, colour(fg, self.fg), colour(bg, self.bg)))
end

-- A pane whose layout has gone (pane.gone): its methods do nothing (each
-- of Pane's, so none is missed), giving what a pane would
local function nothing() end
local Gone = { gone = true }
Gone.__index = Gone
for k, f in pairs(Pane) do if type(f) == "function" then Gone[k] = nothing end end
function Gone.put(_, col) return col end
Gone.bar = Gone.put
function Gone.field() return 0 end
function Gone.page() return 0 end
Gone.back = Gone.page
function Gone.read() return "", {} end

local Columns, Rows = 0, 0
M.background = setmetatable({ index = 0, name = "background", kind = "background",
                              x = 0, y = 0, w = 0, h = 0, fg = Fg, bg = Bg }, Pane)

local info = ffi.new("md_screen_info")
function M.size()
  native.md_screen_stats(info, 0)
  Columns, Rows = info.columns, info.rows
  M.background.w, M.background.h = Columns, Rows
  return Columns, Rows
end

-- The part of the screen inside the margins (screen.margin_x, margin_y:
-- what a TV may not show), as x, y, w, h in cells
function M.area()
  local columns, rows = M.size()
  local s = config.current.screen
  local mx = max(0, min(s.margin_x, floor((columns - 3) / 2)))
  local my = max(0, min(s.margin_y, floor((rows - 3) / 2)))
  return mx, my, columns - 2 * mx, rows - 2 * my
end

-- The screen's columns and rows (asked again while there are none: before
-- the first layout)
local function edges()
  if Columns == 0 then M.size() end
  return Columns, Rows
end

function M.text(x, y, text, fg, bg)
  return M.background:put(x, y, text, fg, bg)
end

---------------------------------------------------------------------------
-- Lines and their joins

local Styles = { none = 0, single = 1, double = 2 }
local ArmsOf = cp437.arms               -- byte -> { up, down, left, right }
local ByArms = {}                       -- up*27 + down*9 + left*3 + right -> byte
do
  local bytes = {}
  for b, a in pairs(ArmsOf) do
    ByArms[a[1] * 27 + a[2] * 9 + a[3] * 3 + a[4]] = b
    bytes[#bytes + 1] = b
  end
  table.sort(bytes)
  -- the nearest for the rest: an arm added or taken away costs most (the
  -- more if its opposite is not there), a single made double less than a
  -- double made single
  local Opposite = { 2, 1, 4, 3 }
  for k = 1, 80 do
    if not ByArms[k] then
      local want = { floor(k / 27) % 3, floor(k / 9) % 3, floor(k / 3) % 3, k % 3 }
      local best, cost = nil, math.huge
      for _, b in ipairs(bytes) do
        local a, c = ArmsOf[b], 0
        for i = 1, 4 do
          if (a[i] == 0) ~= (want[i] == 0) then
            c = c + 10 + (want[Opposite[i]] == 0 and 3 or 0)
          elseif a[i] > want[i] then c = c + 1
          elseif a[i] < want[i] then c = c + 2 end
        end
        if c < cost then best, cost = b, c end
      end
      ByArms[k] = best
    end
  end
  ByArms[0] = 32
end

local cbuf = ffi.new("char[1]")

-- A background cell given arms (up, down, left, right), joined with the
-- line already there
local function join(x, y, u, d, l, r, a)
  if x >= Columns or y >= Rows then return end
  if native.md_pane_read(0, x, y, cbuf, nil, 1) ~= 1 then return end
  local old = ArmsOf[cbuf[0] % 256]             -- (char is signed in the FFI)
  if old then
    if u == 0 then u = old[1] end
    if d == 0 then d = old[2] end
    if l == 0 then l = old[3] end
    if r == 0 then r = old[4] end
  end
  native.md_pane_put(0, x, y, char(ByArms[u * 27 + d * 9 + l * 3 + r]), 1, nil, a)
end

local function style(s)
  local n = Styles[s or "single"]
  if not n then fail("%s is not a line style (single, double, none)", tostring(s)) end
  return n
end

function M.hline(x, y, w, st, fg, bg)
  whole(x, "x"); whole(y, "y"); whole(w, "w")
  local s, a = style(st), M.attr(fg, bg)
  if s == 0 then return end
  local columns = edges()
  for i = 0, min(w, columns - x) - 1 do              -- (cut at the edge)
    join(x + i, y, 0, 0, i > 0 and s or 0, i < w - 1 and s or 0, a)
  end
end

function M.vline(x, y, h, st, fg, bg)
  whole(x, "x"); whole(y, "y"); whole(h, "h")
  local s, a = style(st), M.attr(fg, bg)
  if s == 0 then return end
  local _, rows = edges()
  for i = 0, min(h, rows - y) - 1 do
    join(x, y + i, i > 0 and s or 0, i < h - 1 and s or 0, 0, 0, a)
  end
end

M.Aligns = { left = true, centre = true, right = true }
local Aligns = M.Aligns

function M.indent(n, width, align)
  local room = max(0, width - n)
  if align == "right" then return room end
  if align == "centre" then return floor(room / 2) end
  return 0
end

-- A title on a frame's top line
local function title(x, y, w, text, align, fg, bg)
  local t = " " .. M.cells(text) .. " "
  local room = w - 4
  if room < 1 then return end
  t = t:sub(1, room)
  local at = x + 2 + M.indent(#t, room, align)
  native.md_pane_put(0, near(at), near(y), t, #t, nil, M.attr(fg, bg))
end

function M.box(x, y, w, h, opts)
  opts = opts or {}
  whole(x, "x"); whole(y, "y"); whole(w, "w"); whole(h, "h")
  if w < 2 or h < 2 then fail("a box is at least 2 x 2 (%d x %d)", w, h) end
  local s, a = style(opts.style), M.attr(opts.fg, opts.bg)
  if opts.align and not Aligns[opts.align] then
    fail("%s is not an alignment (left, centre, right)", tostring(opts.align))
  end
  local columns, rows = edges()
  if opts.fill and x < columns then
    local n = min(w, columns - x)
    local blank = (" "):rep(n)
    for row = y, min(y + h, rows) - 1 do native.md_pane_put(0, x, row, blank, n, nil, a) end
  end
  if s > 0 and opts.join == false then           -- drawn over what is there
    local n = min(w, columns - x)
    if n > 0 then
      local h1, v1 = char(ByArms[s * 3 + s]), char(ByArms[s * 27 + s * 9])
      local m = min(w - 2, n)                   -- (cut at the edge first: SC9)
      local top = char(ByArms[s * 9 + s]) .. h1:rep(m) .. char(ByArms[s * 9 + s * 3])
      if y < rows then native.md_pane_put(0, x, y, top, n, nil, a) end
      if y + h - 1 < rows then
        local bottom = char(ByArms[s * 27 + s]) .. h1:rep(m) .. char(ByArms[s * 27 + s * 3])
        native.md_pane_put(0, x, y + h - 1, bottom, n, nil, a)
      end
      for i = 1, min(h - 2, rows - y - 1) do
        native.md_pane_put(0, x, y + i, v1, 1, nil, a)
        if x + w - 1 < columns then native.md_pane_put(0, x + w - 1, y + i, v1, 1, nil, a) end
      end
    end
  elseif s > 0 then
    join(x, y, 0, s, 0, s, a)
    join(x + w - 1, y, 0, s, s, 0, a)
    join(x, y + h - 1, s, 0, 0, s, a)
    join(x + w - 1, y + h - 1, s, 0, s, 0, a)
    for i = 1, min(w - 2, columns - x) do            -- (cut at the edges)
      join(x + i, y, 0, 0, s, s, a)
      join(x + i, y + h - 1, 0, 0, s, s, a)
    end
    for i = 1, min(h - 2, rows - y) do
      join(x, y + i, s, s, 0, 0, a)
      join(x + w - 1, y + i, s, s, 0, 0, a)
    end
  end
  if opts.title then
    title(x, y, w, opts.title, opts.align, opts.title_fg or M.TitleColour, opts.bg)
  end
end

local abuf = ffi.new("uint16_t[?]", MaxCells)

function M.blit(pane, x, y, art, first)
  pane = pane or M.background
  if pane.gone then return end                    -- (its index may be another pane's now)
  whole(x, "x"); whole(y, "y")
  first = whole(first or 1, "first")
  if type(art) ~= "table" or type(art.rows) ~= "table" then fail("not a picture (no rows)") end
  local rows = art.rows
  local per = art.colours == 256 and 2 or 1      -- attribute bytes a cell
  for i = max(first, 1), #rows do
    local row = y + i - first
    if pane.h > 0 and row >= pane.h then break end         -- (below the pane)
    local r = rows[i]
    local chars, attrs = type(r) == "table" and r[1], type(r) == "table" and r[2]
    if type(chars) ~= "string" or type(attrs) ~= "string" or #attrs < #chars * per then
      fail("picture row %d: not { chars, attrs }", i)
    end
    local n = min(#chars, MaxCells)
    for k = 0, n - 1 do
      if per == 1 then
        local b = byte(attrs, k + 1)
        abuf[k] = b % 16 + 256 * floor(b / 16)
      else
        abuf[k] = byte(attrs, 2 * k + 1) + 256 * byte(attrs, 2 * k + 2)
      end
    end
    write(pane, x, row, #chars > n and chars:sub(1, n) or chars, abuf, 0)
  end
end

function M.art(art)
  local rows = type(art) == "table" and art.rows
  if type(rows) ~= "table" then return nil, "not a picture (no rows)" end
  local per, width = art.colours == 256 and 2 or 1, 0
  for i, r in ipairs(rows) do
    local chars, attrs = type(r) == "table" and r[1], type(r) == "table" and r[2]
    if type(chars) ~= "string" or type(attrs) ~= "string" or #attrs < #chars * per then
      return nil, ("not a picture (row %d is not { chars, attrs })"):format(i)
    end
    width = max(width, #chars)
  end
  return per, type(art.w) == "number" and art.w or width
end

-- A picture's file, its size and its running: more is not a picture (the
-- boot's splash runs before the synth is made)
M.MaxPictureBytes, M.MaxPictureInstructions = 1048576, 1000000

-- A picture file (tools/ansi2lua.py): its table, or nil and why
function M.picture(path)
  local text, err = datafile.read(path)
  if not text then return nil, err end
  if #text > M.MaxPictureBytes then
    return nil, ("%s: %d bytes, %d at most for a picture"):format(path, #text, M.MaxPictureBytes)
  end
  local t
  t, err = datafile.run(text, path, {}, { max_instructions = M.MaxPictureInstructions })
  if not t then return nil, err end
  local ok, why = M.art(t)
  if not ok then return nil, path .. ": " .. why end
  return t
end

---------------------------------------------------------------------------
-- Layouts

local Kinds = { text = 1, log = 2 }
local Fields = {
  name = "string", kind = "string", x = "number", y = "number", w = "number", h = "number",
  fg = "colour", bg = "colour", level = "any", source = "any", wrap = "boolean",
  source_width = "number",
  border = "string", border_fg = "colour", border_bg = "colour", title = "string",
  title_fg = "colour", align = "string",
}
local MaxSource = ffi.sizeof(ffi.new("md_pane_spec").source) - 1
M.SourceWidth = native.constants.ScreenSourceWidth      -- a log pane's source column
-- Why C++ refused a layout (md_screen_layout's reasons, luaapi.h; Lua
-- checks the others before)
local Reasons = { [3] = "empty, or off the screen", [4] = "overlaps a pane before it" }

M.panes = {}
local by_name = {}

-- The layouts asked for, the last on top. The top one is shown; under them all is the
-- setting's (screen.panes). When one goes, the one before it is back. Each is
--   { key = its script (false: MiniDexed), which has one, or a page over the rest itself,
--     owner = its script (nil: none), cover = true: a page over the rest (panels.overlay),
--     which another layout ends,
--     show = fn(): laid out (again): true; or nil, why, and true if the screen is not as
--                it was,
--     gone = fn(): it is no more (called whatever ended it),
--     setting = true: it shows the setting's,
--     panes, names, specs: screen.layout's own, kept for when it is back }
-- A change makes a new list, as one may come while another is shown (from a handler).
--   screen.put_layout(entry)     on top, and shown (the one of its key goes): true, or nil
--                                and why (the screen and the list as they were)
--   screen.drop_layouts(out [, still])   those out(entry) says go; true, or nil and why the
--                                one then on top could not be shown (the next one was).
--                                still: nothing is shown in their place
--   screen.top_layout()          the entry on top, or nil (the setting's)
--   screen.again()               the one on top shown again; as drop_layouts
--   screen.set_panes(list, on)   these panes on the screen: what panels' show does. on:
--                                { frames = fn(panes): their frames drawn on the background,
--                                each time it is cleared, covered = fn(): another's are there }
local layouts = {}
local foot = {}                 -- the setting's: its panes, names and specs, kept in the same way
local laid = {}                 -- the one that M.panes is of: one of layouts, foot, or what set_panes was given

local function is_asked(e)
  for _, other in ipairs(layouts) do if other == e then return true end end
  return e == foot
end

-- What is in the panes, for when they are back (p.under)
local function contents(panes)
  local out = {}
  for i, p in ipairs(panes) do
    local n = p.w * p.h
    if p.kind == "text" then
      local under = { chars = ffi.new("char[?]", n), attrs = ffi.new("uint16_t[?]", n) }
      for r = 0, p.h - 1 do
        native.md_pane_read(p.index, 0, r, under.chars + r * p.w, under.attrs + r * p.w, p.w)
      end
      out[i] = under
    else out[i] = { lines = {} } end    -- (C++ keeps a log pane's lines for its place)
  end
  return out
end

local function put_back(panes)
  for _, p in ipairs(panes) do
    local under = p.under
    p.under = nil
    if under and under.lines then
      if under.cleared then p:clear() end
      for _, l in ipairs(under.lines) do native.md_pane_print(p.index, l[1], l[2], l[3]) end
    elseif under then
      for r = 0, p.h - 1 do
        native.md_pane_put(p.index, 0, r, under.chars + r * p.w, p.w, under.attrs + r * p.w, 0)
      end
    end
  end
end

-- These panes on the screen, entry's (nil: no one's to keep), in place of those there: 0,
-- or C++'s reason why not
local function lay(entry, panes, names, specs)
  local replaced = entry == laid and panes ~= M.panes   -- (its own, by others)
  local kept = not replaced and is_asked(laid) and contents(M.panes)
  local r = native.md_screen_layout(specs, #panes)
  if r ~= 0 then return r end
  for i, p in ipairs(M.panes) do
    if kept then p.under = kept[i] else setmetatable(p, Gone) end
  end
  laid, M.panes, by_name, shown_specs, shown_n = entry, panes, names, specs, #panes
  return 0
end

-- A pane of a layout checked: its pane object; its md_pane_spec (of specs) filled
local function check(i, p, specs)
  local spec = specs[i - 1]
  if type(p) ~= "table" then fail("not a table") end
  for k, v in pairs(p) do
    local f = Fields[k]
    if not f then fail("%s is not a field of a pane", tostring(k)) end
    if (f == "string" or f == "number" or f == "boolean") and type(v) ~= f then
      fail("%s is not a %s", k, f)
    end
  end
  local kind = Kinds[p.kind or "log"]
  if not kind then fail("%s is not a kind of pane (log, text)", p.kind) end
  for _, k in ipairs { "x", "y", "w", "h" } do         -- (a frame's inside still a uint16_t)
    if whole(p[k], k) >= Far then fail("%s %d is off the screen", k, p[k]) end
  end
  local border = style(p.border or "none")
  local inset = border > 0 and 1 or 0
  if border > 0 and (p.w < 3 or p.h < 3) then fail("a framed pane is at least 3 x 3") end
  local level = p.level == nil and config.LogLevels.debug or p.level
  if level == "none" then level = 0 end
  level = config.LogLevels[level] or level
  if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > config.LogLevels.debug then
    fail("level %s is not none, error, warning, notice or debug", tostring(p.level))
  end
  local source = p.source or ""
  if type(source) == "table" then source = table.concat(source, ",") end
  if type(source) ~= "string" or #source > MaxSource then
    fail("source is not a name or a list of them (%d characters at most)", MaxSource)
  end
  if p.align and not Aligns[p.align] then fail("%s is not left, centre or right", p.align) end
  if p.source_width ~= nil and whole(p.source_width, "source_width") > 255 then
    fail("source_width %d is over 255", p.source_width)
  end
  local fg, bg = colour(p.fg, Fg), colour(p.bg, Bg)
  M.attr(p.border_fg, p.border_bg)              -- (checked now: redraw draws them)
  colour(p.title_fg or M.TitleColour)
  spec.x, spec.y, spec.w, spec.h = p.x + inset, p.y + inset, p.w - 2 * inset, p.h - 2 * inset
  spec.kind, spec.attr, spec.level = kind, fg + 256 * bg, level
  spec.wrap = p.wrap == false and 0 or 1
  spec.source_width = p.source_width == nil and M.SourceWidth or p.source_width
  ffi.copy(spec.source, source)
  return setmetatable({ index = i, name = p.name, kind = p.kind or "log", fg = fg, bg = bg,
                        x = spec.x, y = spec.y, w = spec.w, h = spec.h,
                        level = level, source = source, specs = specs,
                        spec = util.copy(p) }, Pane)    -- (redraw reads it: not the caller's)
end

-- The frames of a list of panes (joined, in order), and their titles
local function pane_frames(panes)
  for _, pane in ipairs(panes) do
    local p = pane.spec
    if p.border and p.border ~= "none" then
      M.box(p.x, p.y, p.w, p.h, { style = p.border, fg = p.border_fg, bg = p.border_bg })
    end
  end
  for _, pane in ipairs(panes) do
    local p = pane.spec
    if p.title then
      title(p.x, p.y, p.w, p.title, p.align, p.title_fg or M.TitleColour, p.border_bg)
    end
  end
end

-- The background: cleared, the frames, the hook. before: the layout there was, if it is another's now
function M.redraw(before)
  native.md_pane_clear(0, M.background.fg + 256 * M.background.bg)
  fault.call("screen frames", laid.frames or pane_frames, M.panes)
  if before and before.covered then fault.call("screen", before.covered) end
  hooks.run("screen.layout", M.panes)
end

-- A list of panes on the screen (nil: the default), entry's: true, or nil and why
local function set_layout(list, entry)
  if list == nil then           -- one log pane, within the margins
    local x, y, w, h = M.area()
    list = { { name = "log", x = x, y = y, w = w, h = h } }
  end                           -- (an empty list: no panes, all background)
  if type(list) ~= "table" then return nil, "a layout is a list of panes" end
  if #list > config.platform.MaxPanes then
    return nil, ("%d panes, %d at most"):format(#list, config.platform.MaxPanes)
  end
  local specs = ffi.new("md_pane_spec[?]", #list)
  local panes, names = {}, {}
  for i, p in ipairs(list) do
    local ok, pane = pcall(check, i, p, specs)
    if not ok then
      local name = type(p) == "table" and type(p.name) == "string" and (" (" .. p.name .. ")") or ""
      return nil, ("pane %d%s: %s"):format(i, name, (tostring(pane):gsub("^screen: ", "")))
    end
    if pane.name then
      if names[pane.name] then return nil, ("two panes named %s"):format(pane.name) end
      names[pane.name] = pane
    end
    panes[i] = pane
  end
  local before = laid
  local r = lay(entry, panes, names, specs)
  if r ~= 0 then
    local n, why = r % 256, floor(r / 256)
    local name = list[n] and list[n].name
    return nil, ("pane %d%s: %s"):format(n, name and (" (" .. name .. ")") or "",
                                          Reasons[why] or ("refused (%d)"):format(why))
  end
  entry.panes, entry.names, entry.specs = panes, names, specs
  M.redraw(before ~= entry and before or nil)
  return true
end
function M.set_panes(list, on) return set_layout(list, on or {}) end

function M.top_layout() return layouts[#layouts] end

function M.layout_owner()
  for i = #layouts, 1, -1 do
    if not layouts[i].cover then return layouts[i].owner end
  end
end

function M.pane(name)
  local owner = hooks.owner_now()
  local panes, names = M.panes, by_name
  if owner then                 -- (its own, also with another over it)
    for _, e in ipairs(layouts) do
      if e.key == owner and e.panes then panes, names = e.panes, e.names end
    end
  end
  if type(name) == "number" then return panes[name] end
  return names[name] or by_name[name]
end

-- The picture alone on the screen, centred, row rows down: C++'s panes
-- taken away (the pane objects stay), the background cleared
local function show_alone(art, row)
  local _, w = M.art(art)
  native.md_screen_layout(nil, 0)
  native.md_pane_clear(0, M.background.fg + 256 * M.background.bg)
  M.blit(nil, max(0, floor((Columns - w) / 2)), row, art)
end

function M.splash(art, ms, row)
  local s = config.current.screen
  ms, row = whole(ms or s.splash_ms, "ms"), whole(row or s.splash_row, "row")
  ms = min(ms, 0xFFFFFFFF)      -- (an unsigned to C++, which keeps it to its most)
  local err
  if type(art) == "string" then
    art, err = M.picture(art)
    if not art then return nil, err end
  end
  local ok
  ok, err = M.art(art)
  if not ok then return nil, err end
  local cols, rows = M.size()
  if cols == 0 then return nil, "no screen" end
  -- every cell kept (pane 0 reads them all), for the background and the
  -- text panes after (log panes take their lines from the log again)
  local snap, chars = {}, ffi.new("char[?]", cols)
  for y = 0, rows - 1 do
    local a = ffi.new("uint16_t[?]", cols)
    native.md_pane_read(0, 0, y, chars, a, cols)
    snap[y] = { ffi.string(chars, cols), a }
  end
  ok, err = pcall(show_alone, art, row)
  if ok then native.md_screen_freeze(ms) end
  native.md_screen_layout(shown_specs, shown_n)
  for y = 0, rows - 1 do
    native.md_pane_put(0, 0, y, snap[y][1], cols, snap[y][2], 0)
  end
  for _, p in ipairs(M.panes) do
    if p.kind == "text" then
      for r = 0, p.h - 1 do
        local c = snap[p.y + r]
        if c then
          native.md_pane_put(p.index, 0, r, c[1]:sub(p.x + 1, p.x + p.w), p.w, c[2] + p.x, 0)
        end
      end
    end
  end
  if not ok then return nil, err end
  return true
end

function M.boot_splash()
  local s = config.current.screen
  if s.splash == "" or M.size() == 0 then return end
  local art, err = M.picture(s.splash)
  local ok = art ~= nil
  if ok then ok, err = pcall(show_alone, art, s.splash_row) end
  if not ok then
    fault.warn(config.File:match("[^/]*$"), ("screen.splash: %s"):format(tostring(err)))
    return
  end
  native.md_screen_fade(s.splash_fade_ms, s.splash_ms, floor(s.splash_ease * 1000 + 0.5),
                        s.splash_white_ms)
end

---------------------------------------------------------------------------
-- The settings

local function rate(cfg)
  native.md_screen_rate(cfg.screen.fps, cfg.screen.budget_us)
end

-- M.LogColours to C++, in md_screen_log_colours's order
local LogOrder = { "panic", "error", "warning", "notice", "debug", "prefix" }
local log_attrs = ffi.new("uint16_t[?]", #LogOrder)
local function log_colours()
  for i, k in ipairs(LogOrder) do
    local c, bg = M.LogColours[k], nil
    if type(c) == "table" then c, bg = c[1], c[2] end
    log_attrs[i - 1] = c and colour(c) + 256 * colour(bg, Bg) or 0
  end
  native.md_screen_log_colours(log_attrs, #LogOrder)
end

-- entry's panes on the screen again, with what was in them, and put there since
local function lay_again(entry)
  local before = laid
  if lay(entry, entry.panes, entry.names, entry.specs) ~= 0 then return nil, "refused" end
  M.redraw(before ~= entry and before or nil)
  if laid == entry then put_back(entry.panes) end       -- (else a handler laid out another)
  return true
end

-- The setting's layout, made anew from it (also if another lies over it): true, or nil and
-- why (warned)
local function apply_layout(cfg)
  local ok, err = set_layout(cfg.screen.panes, foot)
  if not ok then
    local kept = #M.panes > 0   -- (at the start: the default, which the panes match)
    fault.warn(config.File:match("[^/]*$"), ("screen.panes: %s (%s)"):format(err,
               kept and "the layout kept" or "the default layout"))
    if not kept then set_layout(nil, foot) end
  end
  return ok, err
end

-- ... or as it was, if it was there before
local function show_setting()
  if foot.panes and laid ~= foot then return lay_again(foot) end
  return apply_layout(config.current)
end

-- The list without those out(entry) says, and those
local function sorted_out(out)
  local kept, gone = {}, {}
  for _, e in ipairs(layouts) do
    local to = out(e) and gone or kept
    to[#to + 1] = e
  end
  return kept, gone
end

local function ended(gone)
  for _, e in ipairs(gone) do
    if laid ~= e then           -- (its panes kept for it; those on the screen go as the next come)
      for _, p in ipairs(e.panes or {}) do setmetatable(p, Gone) end
    end
    if e.gone then e.gone() end
  end
end

function M.again()
  local why
  for _ = 1, #layouts do
    local top = layouts[#layouts]
    if not top then break end
    local ok, done, err = hooks.as(top.owner, top.show)
    if ok and done then
      if why then return nil, why end
      return true
    end
    err = tostring(ok and err or done)
    fault.warn("screen", "a layout could not be shown again: " .. err)
    why = why or err
    local gone
    layouts, gone = sorted_out(function(e) return e == top end)
    ended(gone)
  end
  show_setting()
  if why then return nil, why end
  return true
end

function M.put_layout(entry)
  local before = layouts
  local rest, gone = sorted_out(function(e)
    return e.key == entry.key or e.cover and not entry.cover
  end)
  rest[#rest + 1] = entry
  layouts = rest
  local ok, err, broken = entry.show()
  if not ok then
    layouts = before
    if broken then M.again() end
    return nil, err
  end
  for i = #gone, 1, -1 do if gone[i] == entry then table.remove(gone, i) end end    -- (it was there already)
  ended(gone)
  return true
end

function M.drop_layouts(out, still)
  local top, gone = layouts[#layouts], nil
  layouts, gone = sorted_out(out)
  ended(gone)
  if layouts[#layouts] ~= top and not still then return M.again() end
  return true
end

function M.layout(list)
  local owner, ok, err = hooks.owner_now(), nil, nil
  if list == nil and not owner then
    local gone
    layouts, gone = {}, layouts
    ended(gone)
    ok, err = show_setting()
  else
    local entry = { key = owner or false, owner = owner, setting = list == nil }
    function entry.show()
      if entry.setting then return show_setting() end
      if entry.panes then return lay_again(entry) end
      return set_layout(list, entry)
    end
    ok, err = M.put_layout(entry)
  end
  if not ok then return nil, "screen: " .. err end
  return true
end

function M.configure(cfg)
  rate(cfg)
  local ok, err = pcall(log_colours)
  if not ok then fault.warn(config.File:match("[^/]*$"), "modules.screen.LogColours: " .. tostring(err)) end
  apply_layout(cfg)
end

local blanked = false

function M.blank(on)
  blanked = on and true or false
  native.md_screen_blank(blanked and 1 or 0)
end

function M.blanked() return blanked end

-- As at the start: the palette's own colours, the background's, the
-- setting's layout, rate and log colours
function M.reset()
  native.md_screen_reset()
  blanked = false               -- (C++ shows it again)
  forget_defined()
  M.background.fg, M.background.bg = Fg, Bg
  hooks.run("screen.reset")
  local gone
  layouts, gone = {}, layouts
  ended(gone)
  M.configure(config.current)
end

function M.stats(reset)
  local s = ffi.new("md_screen_info")
  native.md_screen_stats(s, reset and 1 or 0)
  return s
end

hooks.point("screen.reset", "tell")
hooks.watch("screen.layout", function() M.redraw() end)
config.on_change({ "screen.fps", "screen.budget_us" }, rate)
-- (a script's layout stays: the setting's comes back when the script goes)
config.on_change({ "screen.panes", "screen.margin_x", "screen.margin_y" }, function(cfg)
  if laid == foot then apply_layout(cfg) return end
  for _, p in ipairs(foot.panes or {}) do setmetatable(p, Gone) end
  foot.panes = nil              -- (made anew once it is back)
end)
-- A script's layout goes with it: the one before is back. So do its colours.
hooks.on_release("screen", function(owner)
  local names = {}
  for name in pairs(definer) do names[#names + 1] = name end
  table.sort(names)             -- (the places given back in the same order each time)
  for _, name in ipairs(names) do M.undefine(name, owner) end
  for n, top in pairs(recoloured) do
    local rest = util.unstack(top, owner)
    recoloured[n] = rest
    if rest ~= top then
      native.md_screen_palette(n, rest and rest.rgb or places[n] and places[n].rgb or 0xFFFFFFFF)
    end
  end
  M.drop_layouts(function(e) return e.owner == owner end)
end)

return M
