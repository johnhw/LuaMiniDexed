-- mpe.lua: MPE-style expression, each note on its own channel, as an MPE
-- controller sends them (lower zone: the master channel 1, notes on
-- channels 2-16). Each channel's pitch bend bends only its own notes, and
-- its channel pressure sets their level. Notes on channel 1 play as usual.
--
-- Set the TGs that play it to Omni (every channel), so that each note
-- reaches them whatever its channel. Range: the bend at full deflection,
-- in semitones (MPE's default is 48); Depth: the level at full pressure,
-- in dB.

local bit = require "bit"
local hooks = require "hooks"
local expression = require "expression"

local Range = 48
local Depth = 6

local notes = {}        -- [channel] = { [note] = true }, the keys down
local bend = {}         -- [channel] = semitones, the last bend
local gain = {}         -- [channel] = the last pressure's gain

local function each(ch, fn)
  for note in pairs(notes[ch] or {}) do
    for _, tg in ipairs(expression.tgs(ch)) do fn(tg, note) end
  end
end

hooks.on("midi.note_on", function(ch, note)
  if ch == 1 then return end
  notes[ch] = notes[ch] or {}
  notes[ch][note] = true
end)

hooks.on("midi.note_off", function(ch, note)
  if notes[ch] then notes[ch][note] = nil end
end)

hooks.on("midi.panic", function(ch)      -- the channel's notes ended (all: ch nil)
  if ch then
    notes[ch], bend[ch], gain[ch] = nil, nil, nil
  else
    notes, bend, gain = {}, {}, {}
  end
end)

-- A new note's voice starts with no bend and no gain of its own: once it
-- plays, it takes its channel's (an MPE controller sends them first)
hooks.on("midi.after", function(device, data, n)
  if n < 3 or bit.rshift(data[0], 4) ~= 0x9 or data[2] == 0 then return end
  local ch, note = bit.band(data[0], 15) + 1, data[1]
  if ch == 1 then return end
  for _, tg in ipairs(expression.tgs(ch)) do
    if bend[ch] then expression.note_pitch(tg, note, bend[ch]) end
    if gain[ch] then expression.note_gain(tg, note, gain[ch]) end
  end
end)

hooks.on("midi.pitch_bend", function(ch, value)
  if ch == 1 then return end    -- the master channel bends every note, as usual
  bend[ch] = value * Range / 8192
  each(ch, function(tg, note) expression.note_pitch(tg, note, bend[ch]) end)
  return true
end)

hooks.on("midi.aftertouch", function(ch, value)
  if ch == 1 then return end
  gain[ch] = expression.gain_of(Depth * value / 127)
  each(ch, function(tg, note) expression.note_gain(tg, note, gain[ch]) end)
  return true
end)
