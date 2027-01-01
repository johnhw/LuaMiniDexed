-- click.lua: short beeps in the output for who plays: a metronome, a signal. They take no TG, and no recording
-- of the sound has them: they are added after the recorder (audio/click.h). The master volume does not move them.
--
--   click.play(hz [, db [, ms [, delay_ms]]])   one of hz, as loud as db below full (default -18), gone after ms
--                       (default 40), begun delay_ms from now. True, or nil and why. 16 may sound or wait at once

local native = require "native"

local M = {}

function M.play(hz, db, ms, delay_ms)
  db = math.min(db or -18, 0)
  if native.md_click(hz, 10 ^ (db / 20), ms or 40, math.max(delay_ms or 0, 0) * 1000) == 0 then
    return nil, "click: too many at once, or not a pitch of 20 Hz to half the sample rate for 1 to 5000 ms"
  end
  return true
end

return M
