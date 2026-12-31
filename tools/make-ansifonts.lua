-- make-ansifonts.lua: fit the original display lettering to CP437 at build time.
--   source()   the Lua module with the bundled faces, in screenfont's format
--
-- The strokes are rasterised first, then packed as 3 by 4 tiles for HDMI.
-- Each tile also has a CP437 approximation for text-only readback.
local bit = require "bit"
local lettering = require "ansi-lettering"

local M = {}

local Styles = {
  -- x and y are pixels per path unit. top is the capitals' centreline at row 1.
  compact = { h = 6, x = 6.3, y = 9.0, top = 9, rx = 4.1, ry = 4.4 },
  block   = { h = 7, x = 10.7, y = 10.9, top = 12, rx = 8.5, ry = 6.1, square = true },
  wide    = { h = 5, x = 14.6, y = 7.4, top = 9, rx = 7.3, ry = 4.9, square = true },
  tall    = { h = 9, x = 6.5, y = 14.1, top = 13, rx = 5.0, ry = 5.7 },
  outline = { h = 9, x = 12.5, y = 13.4, top = 15, rx = 12.0, ry = 10.8, outline = true },
  shadow  = { h = 8, x = 8.5, y = 11.75, top = 14, rx = 6.6, ry = 5.8, shadow = true },
  round   = { h = 7, x = 9.1, y = 11.2, top = 12, rx = 6.2, ry = 6.2, round = true },
  slab    = { h = 8, x = 10.3, y = 12.7, top = 13, rx = 7.3, ry = 4.5, serif = true, square = true },
  italic  = { h = 7, x = 8.2, y = 11.6, top = 11, rx = 5.6, ry = 4.0, italic = true },
  meter   = { h = 5, x = 7.7, y = 7.65, top = 8, rx = 5.6, ry = 4.3, meter = true, square = true },
  inline  = { h = 8, x = 10.9, y = 12.2, top = 14, rx = 9.4, ry = 6.5, inline = true, square = true },
  signal  = { h = 7, x = 9.8, y = 11.4, top = 12, rx = 7.6, ry = 6.4, signal = true },
}

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local bxor, lshift = bit.bxor, bit.lshift
local CellW, CellH = 10, 18

-- In high-nibble order for ReadChar in screenconsole.cpp and screen.lua.
-- A tile with no fine detail uses its stock CP437 character directly.
local Fallback = {
  { 219, 0xFFF }, { 223, 0x03F }, { 220, 0xFC0 },
  { 221, 0x249 }, { 222, 0x924 }, { 176, 0x110 }, { 177, 0x555 },
}
local Pop = { [0] = 0 }
for i = 1, 0xFFF do Pop[i] = Pop[floor(i / 2)] + i % 2 end

local function packed_tile(mask)
  if mask == 0 then return 32, 0 end
  if mask == 0xFFF then return 219, 0 end
  local index, best = 6, math.huge
  for i, option in ipairs(Fallback) do
    local distance = Pop[bxor(mask, option[2])]
    if distance < best then index, best = i, distance end
  end
  return Fallback[index][1], mask + index * 0x1000
end

-- Sample each part at its actual size in the HDMI cell (Glyph in screenconsole.cpp).
local Columns, Rows = { 0, 3, 7, 10 }, { 0, 4, 9, 14, 18 }
local function sample_tile(on, x, y)
  local mask, shift = 0, 0
  for r = 1, 4 do
    local y1, y2 = y + Rows[r], y + Rows[r + 1]
    for c = 1, 3 do
      local x1, x2 = x + Columns[c], x + Columns[c + 1]
      local count, area = 0, (x2 - x1) * (y2 - y1)
      for py = y1, y2 - 1 do
        for px = x1, x2 - 1 do
          if on(px, py) then count = count + 1 end
        end
      end
      if count * 2 >= area then mask = mask + lshift(1, shift) end
      shift = shift + 1
    end
  end
  return mask
end

-- Paint one segment of the stroke with an elliptical pen. Squared stems and
-- thin secondary strokes are set by the face, in the same physical units.
local function paint(mask, ax, ay, bx, by, rx, ry, square)
  local x1, x2 = floor(min(ax, bx) - rx + 0.5), floor(max(ax, bx) + rx - 0.5)
  local y1, y2 = floor(min(ay, by) - ry + 0.5), floor(max(ay, by) + ry - 0.5)
  local dx, dy = (bx - ax) / rx, (by - ay) / ry
  local length = dx * dx + dy * dy
  local box = square and (dx == 0 or dy == 0)
  for y = y1, y2 do
    local row = mask[y]
    if not row then row = {}; mask[y] = row end
    local py = (y + 0.5 - ay) / ry
    for x = x1, x2 do
      local px = (x + 0.5 - ax) / rx
      local t = length == 0 and 0 or min(1, max(0, (px * dx + py * dy) / length))
      local ex, ey = px - t * dx, py - t * dy
      if box or ex * ex + ey * ey <= 1 then row[x] = true end
    end
  end
end

