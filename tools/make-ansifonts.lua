-- make-ansifonts.lua: draw the original HDMI lettering at build time.
--   source()   the Lua module with the six original faces, in screenfont's format
--
-- The letters are drawn as paths on a small grid. A point is two hexadecimal
-- digits, column then row. Separate strokes with "|". Capitals start at row
-- 1, lowercase bowls at row 3, the baseline is row 8, and descenders reach a.
-- Stroke proportions and treatment give each face its own lettering at the
-- screen's native resolution. Two raster rows fit in one CP437 character cell.

local M = {}

local Lettering = {
  A = "08 21 41 68|25 45",
  B = "08 01 41 52 53 44 04|44 65 67 48 08",
  C = "62 51 21 02 07 28 58 67",
  D = "08 01 31 62 67 38 08",
  E = "51 01 08 58|04 44",
  F = "08 01 51|04 44",
  G = "62 51 21 02 07 28 58 67 64 44",
  H = "01 08|61 68|04 64",
  I = "01 21|11 18|08 28",
  J = "21 51 57 48 18 07 06",
  K = "01 08|61 04 68",
  L = "01 08 58",
  M = "08 01 44 81 88",
  N = "08 01 68 61",
  O = "21 41 62 67 48 28 07 02 21",
  P = "08 01 41 62 63 44 04",
  Q = "21 41 62 67 48 28 07 02 21|45 79",
  R = "08 01 41 62 63 44 04|34 68",
  S = "62 51 21 02 03 24 44 65 67 48 18 07",
  T = "01 61|31 38",
  U = "01 07 28 48 67 61",
  V = "01 15 38 55 61",
  W = "01 18 28 44 68 78 81",
  X = "01 68|61 08",
  Y = "01 34 61|34 38",
  Z = "01 61 08 68",
  a = "54 43 13 04 07 18 48 57|53 58 68",
  b = "01 08 38 57 54 33 03",
  c = "53 23 04 07 28 58",
  d = "51 58 28 07 04 23 53",
  e = "05 55 53 42 12 03 07 18 48",
  f = "41 21 12 18|03 43",
  g = "53 23 04 07 28 58 53|58 59 4a 1a",
  h = "01 08|04 23 43 54 58",
  i = "11|14 18",
  j = "21|24 29 1a 0a",
  k = "01 08|53 05 58",
  l = "01 07 18 28",
  m = "03 08|04 23 43 54 58|54 73 93 a4 a8",
  n = "03 08|04 23 43 54 58",
  o = "23 43 54 57 48 28 07 04 23",
  p = "0a 03 33 54 57 38 08",
  q = "5a 53 23 04 07 28 58",
  r = "03 08|04 23 43",
  s = "53 13 04 05 46 57 48 08",
  t = "12 17 28 48|03 43",
  u = "03 07 18 38 57|53 58",
  v = "03 15 28 35 43",
  w = "03 17 28 45 68 77 83",
  x = "03 58|53 08",
  y = "03 15 38|63 5a 2a",
  z = "03 53 08 58",
  ["0"] = "21 41 62 67 48 28 07 02 21|16 53",
  ["1"] = "03 31 38|08 68",
  ["2"] = "02 21 41 62 63 08 68",
  ["3"] = "02 21 41 62 63 44 24|44 65 67 48 28 07",
  ["4"] = "41 06 66|51 58",
  ["5"] = "61 01 04 44 65 67 48 28 07",
  ["6"] = "61 21 03 07 28 48 67 65 44 04",
  ["7"] = "01 61 65 28",
  ["8"] = "21 41 62 63 44 24 03 02 21|24 05 07 28 48 67 65 44",
  ["9"] = "18 48 67 62 41 21 02 04 25 65",
  ["?"] = "02 21 41 62 64 35 36|38",
  ["!"] = "01 06|08",
  ["."] = "08", [","] = "18 09", [":"] = "04|07",
  ["-"] = "05 45", ["+"] = "05 45|23 27", ["/"] = "08 61",
  ["#"] = "08 21|48 61|03 73|06 76", ["%"] = "08 71|01 21 23 03 01|55 75 77 57 55",
  ["&"] = "68 03 02 21 41 52 53 04 07 28 48 67 66",
  ["'"] = "11 02", ['"'] = "01 02|31 32", ["("] = "31 13 06 08 2a",
  [")"] = "01 23 36 38 1a", ["_"] = "09 69",
}

local Styles = {
  compact = { x = 0.76, y = 0.98, rx = 0.74, ry = 0.76, gap = 1, square = true },
  block   = { x = 1.17, y = 1.20, rx = 1.00, ry = 1.00, gap = 1, square = true, y_offset = 0.5 },
  wide    = { x = 1.52, y = 0.91, rx = 1.16, ry = 0.78, gap = 2, square = true },
  tall    = { x = 0.91, y = 1.65, rx = 1.08, ry = 0.94, gap = 1, x_offset = 0.5 },
  outline = { x = 1.40, y = 1.48, rx = 1.40, ry = 1.53, gap = 1, outline = true },
  shadow  = { x = 1.05, y = 1.19, rx = 0.94, ry = 0.92, gap = 1, shadow = true, slant = 0.32 },
}
local Halves = { " ", "\223", "\220", "\219" }    -- blank, top, bottom, full
local Edge, Face, Shade = "\15", "\11", "\3"    -- white, bright yellow, yellow
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

