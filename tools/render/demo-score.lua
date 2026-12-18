-- A short demo for render.sh (times and lengths in seconds): chords, a bass
-- line, a hard-hit melody, the mod wheel up and down. E.g.
--   tools/render/render.sh src/config/performance.lua tools/render/demo-score.lua demo.wav
return { tail = 6,
  { at = 0, notes = { 48, 55, 60, 64, 67 }, vel = 90, len = 4 },
  { at = 0, note = 36, vel = 100, len = 4 },
  { at = 4, notes = { 45, 52, 57, 60, 64 }, vel = 90, len = 4 },
  { at = 4, note = 33, vel = 100, len = 4 },
  { at = 4, cc = 1, value = 0, to = 127, over = 3 },
  { at = 8, notes = { 41, 48, 53, 57, 60 }, vel = 85, len = 4 },
  { at = 8, note = 29, vel = 100, len = 4 },
  { at = 8.5, note = 76, vel = 120, len = 0.5 }, { at = 9, note = 79, vel = 115, len = 0.5 },
  { at = 9.5, note = 84, vel = 127, len = 1.5 },
  { at = 12, notes = { 43, 50, 55, 59, 62 }, vel = 95, len = 5 },
  { at = 12, note = 31, vel = 100, len = 5 },
  { at = 12, cc = 1, value = 127, to = 0, over = 4 },
}
