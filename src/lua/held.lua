-- held.lua: the notes and pedals a stream of MIDI messages leaves held, to be
-- let go where the stream ends (a recording's MIDI file, a file played).
--
--   local h = held.new()
--   h:message(place, status, d1, d2)   a message of the stream; place: a number
--                              from 0, what tells its ports or devices apart
--   h:let_go(fn)               fn(place, status, d1) for each note held (a note
--                              off's status and its note), then each pedal down
--                              (a CC's status and its number: to be sent as 0),
--                              in a fixed order: by place, channel, number.
--                              Nothing is held after
--   held.Pedals                the CCs held at 64 or more
--
-- All Sound Off and All Notes Off (CC 120, 123) end the channel's notes.

local bit = require "bit"
local band = bit.band

local M = {}

M.Pedals = { [64] = true, [66] = true, [69] = true }

local Held = {}
Held.__index = Held

function M.new() return setmetatable({ keys = {} }, Held) end

-- A key: (place * 16 + channel) * 256 + the note, or 128 + the pedal's CC
function Held:message(place, status, d1, d2)
  local kind, channel = band(status, 0xF0), (place * 16 + band(status, 15)) * 256
  local keys = self.keys
  if kind == 0x90 or kind == 0x80 then
    keys[channel + d1] = kind == 0x90 and d2 > 0 or nil
  elseif kind == 0xB0 then
    if M.Pedals[d1] then
      keys[channel + 128 + d1] = d2 >= 64 or nil
    elseif d1 == 120 or d1 == 123 then
      for note = 0, 127 do keys[channel + note] = nil end
    end
  end
end

function Held:let_go(fn)
  local list = {}
  for key in pairs(self.keys) do list[#list + 1] = key end
  table.sort(list)
  self.keys = {}
  for _, key in ipairs(list) do
    local n, channel = key % 256, math.floor(key / 256)
    local place, ch = math.floor(channel / 16), channel % 16
    if n < 128 then fn(place, 0x80 + ch, n) else fn(place, 0xB0 + ch, n - 128) end
  end
end

return M
