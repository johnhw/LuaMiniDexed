-- expression.lua: per-note expression. Each note playing on a TG can have
-- its own gain and pitch (Synth_Dexed, cores/dexed/patches/synth-dexed-notes.diff),
-- set by key, until its voice takes a new note:
--
--   expression.note_gain(tg, note, gain)       1: as played
--   expression.note_pitch(tg, note, semitones) 0: none; fractions bend
--   expression.tgs(ch)                         the TGs a channel plays
--
-- and the uses built on them, each switched on by a script or startup.lua:
--
--   expression.poly_pressure(depth_db, curve)
--       poly aftertouch raises each note's level, up to depth_db at full
--       pressure (default 6 dB); curve(p) maps the pressure 0..1 (default:
--       as is). nil or false: off again.
--
-- The voices see a gain change ramped over 64 frames (1.3 ms), a pitch
-- change at the next 64-frame block, as Dexed's own controllers.

local native = require "native"
local hooks = require "hooks"
local synth = require "synth"
local channels = require "channels"

local M = {}

local md_tg_note_gain, md_tg_note_pitch = native.md_tg_note_gain, native.md_tg_note_pitch

function M.note_gain(tg, note, gain)
  md_tg_note_gain(tg, note, gain)
end

function M.note_pitch(tg, note, semitones)
  md_tg_note_pitch(tg, note, semitones)
end

-- The active TGs a channel's messages play (their channel, or Omni)
function M.tgs(ch)
  local list = {}
  for tg = 1, native.md_tg_count() do
    if channels.matches(synth.channel(tg), ch) then list[#list + 1] = tg end
  end
  return list
end

-- dB to a gain
local function gain_of(db)
  return 10 ^ (db / 20)
end
M.gain_of = gain_of

local matches = channels.matches
local pressure_hook
function M.poly_pressure(depth_db, curve)
  if pressure_hook then
    hooks.off("midi.poly_aftertouch", pressure_hook)
    pressure_hook = nil
  end
  if not depth_db then return true end
  curve = curve or function(p) return p end
  pressure_hook = function(ch, note, value)
    local gain = gain_of(depth_db * curve(value / 127))
    for tg = 1, native.md_tg_count() do              -- (as M.tgs, without a list a message)
      if matches(synth.channel(tg), ch) then md_tg_note_gain(tg, note, gain) end
    end
  end
  hooks.on("midi.poly_aftertouch", pressure_hook)
  return true
end

return M
