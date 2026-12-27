-- held.lua: the notes and pedals a stream of MIDI messages leaves held, to be
-- let go where the stream ends (a recording's MIDI file, a file played); and
-- whose are those that a script, or a bridge from another protocol, holds.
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
--   held.keep(who, way, place, status, d1, d2)   a message that who sent (a script's
--                              name, or a table of a module's own), by way: a
--                              function(place, status, d1) that lets one go
--                              as it was struck (midi.play, synth.note_on, midi.input)
--   held.release(who)          all that who still holds is let go, each by its way
--   held.forget()              nobody holds anything (after a panic)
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

local holds = {}                -- [who] = { way, ..., [way] = what is held by it }

function M.keep(who, way, place, status, d1, d2)
  local mine = holds[who]
  if not mine then
    mine = {}
    holds[who] = mine
  end
  if not mine[way] then mine[#mine + 1], mine[way] = way, M.new() end
  mine[way]:message(place, status, d1, d2)
end

function M.release(who)
  local mine = holds[who]
  holds[who] = nil
  for _, way in ipairs(mine or {}) do mine[way]:let_go(way) end
end

function M.forget() holds = {} end

return M
