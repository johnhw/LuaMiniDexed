-- segments/board.lua: HT16K33 wiring and character shapes. No bus access.
-- layout(settings) gives the RAM word (from 0) of each digit, and the
-- address(es) in reading order. With a map, all digits are on one chip.
-- valid(list) checks the whole bus assignment before any writes.
local util = require "util"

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
  local words = s.map or (alpha and { 0, 1, 2, 3 } or { 0, 1, 3, 4 })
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
           colon = not alpha and not s.map and n >= 4,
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

-- A..F clockwise from the top. On the quad alpha the middle bar is
-- split (bits 6,7), then three upper and three lower spokes (8..13).
local seven = {
  0x3f,0x06,0x5b,0x4f,0x66,0x6d,0x7d,0x07,0x7f,0x6f,
  0x77,0x7c,0x39,0x5e,0x79,0x71,0x3d,0x76,0x06,0x1e,0x75,0x38,0x37,
  0x54,0x3f,0x73,0x67,0x50,0x6d,0x78,0x3e,0x3e,0x2a,0x76,0x6e,0x5b,
  0x40,0x08,0x40,0x52,0x63,0x48,
}
local alpha = {
  0x0c3f,0x06,0xdb,0x8f,0xe6,0xed,0xfd,0x07,0xff,0xef,
  0xf7,0x128f,0x39,0x120f,0xf9,0x71,0xbd,0xf6,0x1209,0x1e,0x2470,0x38,0x536,
  0x2136,0x3f,0xf3,0x203f,0x20f3,0xed,0x1201,0x3e,0xc30,0x2836,0x2d00,0x1500,0xc09,
  0xc0,0x08,0x12c0,0xc00,0x83,0xc8,
}
local index = {}
local characters = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-_+/?="
for i = 1, #characters do index[characters:sub(i, i)] = i end
function M.glyph(is_alpha, c)
  return (is_alpha and alpha or seven)[index[c:upper()]] or 0
end

return M
