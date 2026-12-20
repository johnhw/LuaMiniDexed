-- screen.lua: the HDMI console (notes/hdmi.md §4; C++: core/screenconsole.cpp).
--
-- The screen is a grid of cells (192 x 60 at 1080p), counted from 0, each a
-- character of code page 437 in a colour. A layout splits it into panes, up
-- to 16 (the setting screen.panes; nil: one log pane, the whole screen
-- within the margins, screen.margin_x and margin_y: screen.area()):
--   log panes   the log's lines, filtered by severity and source, and lines
--               printed to them; they scroll by themselves
--   text panes  what scripts put there, at places in the pane
-- Every cell no pane has is the background (screen.background): frames,
-- titles, and whatever a script draws there.
--
--   screen.configure(cfg)   applies cfg.screen (main.lua's boot)
--   screen.area()           x, y, w, h: the part within the margins (cells)
--   screen.layout(panes)    a layout (the setting's form, below); true, or
--                           nil and why (the old layout stays). Every cell
--                           is cleared, then the frames and titles drawn,
--                           then the hook screen.layout run (below)
--   screen.pane(name)       a pane, by name or number (1 on), or nil
--   screen.panes            the layout's panes, in order
--   screen.background       pane 0: every cell no pane has (places are the
--                           screen's)
--   screen.redraw()         the background again: frames, titles, the hook
--   screen.reset()          as at the start: the palette's colours, the
--                           setting's layout (a full reset does this)
--   screen.size()           columns, rows (0, 0: no screen)
--   screen.stats(reset)     the console's counts and the main loop's times
--                           (md_screen_info: see lua_support/luaapi.h)
--
-- Panes (pane objects; col and row from 0, in the pane; text is UTF-8, see
-- below; fg and bg are colours, default the pane's own):
--   pane:put(col, row, text, fg, bg)  cells from (col, row), cut at the
--                           pane's edge; returns the column after them.
--                           text may be a list of runs, each text then its
--                           colour (a colour or { fg, bg }):
--                             pane:put(0, 3, { "Vol ", "dim", "100", "bright_white" })
--   pane:print(text, fg, bg)          a line (or lines) into a log pane
--   pane:clear(fg, bg)      every cell blank; fg and bg become the pane's
--                           (a log pane forgets its lines)
--   pane:page(rows)         a log pane paged back (< 0: forward); the rows
--                           it is back (0: following the log again)
--   pane:read(col, row, n)  the cells there, as code page 437: chars, attrs
--   pane:field(row, label, value, fg, bg)  "label value" on a row, padded to
--                           the pane's width (the label in M.LabelColour)
--   pane:bar(col, row, width, fraction, fg, bg)  a bar, in half cells
--   pane:toggle(col, row, label, on, fg, bg)     the label, its colours
--                           swapped when on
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
--   screen.blit(pane_or_nil, x, y, art, first)  a picture: { rows = { {
--                           chars, attrs }, ... } }, raw code page 437;
--                           attrs a byte a cell (fg | bg << 4, the 16
--                           colours) or, with colours = 256, two (fg, bg),
--                           from its row first (default 1; to scroll a tall
--                           one), cut at the pane's edges; nil: the
--                           background
--   screen.picture(path)    a picture file (tools/ansi2lua.py makes them from
--                           ANSI art; SD:/pictures has some): its table, or
--                           nil and why
--   screen.splash(picture, ms, row)   a picture (or its path) alone on the
--                           screen, centred across it, row rows down
--                           (default 8), shown at once and held for ms
--                           (default 500, at most 10000); the layout is made
--                           again behind it at once, and the log and
--                           scripts go on as ever, showing when it ends.
--                           true, or nil and why
--   screen.boot_splash()    the splash at power on (the kernel calls it after
--                           the screen starts, before the sound does): the
--                           picture screen.splash, centred, splash_row down,
--                           faded in from white over splash_fade_ms (eased:
--                           splash_ease), held splash_ms; the boot waits
-- A line drawn onto another joins it: the cell's arms are added (┬ ├ ┼ ╦,
-- and the nearest where code page 437 has none for a mix of single and
-- double), the new line's arms replacing the old's where both have one.
--
-- Colours: by name (M.colours: black, red, green, yellow, blue, magenta,
-- cyan, white, then bright_ of each; grey, gray and dim are bright_black)
-- or by the palette's place, 0-255: the 16 named, then xterm's 256-colour
-- set (16-231 a 6 x 6 x 6 cube, 232-255 greys)
--   screen.define(name, 0xRRGGBB)   a colour of a script's own, by name:
--                           it takes a palette place of its own (from 255
--                           down; the same RGB again shares one); returns
--                           the place. A layout's design keeps its exact
--                           colours this way
--   screen.attr(fg, bg)     the cell attribute, fg + 256 * bg
--   screen.palette(colour, 0xRRGGBB)   a place's RGB (every cell drawn again)
--   screen.rgb(r, g, b)     0xRRGGBB from 0-255 each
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
--   border   "single", "double" or "none" (default)
--   border_fg, border_bg   the frame's colours (default white on black)
--   title    on the frame's top line; title_fg its colour (bright_white),
--            align "left" (default), "centre" or "right"
--
-- The hook screen.layout (panes) runs after a layout's frames are drawn,
-- and whenever its handlers change: what a script draws on the background
-- (headers, pictures), it draws there, so the screen can always be made
-- again. Every call here does nothing if there is no screen.

local ffi = require "ffi"
local native = require "native"
local config = require "config"
local hooks = require "hooks"
local util = require "util"
local cp437 = require "cp437"
local datafile = require "datafile"

local log = util.logger("screen")
local byte, char, floor, min = string.byte, string.char, math.floor, math.min

local M = {}

M.Missing = "?"                 -- a character code page 437 lacks
M.LabelColour = "bright_black"  -- pane:field's labels
M.MaxPanes = 16

M.colours = {
  black = 0, red = 1, green = 2, yellow = 3, blue = 4, magenta = 5, cyan = 6, white = 7,
  bright_black = 8, bright_red = 9, bright_green = 10, bright_yellow = 11,
  bright_blue = 12, bright_magenta = 13, bright_cyan = 14, bright_white = 15,
  grey = 8, gray = 8, dim = 8,
}

local function fail(fmt, ...)
  error("screen: " .. fmt:format(...), 0)
end

M.Colours = 256                 -- the palette's places

local function colour(c, default)
  if c == nil then return default end
  local n = c
  if type(c) == "string" then n = M.colours[c] or M.colours[c:lower()] end
  if type(n) ~= "number" or n % 1 ~= 0 or n < 0 or n >= M.Colours then
    fail("%s is not a colour", tostring(c))
  end
  return n
end
M.colour = colour

function M.attr(fg, bg)
  return colour(fg, 7) + 256 * colour(bg, 0)
end

local function rgb_of(rgb)
  if type(rgb) ~= "number" or rgb % 1 ~= 0 or rgb < 0 or rgb > 0xFFFFFF then
    fail("%s is not 0xRRGGBB", tostring(rgb))
  end
  return rgb
end

function M.palette(c, rgb)
  native.md_screen_palette(colour(c), rgb_of(rgb))
end

function M.rgb(r, g, b)
  local function byte_of(v) return math.max(0, math.min(255, floor(tonumber(v) or 0))) end
  return byte_of(r) * 65536 + byte_of(g) * 256 + byte_of(b)
end

-- The colours scripts defined: name -> place, RGB -> place; places are
-- taken from 255 down, as far as 16 (screen.reset forgets them)
local defined, by_rgb, next_place = {}, {}, M.Colours - 1

function M.define(name, rgb)
  if type(name) ~= "string" or name == "" then fail("%s is not a colour's name", tostring(name)) end
  rgb = rgb_of(rgb)
  local n = defined[name]
  if not n or by_rgb[rgb] ~= n then
    n = by_rgb[rgb]
    if not n then
      if next_place < 16 then fail("no palette place left for %s", name) end
      n, next_place = next_place, next_place - 1
      by_rgb[rgb] = n
      native.md_screen_palette(n, rgb)
    end
  end
  defined[name], M.colours[name] = n, n
  return n
end

local function forget_defined()
  for name in pairs(defined) do M.colours[name] = nil end
  defined, by_rgb, next_place = {}, {}, M.Colours - 1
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
    if u and (u < 0x20 or u == 0x7F) then out[#out + 1] = " "   -- (a tab, say)
    elseif u and u < 0x80 then out[#out + 1] = char(u)
    elseif u and ToByte[u] then out[#out + 1] = char(ToByte[u])
    else out[#out + 1] = M.Missing end
    i = i + len
  end
  return table.concat(out)
end

---------------------------------------------------------------------------
-- Panes

local Pane = {}
Pane.__index = Pane

local function whole(v, what)
  if type(v) ~= "number" or v % 1 ~= 0 or v < 0 then
    fail("%s: %s is not a whole number from 0", what, tostring(v))
  end
  return v
end

-- A place given to C++ (unsigned: 2^32 would become 0): one far past every
-- edge stays past it
local Far = 0xFFFF
local function near(v) return v < Far and v or Far end
local MaxCells = 1024           -- a read's or a bar's most (wider than any screen)

-- text (or runs) at (col, row) of pane n in fg, bg; the column after it
local function put(n, col, row, text, fg, bg)
  if type(text) == "table" and getmetatable(text) ~= Raw then
    for i = 1, #text, 2 do
      local s, c = M.cells(text[i]), text[i + 1]
      local f, b = fg, bg
      if type(c) == "table" then f, b = colour(c[1], fg), colour(c[2], bg)
      elseif c ~= nil then f = colour(c) end
      native.md_pane_put(n, near(col), near(row), s, #s, nil, f + 256 * b)
      col = col + #s
    end
    return col
  end
  local s = M.cells(text)
  native.md_pane_put(n, near(col), near(row), s, #s, nil, fg + 256 * bg)
  return col + #s
end

function Pane:put(col, row, text, fg, bg)
  return put(self.index, whole(col, "col"), whole(row, "row"), text,
             colour(fg, self.fg), colour(bg, self.bg))
end

function Pane:print(text, fg, bg)
  if self.kind ~= "log" then fail("pane %s is not a log pane", self.name or self.index) end
  local a = colour(fg, self.fg) + 256 * colour(bg, self.bg)
  if getmetatable(text) == Raw then
    native.md_pane_print(self.index, text[1], a)
    return
  end
  for line in (tostring(text) .. "\n"):gmatch("([^\n]*)\n") do
    native.md_pane_print(self.index, M.cells(line), a)
  end
end

function Pane:clear(fg, bg)
  self.fg, self.bg = colour(fg, self.fg), colour(bg, self.bg)
  native.md_pane_clear(self.index, self.fg + 256 * self.bg)
end

function Pane:page(rows)
  if type(rows) ~= "number" or rows % 1 ~= 0 then fail("rows: %s is not a whole number", tostring(rows)) end
  return native.md_pane_scroll(self.index, math.max(-Far, math.min(Far, rows)))
end

function Pane:read(col, row, n)
  n = math.min(whole(n or 1, "n"), MaxCells)
  local c, a = ffi.new("char[?]", n + 1), ffi.new("uint16_t[?]", n + 1)
  local got = native.md_pane_read(self.index, near(whole(col, "col")), near(whole(row, "row")), c, a, n)
  local attrs = {}
  for i = 1, got do attrs[i] = a[i - 1] end
  return ffi.string(c, got), attrs
end

function Pane:field(row, label, value, fg, bg)
  local l, v = M.cells(label) .. " ", M.cells(tostring(value))
  local b = colour(bg, self.bg)
  return put(self.index, 0, whole(row, "row"),
             { l, { colour(M.LabelColour), b },
               v .. (" "):rep(self.w - #l - #v), { colour(fg, self.fg), b } },
             self.fg, b)
end

local Full, Half, Empty = "\219", "\221", "\176"        -- █ ▌ ░

function Pane:bar(col, row, width, fraction, fg, bg)
  width = math.min(whole(width, "width"), MaxCells)
  if type(fraction) ~= "number" then fail("%s is not a fraction", tostring(fraction)) end
  if fraction ~= fraction then fraction = 0 end          -- (NaN)
  local halves = floor(math.max(0, math.min(1, fraction)) * width * 2 + 0.5)
  local s = Full:rep(floor(halves / 2)) .. (halves % 2 == 1 and Half or "")
  return self:put(col, row, M.raw(s .. Empty:rep(width - #s)), fg, bg)
end

function Pane:toggle(col, row, label, on, fg, bg)
  fg, bg = colour(fg, self.fg), colour(bg, self.bg)
  if on then fg, bg = bg, fg end
  return self:put(col, row, label, fg, bg)
end

local function new_pane(index, t)
  return setmetatable(t, Pane)
end

local Columns, Rows = 0, 0
M.background = new_pane(0, { index = 0, name = "background", kind = "background",
                              x = 0, y = 0, w = 0, h = 0, fg = 7, bg = 0 })

function M.size()
  local s = ffi.new("md_screen_info")
  native.md_screen_stats(s, 0)
  Columns, Rows = s.columns, s.rows
  M.background.w, M.background.h = Columns, Rows
  return Columns, Rows
end

-- The part of the screen inside the margins (screen.margin_x, margin_y:
-- what a TV may not show), as x, y, w, h in cells
function M.area()
  local columns, rows = M.size()
  local s = config.current and config.current.screen or {}
  local mx = min(s.margin_x or 0, floor((columns - 3) / 2))
  local my = min(s.margin_y or 0, floor((rows - 3) / 2))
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
  local old = ArmsOf[byte(ffi.string(cbuf, 1))]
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
  for i = 0, math.min(w, columns - x) - 1 do              -- (cut at the edge)
    join(x + i, y, 0, 0, i > 0 and s or 0, i < w - 1 and s or 0, a)
  end
end

function M.vline(x, y, h, st, fg, bg)
  whole(x, "x"); whole(y, "y"); whole(h, "h")
  local s, a = style(st), M.attr(fg, bg)
  if s == 0 then return end
  local _, rows = edges()
  for i = 0, math.min(h, rows - y) - 1 do
    join(x, y + i, i > 0 and s or 0, i < h - 1 and s or 0, 0, 0, a)
  end
end

local Aligns = { left = true, centre = true, center = true, right = true }

-- A title on a frame's top line
local function title(x, y, w, text, align, fg, bg)
  local t = " " .. M.cells(text) .. " "
  local room = w - 4
  if room < 1 then return end
  t = t:sub(1, room)
  local at = x + 2
  if align == "right" then at = x + w - 2 - #t
  elseif align == "centre" or align == "center" then at = x + floor((w - #t) / 2) end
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
    local n = math.min(w, columns - x)
    local blank = (" "):rep(n)
    for row = y, math.min(y + h, rows) - 1 do native.md_pane_put(0, x, row, blank, n, nil, a) end
  end
  if s > 0 and opts.join == false then           -- drawn over what is there
    local n = math.min(w, columns - x)
    if n > 0 then
      local h1, v1 = char(ByArms[s * 3 + s]), char(ByArms[s * 27 + s * 9])
      local top = char(ByArms[s * 9 + s]) .. h1:rep(w - 2) .. char(ByArms[s * 9 + s * 3])
      if y < rows then native.md_pane_put(0, x, y, top, n, nil, a) end
      if y + h - 1 < rows then
        local bottom = char(ByArms[s * 27 + s]) .. h1:rep(w - 2) .. char(ByArms[s * 27 + s * 3])
        native.md_pane_put(0, x, y + h - 1, bottom, n, nil, a)
      end
      for i = 1, math.min(h - 2, rows - y - 1) do
        native.md_pane_put(0, x, y + i, v1, 1, nil, a)
        if x + w - 1 < columns then native.md_pane_put(0, x + w - 1, y + i, v1, 1, nil, a) end
      end
    end
  elseif s > 0 then
    join(x, y, 0, s, 0, s, a)
    join(x + w - 1, y, 0, s, s, 0, a)
    join(x, y + h - 1, s, 0, 0, s, a)
    join(x + w - 1, y + h - 1, s, 0, s, 0, a)
    for i = 1, math.min(w - 2, columns - x) do            -- (cut at the edges)
      join(x + i, y, 0, 0, s, s, a)
      join(x + i, y + h - 1, 0, 0, s, s, a)
    end
    for i = 1, math.min(h - 2, rows - y) do
      join(x, y + i, s, s, 0, 0, a)
      join(x + w - 1, y + i, s, s, 0, 0, a)
    end
  end
  if opts.title then
    title(x, y, w, opts.title, opts.align, opts.title_fg or "bright_white", opts.bg)
  end
end

local abuf = ffi.new("uint16_t[?]", MaxCells)

function M.blit(pane, x, y, art, first)
  pane = pane or M.background
  whole(x, "x"); whole(y, "y")
  first = whole(first or 1, "first")
  if type(art) ~= "table" or type(art.rows) ~= "table" then fail("not a picture (no rows)") end
  local rows = art.rows
  local per = art.colours == 256 and 2 or 1      -- attribute bytes a cell
  for i = math.max(first, 1), #rows do
    local row = y + i - first
    if pane.h > 0 and row >= pane.h then break end         -- (below the pane)
    local r = rows[i]
    local chars, attrs = type(r) == "table" and r[1], type(r) == "table" and r[2]
    if type(chars) ~= "string" or type(attrs) ~= "string" or #attrs < #chars * per then
      fail("picture row %d: not { chars, attrs }", i)
    end
    local n = math.min(#chars, MaxCells)
    for k = 0, n - 1 do
      if per == 1 then
        local b = byte(attrs, k + 1)
        abuf[k] = b % 16 + 256 * floor(b / 16)
      else
        abuf[k] = byte(attrs, 2 * k + 1) + 256 * byte(attrs, 2 * k + 2)
      end
    end
    native.md_pane_put(pane.index, near(x), near(row), chars, n, abuf, 0)
  end
end

-- A picture file (tools/ansi2lua.py): its table, or nil and why
function M.picture(path)
  local text, err = datafile.read(path)
  if not text then return nil, err end
  local t
  t, err = datafile.run(text, path, {})
  if type(t) ~= "table" or type(t.rows) ~= "table" then
    return nil, err or (path .. ": not a picture (no rows)")
  end
  return t
end

---------------------------------------------------------------------------
-- Layouts

local Kinds = { text = 1, log = 2 }
local Levels = { none = 0, off = 0, error = 1, warning = 2, notice = 3, debug = 4 }
local Fields = {
  name = "string", kind = "string", x = "number", y = "number", w = "number", h = "number",
  fg = "colour", bg = "colour", level = "any", source = "any", wrap = "boolean",
  border = "string", border_fg = "colour", border_bg = "colour", title = "string",
  title_fg = "colour", align = "string",
}
local Reasons = { "too many panes (%d at most)", "not a kind of pane",
                  "empty, or off the screen", "overlaps a pane before it" }

M.panes = {}
local by_name = {}

-- A pane of a layout checked: its pane object and md_pane_spec
local function check(i, p, spec)
  if type(p) ~= "table" then fail("pane %d is not a table", i) end
  local what = ("pane %d%s"):format(i, type(p.name) == "string" and (" (" .. p.name .. ")") or "")
  for k, v in pairs(p) do
    local f = Fields[k]
    if not f then fail("%s: %s is not a field of a pane", what, tostring(k)) end
    if (f == "string" or f == "number" or f == "boolean") and type(v) ~= f then
      fail("%s: %s is not a %s", what, k, f)
    end
  end
  local ok, err = pcall(function()
    local kind = Kinds[p.kind or "log"]
    if not kind then fail("%s is not a kind of pane (log, text)", p.kind) end
    for _, k in ipairs { "x", "y", "w", "h" } do
      if whole(p[k], k) > Far then fail("%s %d is off the screen", k, p[k]) end
    end
    local border = style(p.border or "none")
    local inset = border > 0 and 1 or 0
    if border > 0 and (p.w < 3 or p.h < 3) then fail("a framed pane is at least 3 x 3") end
    local level = p.level == nil and 4 or Levels[p.level] or p.level
    if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > 4 then
      fail("level %s is not none, error, warning, notice or debug", tostring(p.level))
    end
    local source = p.source or ""
    if type(source) == "table" then source = table.concat(source, ",") end
    if type(source) ~= "string" or #source > 23 then
      fail("source is not a name or a list of them (23 characters at most)")
    end
    if p.align and not Aligns[p.align] then fail("%s is not left, centre or right", p.align) end
    local fg, bg = colour(p.fg, 7), colour(p.bg, 0)
    M.attr(p.border_fg, p.border_bg)
    colour(p.title_fg, 15)
    spec.x, spec.y, spec.w, spec.h = p.x + inset, p.y + inset, p.w - 2 * inset, p.h - 2 * inset
    spec.kind, spec.attr, spec.level = kind, fg + 256 * bg, level
    spec.wrap = p.wrap == false and 0 or 1
    ffi.copy(spec.source, source)
    return new_pane(i, { index = i, name = p.name, kind = p.kind or "log", fg = fg, bg = bg,
                         x = spec.x, y = spec.y, w = spec.w, h = spec.h, spec = p })
  end)
  if not ok then fail("%s: %s", what, tostring(err):gsub("^screen: ", "")) end
  return err
end

-- The background: cleared, the frames (joined, in order), the titles, the
-- hook
function M.redraw()
  native.md_pane_clear(0, 0x07)
  for _, pane in ipairs(M.panes) do
    local p = pane.spec
    if p.border and p.border ~= "none" then
      M.box(p.x, p.y, p.w, p.h, { style = p.border, fg = p.border_fg, bg = p.border_bg })
    end
  end
  for _, pane in ipairs(M.panes) do
    local p = pane.spec
    if p.title then
      title(p.x, p.y, p.w, p.title, p.align, p.title_fg or "bright_white", p.border_bg)
    end
  end
  if hooks.lists["screen.layout"] then hooks.run("screen.layout", M.panes) end
end

function M.layout(list)
  local default = list == nil   -- (an empty list: no panes, all background)
  list = list or {}
  if type(list) ~= "table" then return nil, "screen: a layout is a list of panes" end
  if #list > M.MaxPanes then return nil, ("screen: %d panes, %d at most"):format(#list, M.MaxPanes) end
  local specs = ffi.new("md_pane_spec[?]", math.max(#list, 1))
  local panes, names = {}, {}
  for i, p in ipairs(list) do
    local ok, pane = pcall(check, i, p, specs[i - 1])
    if not ok then return nil, pane end
    if pane.name then
      if names[pane.name] then return nil, ("screen: two panes named %s"):format(pane.name) end
      names[pane.name] = pane
    end
    panes[i] = pane
  end
  local n = #list
  if default then               -- one log pane, within the margins
    local x, y, w, h = M.area()
    specs = ffi.new("md_pane_spec[1]")
    local sp = specs[0]
    sp.x, sp.y, sp.w, sp.h, sp.kind, sp.attr, sp.level, sp.wrap = x, y, w, h, Kinds.log, 7, 4, 1
    panes[1] = new_pane(1, { index = 1, name = "log", kind = "log", fg = 7, bg = 0,
                             x = x, y = y, w = w, h = h, spec = {} })
    names.log = panes[1]
    n = 1
  end
  local r = native.md_screen_layout(specs, n)
  if r ~= 0 then
    local n = r % 256
    local name = list[n] and list[n].name
    return nil, ("screen: pane %d%s: %s"):format(n, name and (" (" .. name .. ")") or "",
                                                 Reasons[floor(r / 256)]:format(M.MaxPanes))
  end
  M.panes, by_name = panes, names
  M.list = not default and list or nil
  M.redraw()
  return true
end

function M.pane(name)
  if type(name) == "number" then return M.panes[name] end
  return by_name[name]
end

function M.splash(art, ms, row)
  ms, row = whole(ms or 500, "ms"), whole(row or 8, "row")
  local err
  if type(art) == "string" then
    art, err = M.picture(art)
    if not art then return nil, err end
  end
  if type(art) ~= "table" or type(art.rows) ~= "table" then return nil, "not a picture (no rows)" end
  local cols, rows = M.size()
  if cols == 0 then return nil, "no screen" end
  local w = art.w or (type(art.rows[1]) == "table" and #tostring(art.rows[1][1])) or 0
  -- every cell kept (pane 0 reads them all), for the background and the
  -- text panes after (log panes take their lines from the log again)
  local keep, snap, cbuf = M.list, {}, ffi.new("char[?]", cols)
  for y = 0, rows - 1 do
    local a = ffi.new("uint16_t[?]", cols)
    native.md_pane_read(0, 0, y, cbuf, a, cols)
    snap[y] = { ffi.string(cbuf, cols), a }
  end
  local ok
  ok, err = M.layout({})
  if not ok then return nil, err end
  native.md_pane_clear(0, 0x07)         -- (not what a layout hook drew)
  ok, err = pcall(M.blit, nil, math.max(0, floor((cols - w) / 2)), row, art)
  if ok then native.md_screen_freeze(math.min(ms, 10000)) end
  M.layout(keep)
  for y = 0, rows - 1 do
    native.md_pane_put(0, 0, y, snap[y][1], cols, snap[y][2], 0)
  end
  for _, p in ipairs(M.panes) do
    if p.kind == "text" then
      for r = 0, p.h - 1 do
        local s = snap[p.y + r]
        if s then native.md_pane_put(p.index, 0, r, s[1]:sub(p.x + 1, p.x + p.w), p.w, s[2] + p.x, 0) end
      end
    end
  end
  if not ok then return nil, err end
  return true
end

function M.boot_splash()
  local s = config.current and config.current.screen
  if not s or not s.splash then return end
  local cols = M.size()
  if cols == 0 then return end
  local art, err = M.picture(s.splash)
  if not art then log.warn("the splash: %s", tostring(err)) return end
  local ok
  ok, err = M.layout({})
  if not ok then log.warn("the splash: %s", tostring(err)) return end
  native.md_pane_clear(0, 0x07)
  local w = art.w or (type(art.rows[1]) == "table" and #tostring(art.rows[1][1])) or 0
  ok, err = pcall(M.blit, nil, math.max(0, floor((cols - w) / 2)), s.splash_row or 8, art)
  if not ok then log.warn("the splash: %s", tostring(err)) return end
  native.md_screen_fade(s.splash_fade_ms or 1000, s.splash_ms or 500,
                        floor((s.splash_ease or 2) * 1000 + 0.5))
end

local function rate(cfg)
  native.md_screen_rate(cfg.screen.fps, cfg.screen.budget_us)
end

local function apply_layout(cfg)
  local ok, err = M.layout(cfg.screen.panes)
  if not ok then
    if #M.panes == 0 then       -- (at the start: the default, which the panes match)
      log.warn("%s (the default layout)", (err:gsub("^screen: ", "")))
      M.layout()
    else
      log.warn("%s (the layout kept)", (err:gsub("^screen: ", "")))
    end
  end
end

-- As at the start: the palette's own colours, the setting's layout and rate
function M.reset()
  native.md_screen_reset()
  forget_defined()
  M.configure(config.current)
end

function M.configure(cfg)
  rate(cfg)
  apply_layout(cfg)
end

function M.stats(reset)
  local s = ffi.new("md_screen_info")
  native.md_screen_stats(s, reset and 1 or 0)
  return s
end

hooks.watch("screen.layout", function() M.redraw() end)
config.on_change({ "screen.fps", "screen.budget_us" }, rate)
config.on_change("screen.panes", apply_layout)
-- the margins: laid out again, by whoever lays out within them (panels.lua
-- sets M.on_area; true if it did), else as the setting has it
config.on_change({ "screen.margin_x", "screen.margin_y" }, function(cfg)
  if not (M.on_area and M.on_area()) then apply_layout(cfg) end
end)

return M
