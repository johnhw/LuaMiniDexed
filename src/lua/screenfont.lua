-- screenfont.lua: reusable CP437 cell fonts for the HDMI screen.
--
--   screenfont.load(name_or_path)   a loaded font; a bundled name; that of a file in SD:/fonts ("mine": mine.lua);
--                                  or an SD:/ path (tools/fetch-ansi-font.py). nil, why on failure.
--   screenfont.list()              the names there are: the bundled ones, then those of SD:/fonts
--   font.height                    the number of screen rows its text occupies
--   screenfont.render(font, text [, options])  a picture for screen.blit, or nil, why.
--       width: pad to this many columns and stop before a glyph that would not fit.
--       align: left (default), centre or right. gap: extra cells between glyphs.
--       fg: colour for every glyph. By default use the font's own colours, or
--           default_fg (white by default) for a monochrome font.
--       height: at least this many rows, the text in their middle.
--       more: a text that does not fit ends in this (".."); the picture's cut is true either way.
--       bg: the canvas colour, also used wherever a font specifies black background.
--
-- A font file returns { height, space, gap, glyphs }. Keys in glyphs are single
-- printable CP437 bytes. Each glyph is a list of rows, from the top. A row is
-- either a string of CP437 bytes or { chars, attrs }, as in a 16-colour screen
-- picture. Rows can be shorter than the widest one. Space advances by space;
-- a missing character tries its uppercase, then "?", then a blank space.
-- Built-in faces carry finer tiles alongside their CP437 approximation.
-- screen.blit uses picture.tiles where present and picture.rows contains
-- the CP437 approximation and its colours.

local datafile = require "datafile"
local lfs = require "lfs"
local screen = require "screen"

local M = {}
local Font = {}
local builtins = {}
local MaxWidth, MaxHeight, MaxGap = 192, 32, 32
local MaxBytes = 256 * 1024

M.Dir = "SD:/fonts"
M.Bundled = { "compact", "block", "wide", "tall", "outline", "shadow", "round", "slab", "italic", "meter", "inline", "signal" }

local function whole(n, lo, hi)
  return type(n) == "number" and n % 1 == 0 and n >= lo and n <= hi
end

