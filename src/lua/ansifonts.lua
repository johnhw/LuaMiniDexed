-- ansifonts.lua: original stage lettering for LuaMiniDexed, under the project's licence.
--   ansifonts.make(name)   a font table in screenfont's format, or nil for an unknown name
--
-- Five dots by seven for the base alphabet. Each hexadecimal pair is one row,
-- with the high bit of the five on the left. The styles use CP437 block cells.

local bit = require "bit"

local M = {}

local Alphabet = {
  A = "0E11111F111111", B = "1E11111E11111E", C = "0E11101010110E",
  D = "1E11111111111E", E = "1F10101E10101F", F = "1F10101E101010",
  G = "0E11101711110F", H = "1111111F111111", I = "1F04040404041F",
  J = "0702020212120C", K = "11121418141211", L = "1010101010101F",
  M = "111B1515111111", N = "11191915131311", O = "0E11111111110E",
  P = "1E11111E101010", Q = "0E11111115120D", R = "1E11111E141211",
  S = "0F10100E01011E", T = "1F040404040404", U = "1111111111110E",
  V = "11111111110A04", W = "11111115151B11", X = "11110A040A1111",
  Y = "11110A04040404", Z = "1F01020408101F",
  ["0"] = "0E11131519110E", ["1"] = "040C040404040E", ["2"] = "0E11010204081F",
  ["3"] = "1E01010601111E", ["4"] = "02060A121F0202", ["5"] = "1F101E0101110E",
  ["6"] = "0608101E11110E", ["7"] = "1F010204080808", ["8"] = "0E11110E11110E",
  ["9"] = "0E11110F01020C",
  ["?"] = "0E110102040004", ["!"] = "04040404040004", ["."] = "00000000000606",
  [","] = "00000000000604", [":"] = "00060600060600", ["-"] = "0000001F000000",
  ["+"] = "0004041F040400", ["/"] = "01010204081010", ["#"] = "0A0A1F0A1F0A0A",
  ["%"] = "19190204081313", ["&"] = "0C12140815120D", ["'"] = "06040400000000",
  ['"'] = "0A0A0A00000000", ["("] = "02040808080402", [")"] = "08040202020408",
  ["_"] = "0000000000001F",
}

local Styles = {
  compact = { x = 1, y = 1, half = true },
  block   = { x = 1, y = 1 },
  wide    = { x = 2, y = 1, half = true },
  tall    = { x = 1, y = 3, half = true },
  outline = { x = 3, y = 2, half = true, outline = true },
  shadow  = { x = 1, y = 1, shadow = true },
}
local Halves = { " ", "\223", "\220", "\219" }  -- blank, top, bottom, full

local function glyph(pattern, style, width, height)
  local mask = {}
  for y = 1, 7 do mask[y] = tonumber(pattern:sub(2 * y - 1, 2 * y), 16) end
  local function dot(x, y)
    if x < 1 or x > 5 * style.x or y < 1 or y > 7 * style.y then return false end
    local row = mask[math.ceil(y / style.y)]
    return bit.band(row, bit.lshift(1, 5 - math.ceil(x / style.x))) ~= 0
  end
  local function ink(x, y)
    if not dot(x, y) then return 0 end
    if style.outline and dot(x - 1, y) and dot(x + 1, y) and
        dot(x, y - 1) and dot(x, y + 1) then return 0 end
    return 1
  end
  local rows = {}
  for row = 1, height do
    local chars = {}
    for x = 1, width do
      if style.half then
        chars[x] = Halves[1 + ink(x, row * 2 - 1) + 2 * ink(x, row * 2)]
      else
        chars[x] = dot(x, row) and "\219" or style.shadow and dot(x - 1, row - 1) and "\177" or " "
      end
    end
    rows[row] = table.concat(chars)
  end
  return rows
end

function M.make(name)
  local style = Styles[name]
  if not style then return nil end
  local extra = style.shadow and 1 or 0
  local width = 5 * style.x + extra
  local height = math.ceil(7 * style.y / (style.half and 2 or 1)) + extra
  local font = { height = height, space = 3 * style.x, gap = style.x, glyphs = {} }
  for ch, pattern in pairs(Alphabet) do font.glyphs[ch] = glyph(pattern, style, width, height) end
  return font
end

return M