local function draw(mask, path, style, terminal)
  local coords = {}
  for token in path:gmatch("%S+") do coords[#coords + 1] = tonumber(token) or token end
  local shear = style.italic and 2.35 or 0
  local px, py
  local function point(i)
    local y = coords[i + 1]
    return coords[i] * style.x + (8 - y) * shear, style.top + (y - 1) * style.y
  end
  local function line(x, y, dot)
    local rx, ry = style.rx, style.ry
    if terminal then
      rx, ry = rx * 0.68, ry * 0.72
    elseif dot then
      rx, ry = max(rx, 4.7), max(ry, 4.55)

    end
    paint(mask, px, py, x, y, rx, ry, style.square)
    px, py = x, y
  end
  local i = 1
  while i <= #coords do
    local op = coords[i]
    if op == "M" then
      px, py = point(i + 1)
      i = i + 3
    elseif op == "Q" then
      local x0, y0 = px, py
      local cx, cy = point(i + 1)
      local x, y = point(i + 3)
      if style.meter then
        -- Flatten the crown of bowls for the compact instrument lettering.
        line((x0 + 2 * cx) / 3, (y0 + 2 * cy) / 3)
        line((x + 2 * cx) / 3, (y + 2 * cy) / 3)
        line(x, y)
      else
        for step = 1, 8 do
          local t = step / 8
          local u = 1 - t
          line(u * u * x0 + 2 * u * t * cx + t * t * x,
               u * u * y0 + 2 * u * t * cy + t * t * y)
        end
      end
      i = i + 5
    else
      if op == "L" then i = i + 1 end
      local x, y = point(i)
      line(x, y, math.abs(px - x) < 1 and math.abs(py - y) < 1)
      i = i + 2
    end
  end
end

local function glyph(ch, paths, style)
  local mask = {}
  local variant = style.italic and lettering.italic[ch] or style.round and lettering.round[ch]
  draw(mask, variant or paths, style)
  local serif = style.serif and lettering.serifs[ch]
  if serif then draw(mask, serif, style, true) end
  if style.meter and ch == "0" then draw(mask, "M 1.3 6.25 4.2 2.75", style, true) end

  local left, right = math.huge, -math.huge
  for y, row in pairs(mask) do
    if next(row) then
      assert(y >= 0 and y < style.h * CellH, "clipped height for " .. ch)
      for x in pairs(row) do left, right = min(left, x), max(right, x) end
    end
  end
  local dx, dy = 7, 8          -- a short drop to the lower right
  if style.shadow then right = right + dx end
  local width = ceil((right - left + 1) / CellW)
  -- Centre the ink in the available width, preserving the sidebearings.
  left = left - floor((width * CellW - (right - left + 1)) / 2)

  local function on(x, y)
    local row = mask[y]
    return row and row[x]
  end

  local rows = {}
  local coloured = style.shadow or style.signal
  local stripe = floor(style.top + style.y * 2.15)
  local function ink(x, y)
    if not on(x, y) then return false end
    if style.outline then
      return not (on(x - 5, y) and on(x + 5, y) and on(x, y - 5) and on(x, y + 5))
    end
    return not style.inline or y < stripe or y >= stripe + 4
  end
  local function shadow_at(x, y) return on(x - dx, y - dy) end

  for j = 0, style.h - 1 do
    local chars, attrs, codes = {}, {}, {}
    local has_tile = false
    for i = 0, width - 1 do
      local x, y = left + i * CellW, j * CellH
      local code, tile = packed_tile(sample_tile(ink, x, y))
      local fg = 15
      if style.shadow then
        if code == 32 then
          local shade = Pop[sample_tile(shadow_at, x, y)]
          if shade >= 3 then code, fg = shade >= 7 and 177 or 176, 3 end
        elseif y > style.top + style.y * 3 then
          fg = 11
        end
      elseif style.signal then
        local centre = y + CellH / 2
        fg = centre < style.top + style.y * 2.9 and 15 or
             centre < style.top + style.y * 6.7 and 14 or 6
      end
      chars[i + 1] = string.char(code)
      if coloured then attrs[i + 1] = string.char(fg) end
      if tile ~= 0 then has_tile = true end
      codes[i + 1] = string.char(tile % 256, floor(tile / 256))
    end
    rows[j + 1] = { table.concat(chars), coloured and table.concat(attrs) or nil,
                    has_tile and table.concat(codes) or nil }
  end
  return rows, width
end

local function make(style)
  local font = { height = style.h, space = ceil(style.x / 3), gap = 1, fine = true, glyphs = {} }
  local digit_width, widths = 0, {}
  for ch, paths in pairs(lettering.letters) do
    local rows, width = glyph(ch, paths, style)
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
      for _, cells in ipairs(rows) do
        cells[1] = left .. cells[1] .. right
        if cells[2] then cells[2] = ("\15"):rep(#left) .. cells[2] .. ("\15"):rep(#right) end
        if cells[3] then cells[3] = ("\0"):rep(2 * #left) .. cells[3] .. ("\0"):rep(2 * #right) end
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
    line(("    return { height = %d, space = %d, gap = %d, fine = true, glyphs = {")
      :format(f.height, f.space, f.gap))
    for byte = 33, 126 do
      local ch = string.char(byte)
      local rows = f.glyphs[ch]
      if rows then
        line(("      [%s] = {"):format(quote(ch)))
        for _, r in ipairs(rows) do
          local chars, attrs, fine = quote(r[1]), r[2] and quote(r[2]), r[3] and quote(r[3])
          if fine then
            line(("        { %s, %s, %s },"):format(chars, attrs or "nil", fine))
          elseif attrs then
            line(("        { %s, %s },"):format(chars, attrs))
          else
            line("        " .. chars .. ",")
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