-- Paint a stroke with a rectangular or rounded pen. Distances are measured in pen radii so
-- the horizontal and vertical weights can differ on the rectangular cells.
local function stroke(mask, ax, ay, bx, by, style)
  local rx, ry = style.rx, style.ry
  if style.square and (ax == bx or ay == by) then
    for y = ceil(min(ay, by) - ry), floor(max(ay, by) + ry) do
      local row = mask[y]
      for x = ceil(min(ax, bx) - rx), floor(max(ax, bx) + rx) do row[x] = true end
    end
    return
  end
  local dx, dy = (bx - ax) / rx, (by - ay) / ry
  local length = dx * dx + dy * dy
  for y = ceil(min(ay, by) - ry), floor(max(ay, by) + ry) do
    local row = mask[y]
    local py = (y - ay) / ry
    for x = ceil(min(ax, bx) - rx), floor(max(ax, bx) + rx) do
      local px = (x - ax) / rx
      local t = length == 0 and 0 or min(1, max(0, (px * dx + py * dy) / length))
      local ex, ey = px - t * dx, py - t * dy
      if ex * ex + ey * ey <= 1 then row[x] = true end
    end
  end
end

local function glyph(paths, style, height)
  local mask = {}
  for y = 0, height * 2 + 1 do mask[y] = {} end
  local left, right = math.huge, -math.huge
  local slant = style.slant or 0
  local x_offset = style.x_offset or 0
  local y_offset = ceil(style.ry) + (style.y_offset or 1)
  for path in paths:gmatch("[^|]+") do
    local px, py
    for col, row in path:gmatch("(%x)(%x)") do
      col, row = tonumber(col, 16), tonumber(row, 16)
      local x = floor(col * style.x + (8 - row) * slant + 0.5) + x_offset
      local y = y_offset + floor((row - 1) * style.y + 0.5)
      left, right = min(left, ceil(x - style.rx)), max(right, floor(x + style.rx))
      stroke(mask, px or x, py or y, x, y, style)
      px, py = x, y
    end
  end

  local function ink(x, y)
    local here = mask[y][x]
    if here and style.outline and mask[y - 1][x] and mask[y + 1][x] and
        mask[y][x - 1] and mask[y][x + 1] then return 0 end
    return here and 1 or 0
  end

  local rows, width = {}, right - left + 1 + (style.shadow and 1 or 0)
  for row = 1, height do
    local chars, attrs = {}, {}
    local top, bottom = 2 * row - 1, 2 * row
    for i = 1, width do
      local x = left + i - 1
      local n = ink(x, top) + 2 * ink(x, bottom)
      local drop = style.shadow and row > 1 and (mask[top - 2][x - 1] or mask[bottom - 2][x - 1])
      if n == 0 and drop then
        chars[i], attrs[i] = "\176", Shade
      else
        chars[i] = Halves[1 + n]
        if style.shadow then
          local above = top > 2 and (mask[top - 2][x] or mask[top - 1][x])
          attrs[i] = n ~= 0 and not above and Edge or Face
        end
      end
    end
    rows[row] = style.shadow and { table.concat(chars), table.concat(attrs) } or table.concat(chars)
  end
  return rows, width
end

local function make(style)
  local shadow = style.shadow and 2 or 0
  local last = floor(ceil(style.ry) + (style.y_offset or 1) +
                     floor(9 * style.y + 0.5) + style.ry)
  local height = ceil((last + shadow) / 2)
  local font = { height = height, space = ceil(3 * style.x), gap = style.gap, glyphs = {} }
  local digit_width, widths = 0, {}
  for ch, paths in pairs(Lettering) do
    local rows, width = glyph(paths, style, height)
    font.glyphs[ch] = rows
    if ch:match("%d") then
      widths[ch], digit_width = width, max(digit_width, width)
    end
  end
  -- Tabular digits keep a changing tempo or countdown steady.
  for digit, width in pairs(widths) do
    local rows = font.glyphs[digit]
    local pad = digit_width - width
    if pad > 0 then
      local left, right = (" "):rep(floor(pad / 2)), (" "):rep(ceil(pad / 2))
      for row, cells in ipairs(rows) do
        if style.shadow then
          cells[1] = left .. cells[1] .. right
          cells[2] = Face:rep(#left) .. cells[2] .. Face:rep(#right)
        else
          rows[row] = left .. cells .. right
        end
      end
    end
  end
  return font
end

local function quote(s)
  return '"' .. s:gsub('[%z\1-\31\127-\255\\"]', function(c)
    return ("\\%03d"):format(c:byte())
  end) .. '"'
end

function M.source()
  local names = {}
  for name in pairs(Styles) do names[#names + 1] = name end
  table.sort(names)
  local out = {
    "-- ansifonts.lua: original HDMI fonts, under the project's licence.",
    "-- Generated by tools/generate.lua from tools/make-ansifonts.lua.",
    "--   ansifonts.make(name)   the font data, or nil for an unknown name.",
    "-- Each face creates its glyph table only when requested.",
    "",
    "local Fonts = {",
  }
  local function line(s) out[#out + 1] = s end
  for _, name in ipairs(names) do
    local f = make(Styles[name])
    line(("  %s = function()"):format(name))
    line(("    return { height = %d, space = %d, gap = %d, glyphs = {")
      :format(f.height, f.space, f.gap))
    for byte = 33, 126 do
      local ch = string.char(byte)
      local rows = f.glyphs[ch]
      if rows then
        line(("      [%s] = {"):format(quote(ch)))
        for _, r in ipairs(rows) do
          if type(r) == "table" then
            line(("        { %s, %s },"):format(quote(r[1]), quote(r[2])))
          else
            line("        " .. quote(r) .. ",")
          end
        end
        line("      },")
      end
    end
    line("    } }")
    line("  end,")
  end
  line("}")
  line("")
  line("local M = {}")
  line("function M.make(name)")
  line("  local make = Fonts[name]")
  line("  if make then return make() end")
  line("end")
  line("")
  line("return M")
  return table.concat(out, "\n") .. "\n"
end

return M
