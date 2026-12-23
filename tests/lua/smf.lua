-- smf.lua: a Standard MIDI File read back whole, its meta events too, for the
-- tests (smfplay.lua's reader keeps only what it plays).
--
--   smf.parse(bytes)     { format, division, tracks = { { { ms, bytes (a string,
--                        the status first; meta events FF type ...) }, ... }, ... } }

local bit = require "bit"
local band, rshift = bit.band, bit.rshift

local M = {}

function M.parse(s)
  local pos = 1
  local function byte() local b = s:byte(pos) pos = pos + 1 return b end
  local function num(n)
    local v = 0
    for _ = 1, n do v = v * 256 + byte() end
    return v
  end
  local function var()
    local v = 0
    repeat local b = byte() v = v * 128 + band(b, 0x7F) until b < 0x80
    return v
  end
  if s:sub(1, 4) ~= "MThd" then return nil, "not a MIDI file" end
  pos = 5
  local hl = num(4)
  local format, ntracks, d1, d2 = num(2), num(2), byte(), byte()
  pos = 9 + hl
  local smf = { format = format, division = { d1, d2 }, tracks = {} }
  for _ = 1, ntracks do
    if s:sub(pos, pos + 3) ~= "MTrk" then return nil, "no track" end
    pos = pos + 4
    local stop = pos + 4 + num(4)
    local t, run, list = 0, nil, {}
    while pos < stop do
      t = t + var()
      local status = s:byte(pos)
      local start = pos
      if status == 0xFF then
        pos = pos + 2
        local len = var()
        pos = pos + len
      elseif status == 0xF0 or status == 0xF7 then
        pos = pos + 1
        local len = var()
        pos = pos + len
      else
        if status >= 0x80 then run = status pos = pos + 1 end
        local k = rshift(run, 4)
        pos = pos + ((k == 0xC or k == 0xD) and 1 or 2)
      end
      list[#list + 1] = { t, s:sub(start, pos - 1) }
    end
    smf.tracks[#smf.tracks + 1] = list
    pos = stop
  end
  return smf
end

return M