local function compile(spec, builtin)
  if not whole(spec.height, 1, MaxHeight) or not whole(spec.space, 1, MaxWidth)
      or not whole(spec.gap, 0, MaxGap) or type(spec.glyphs) ~= "table" then
    return nil, "invalid font height, spacing or glyph table"
  end
  local glyphs = {}
  local fine = builtin and spec.fine
  for ch, rows in pairs(spec.glyphs) do
    if type(ch) ~= "string" or #ch ~= 1 or ch:byte() < 33 or type(rows) ~= "table" then
      return nil, "invalid glyph key or rows"
    end
    local glyph = { width = 0, rows = {} }
    for row, r in pairs(rows) do
      local chars, attrs, tiles = r, nil, nil
      if type(r) == "table" then chars, attrs, tiles = r[1], r[2], fine and r[3] or nil end
      if not whole(row, 1, spec.height) or type(chars) ~= "string" or #chars > MaxWidth
          or (type(r) == "table" and (attrs ~= nil or not fine)
              and (type(attrs) ~= "string" or #attrs ~= #chars))
          or (tiles ~= nil and (type(tiles) ~= "string" or #tiles ~= 2 * #chars)) then
        return nil, ("invalid cells in glyph %q"):format(ch)
      end
      glyph.rows[row] = { chars, attrs, tiles }
      glyph.width = math.max(glyph.width, #chars)
    end
    if glyph.width < 1 then return nil, ("empty glyph %q"):format(ch) end
    glyphs[ch] = glyph
  end
  if next(glyphs) == nil then return nil, "font has no glyphs" end
  return setmetatable({ height = spec.height, space = spec.space, gap = spec.gap,
                        glyphs = glyphs, fine = fine }, Font)
end

local function is_bundled(name)
  for _, b in ipairs(M.Bundled) do if b == name then return true end end
end

function M.list()
  local names, own = {}, {}
  for _, b in ipairs(M.Bundled) do names[#names + 1] = b end
  if lfs.attributes(M.Dir, "mode") == "directory" then
    for file in lfs.dir(M.Dir) do
      local name = file:match("^([^.].*)%.[lL][uU][aA]$")
      if name and not is_bundled(name) then own[#own + 1] = name end
    end
  end
  table.sort(own, function(a, b) return a:lower() < b:lower() end)
  for _, name in ipairs(own) do names[#names + 1] = name end
  return names
end

function M.load(name)
  if getmetatable(name) == Font then return name end
  if type(name) ~= "string" then return nil, "give a font name or path" end
  if builtins[name] then return builtins[name] end
  if is_bundled(name) then
    -- Load bundled glyph data on first use to keep the standard dashboard's boot small.
    local font, why = compile(require("ansifonts").make(name), true)
    builtins[name] = font
    return font, why
  end
  local own = not name:find("[/\\:]")
  local file, why = io.open(own and ("%s/%s.lua"):format(M.Dir, name) or name, "rb")
  if not file then return nil, own and ("no font %s, nor %s/%s.lua"):format(name, M.Dir, name) or why end
  local text, err = file:read(MaxBytes + 1)
  file:close()
  if not text then return nil, err or (name .. ": empty font") end
  if #text > MaxBytes then return nil, name .. ": font file exceeds 256 KiB" end
  local spec
  spec, why = datafile.run(text, name, {}, { max_instructions = 200000 })
  if not spec then return nil, why end
  local font
  font, why = compile(spec)
  if not font then return nil, name .. ": " .. why end
  return font
end

local function palette(o)
  return o.fg and screen.colour(o.fg), screen.colour(o.default_fg or "white"),
         screen.colour(o.bg or "black")
end

function M.render(font, text, o)
  if getmetatable(font) ~= Font then return nil, "load the font first" end
  if o ~= nil and type(o) ~= "table" then return nil, "font options must be a table" end
  o = o or {}
  if o.height ~= nil and not whole(o.height, 0, MaxHeight) then return nil, "invalid font height" end
  local limit, gap, align = o.width or MaxWidth, o.gap or font.gap, o.align or "left"
  if not whole(limit, 0, MaxWidth) or not whole(gap, 0, MaxGap) or not screen.Aligns[align] then
    return nil, "invalid font width, gap or alignment"
  end
  local ok, fg, default_fg, bg = pcall(palette, o)
  if not ok then return nil, fg end
  local plain = string.char(fg or default_fg, bg)
  local function attr(byte)
    local n = byte:byte()
    local ground = math.floor(n / 16) % 8   -- bit 7 of a TheDraw attribute is blink
    return string.char(fg or n % 16, ground > 0 and ground or bg)
  end

  local text_cells = screen.cells(tostring(text or ""):sub(1, 4 * limit))
  local blank = { width = font.space, rows = {} }
  -- The glyphs of cells that fit, how many, how wide
  local function lay(cells)
    local entries, count, used = {}, 0, 0
    for i = 1, #cells do
      local ch = cells:sub(i, i)
      local glyph = blank
      if ch ~= " " then glyph = font.glyphs[ch] or font.glyphs[ch:upper()] or font.glyphs["?"] or blank end
      local left = i == 1 and 0 or gap
      if used + left + glyph.width > limit then break end
      used, count = used + left + glyph.width, count + 1
      entries[count] = glyph
    end
    return entries, count, used
  end
  local entries, count, used = lay(text_cells)
  local cut = count < #text_cells
  if cut and o.more then
    for n = count - 1, 1, -1 do
      local short = text_cells:sub(1, n):gsub(" +$", "") .. o.more
      local e, c, u = lay(short)
      if c == #short then
        entries, count, used = e, c, u
        break
      end
    end
  end

  local width = o.width or used
  local left = screen.indent(used, width, align)
  local right = width - left - used
  local rows, fine = {}, font.fine and {}
  local height = math.max(font.height, o.height or 0)
  local above = math.floor((height - font.height) / 2)
  for k = 1, height do rows[k] = { (" "):rep(width), plain:rep(width) } end
  for row = 1, font.height do
    local chars, attrs = { (" "):rep(left) }, { plain:rep(left) }
    local tiles = fine and { ("\0"):rep(2 * left) }
    for i = 1, count do
      local glyph = entries[i]
      local r = glyph.rows[row]
      local cells, colours, codes = "", nil, nil
      if r then cells, colours, codes = r[1], r[2], r[3] end
      local pad = glyph.width - #cells
      if i < count then pad = pad + gap end
      chars[i + 1] = cells .. (" "):rep(pad)
      attrs[i + 1] = (colours and colours:gsub(".", attr) or plain:rep(#cells)) .. plain:rep(pad)
      if tiles then tiles[i + 1] = (codes or ("\0"):rep(2 * #cells)) .. ("\0"):rep(2 * pad) end
    end
    chars[count + 2], attrs[count + 2] = (" "):rep(right), plain:rep(right)
    if tiles then
      tiles[count + 2] = ("\0"):rep(2 * right)
      fine[above + row] = table.concat(tiles)
    end
    rows[above + row] = { table.concat(chars), table.concat(attrs) }
  end
  return { w = width, h = height, colours = 256, rows = rows, tiles = fine or nil, cut = cut }
end

return M
