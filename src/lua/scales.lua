-- scales.lua: keys and scales by name, for scripts that make or move notes (chords, scale). No tunings: tuning.lua's.
--
--   scales.Keys                  "C", "C#", ... "B"; scales.key(name): its semitones above C
--   scales.Names                 in order; scales.of[name]: the scale's notes, in semitones above its key
--   scales.nearest(note, steps, key)   the note of the scale nearest to a note (of two, the lower one)

local M = {}

M.Keys = { "C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B" }
local semitones = {}
for i, name in ipairs(M.Keys) do semitones[name] = i - 1 end
function M.key(name) return semitones[name] end

M.Seven = 8                     -- (the first so many have seven notes)
M.Names, M.of = {}, {}
for i, e in ipairs {
  { "Major", { 0, 2, 4, 5, 7, 9, 11 } }, { "Minor", { 0, 2, 3, 5, 7, 8, 10 } },
  { "Harm Minor", { 0, 2, 3, 5, 7, 8, 11 } }, { "Mel Minor", { 0, 2, 3, 5, 7, 9, 11 } },
  { "Dorian", { 0, 2, 3, 5, 7, 9, 10 } }, { "Phrygian", { 0, 1, 3, 5, 7, 8, 10 } },
  { "Lydian", { 0, 2, 4, 6, 7, 9, 11 } }, { "Mixolydian", { 0, 2, 4, 5, 7, 9, 10 } },
  { "Maj Penta", { 0, 2, 4, 7, 9 } }, { "Min Penta", { 0, 3, 5, 7, 10 } },
  { "Blues", { 0, 3, 5, 6, 7, 10 } }, { "Whole Tone", { 0, 2, 4, 6, 8, 10 } },
} do
  M.Names[i], M.of[e[1]] = e[1], e[2]
end

function M.nearest(note, steps, key)
  local pc, best = (note - key) % 12, nil
  for _, s in ipairs(steps) do
    for _, d in ipairs { s - 12 - pc, s - pc, s + 12 - pc } do
      if not best or math.abs(d) < math.abs(best) or math.abs(d) == math.abs(best) and d < best then best = d end
    end
  end
  return note + best
end

return M
