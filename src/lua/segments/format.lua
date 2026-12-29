-- segments/format.lua: a decimal point belongs to the preceding digit.
-- number(value, width, settings, range) never clips a number to fit.
local util = require "util"
local M = {}

function M.number(v, n, s, p)
  local overflow = ("-"):rep(n)
  if type(v) ~= "number" or v ~= v or math.abs(v) == math.huge then return overflow end
  local hex = s.format == "hex"
  local lo, hi = p and p.min, p and p.max
  if lo and hi and hi > lo and (s.format == "normalised" or
      (not hex and n == 2 and (lo < -9 or hi > 99))) then
    v = util.round(util.clamp((v - lo) / (hi - lo), 0, 1) * (10 ^ n - 1))
  end
  local text
  if hex then
    if v % 1 ~= 0 or math.abs(v) >= 16 ^ n then return overflow end
    text = ("%X"):format(math.abs(v))
  else
    local decimals = math.min(3, n - 1)
    repeat
      text = ("%." .. decimals .. "f"):format(math.abs(v))
      if decimals > 0 then text = text:gsub("0+$", ""):gsub("%.$", "") end
      decimals = decimals - 1
    until decimals < 0 or #text - (text:find("%.") and 1 or 0) + (v < 0 and 1 or 0) <= n
  end
  local sign = v < 0 and "-" or ""
  local pad = n - #sign - #text + (text:find("%.") and 1 or 0)
  if pad < 0 then return overflow end
  if s.align == "left" then return sign .. text .. (" "):rep(pad) end
  if s.zeros or (s.zeros == nil and n == 2) then return sign .. ("0"):rep(pad) .. text end
  return (" "):rep(pad) .. sign .. text
end

return M
