-- segments/board.lua: HT16K33 wiring and character shapes. No bus access.
-- layout(settings) gives the RAM word (from 0) of each digit, and the
-- address(es) in reading order. With a map, all digits are on one chip.
-- valid(list) checks the whole bus assignment before any writes.
local util = require "util"
local wiring = require "segments.wiring"

local M = {}
local modes = { auto = true, name = true, value = true, parameter = true, performance = true,
                voice = true, tg = true, tempo = true, status = true, custom = true }
local formats = { decimal = true, hex = true, normalised = true }
local function integer(n, low, high)
  return type(n) == "number" and n % 1 == 0 and n >= low and n <= high
end

function M.layout(s)
  if type(s) ~= "table" then return nil, "expected a display table" end
  for k, value in pairs(s) do
    if value == false and k ~= "zeros" then return nil, "invalid segment display setting" end
  end
  local n, a, alpha = s.digits or 4, s.address or 0x70, s.kind == "alpha"
  if n ~= 2 and n ~= 4 and n ~= 8 then return nil, "expected 2, 4 or 8 digits" end
  local profile = alpha and wiring.alpha or wiring.seven
  local words = s.map or profile.words
  local pair = n == 8 and not s.map
  local b = pair and (s.second or (type(a) == "number" and a + 1))
  if not integer(a, 0x70, 0x77) or (pair and (not integer(b, 0x70, 0x77) or b == a))
      or (s.second and not pair) then return nil, "expected distinct addresses 0x70-0x77" end
  if s.map then
    if type(words) ~= "table" or not util.is_list(words) or #words ~= n then
      return nil, "one RAM word per digit"
    end
    local used = {}
    for _, w in ipairs(words) do
      if not integer(w, 0, 7) or used[w] then return nil, "expected distinct RAM words 0-7" end
      used[w] = true
    end
  end
  if (s.type and s.type ~= "ht16k33") or (s.kind and not alpha and s.kind ~= "seven")
      or not modes[s.mode or "auto"] or not formats[s.format or "decimal"]
      or not integer(s.brightness or 5, 0, 15) or not integer(s.name_ms or 600, 0, 60000)
      or (s.target and (type(s.target) ~= "string" or s.target == ""))
      or (s.zeros ~= nil and type(s.zeros) ~= "boolean")
      or (s.align and s.align ~= "left" and s.align ~= "right")
      or (s.idle_ms and not integer(s.idle_ms, 1, 3600000))
      or (s.dim and not integer(s.dim, 0, 15)) then return nil, "invalid segment display setting" end
  return { n = n, width = pair and 4 or n, words = words, alpha = alpha,
           point = profile.masks.P, all = profile.all,
           colon = not s.map and n >= #words and profile.colon,
           addresses = pair and { a, b } or { a } }
end

function M.valid(list)
  if type(list) ~= "table" or not util.is_list(list) or #list > 8 then return false end
  local used = {}
  for _, s in ipairs(list) do
    local layout = M.layout(s)
    if not layout then return false end
    for _, a in ipairs(layout.addresses) do
      if used[a] then return false end
      used[a] = true
    end
  end
  return true
end

-- Shapes describe visible bars. Convert once, so drawing is a lookup.
local function glyphs(profile, shapes)
  local out = {}
  for shape in shapes:gmatch("%S+") do
    local mask = 0
    for bar in shape:gmatch(".") do mask = mask + profile.masks[bar] end
    out[#out + 1] = mask
  end
  return out
end

local seven = glyphs(wiring.seven, [[
  ABCDEF BC ABDEG ABCDG BCFG ACDFG ACDEFG ABC ABCDEFG ABCDFG
  ABCEFG CDEFG ADEF BCDEG ADEFG AEFG ACDEF BCEFG BC
  BCDE ACEFG DEF ABCEF CEG ABCDEF ABEFG ABCFG EG
  ACDFG DEFG BCDEF BCDEF BDF BCEFG BCDFG ABDEG
  G D G BEG ABFG DG
]])
local alpha = glyphs(wiring.alpha, [[
  ABCDEFKL BC ABDEGH ABCDH BCFGH ACDFGH ACDEFGH ABC ABCDEFGH ABCDFGH
  ABCEFGH ABCDHJM ADEF ABCDJM ADEFGH AEFG ACDEFH BCEFGH ADJM
  BCDE EFGKN DEF BCEFIK BCEFIN ABCDEF ABEFGH ABCDEFN ABEFGHN
  ACDFGH AJM BCDEF EFKL BCEFLN IKLN IKM ADKL
  GH D GHJM KL ABH DGH
]])
local index = {}
local characters = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-_+/?="
for i = 1, #characters do index[characters:sub(i, i)] = i end
function M.glyph(is_alpha, c)
  return (is_alpha and alpha or seven)[index[c:upper()]] or 0
end

return M
