-- chords.lua: a chord player. Each key plays a whole chord: one of thirty
-- kinds, or the chord the key has in a key and scale; in any inversion
-- (or the one nearest the last chord), voiced close, drop 2, drop 3 or
-- open, with a bass note under it, struck at once or strummed.
-- (autochord.lua is the simple one: start there to see how it works.)
--
-- Menu: Chords (at the end of the main menu)
--   Mode       Off; Fixed: every key plays the Chord below, with the key as
--              its root; Diatonic: each key plays the chord of its degree in
--              Key and Scale (C in C major: C major; D: D minor; B: B dim),
--              and a key not in the scale plays the Chord below (Bb in C
--              major, with Chord Major: the bVII)
--   Chord      Major, Minor, Dim, Aug, Sus2, Sus4, 6, m6, 7, Maj7, m7, m7b5,
--              Dim7, mMaj7, 7sus4, Add9, mAdd9, 6/9, 9, Maj9, m9, 7b9, 7#9,
--              11, m11, 13, Maj13, Quartal, Power, Octave
--   Key        the key of Diatonic: C to B
--   Scale      Major, Minor, Harm Minor, Mel Minor, Dorian, Phrygian,
--              Lydian, Mixolydian
--   Size       Diatonic's chords: Triad, 7th or 9th (thirds stacked in the
--              scale: in C major, G is G B D, G7 or G9)
--   Inversion  Root, 1st, 2nd, 3rd (the lowest notes moved an octave up;
--              a chord of fewer notes stops at its last), or Smooth: of
--              every inversion, an octave either side, the one nearest the
--              chord played before, so that the voices move least (the
--              way a keyboard player would join the chords)
--   Voicing    Close; Drop 2 or Drop 3: the second or third note from the
--              top an octave down (a guitar's or big band's spread);
--              Open: every other note from the bottom an octave up
--   Bass       Off, or the root an octave (-1 Oct) or two below the key
--   Strum      0 ms: the notes all at once; more: one after the other,
--              so far apart (up to 200 ms)
--   Strum Dir  Up (the lowest first), Down, or Alternate, as a guitarist's
--              down and up strokes
--   Hold       On: the chords go on sounding after the keys are let go,
--              until a key goes down with none held (the next chord)
--
-- The settings are saved with the performance (a performance saved with
-- it off turns it off). The key played is the root, but is not itself
-- played unless the chord has it there: with an inversion or Smooth the
-- chord sits above it (Smooth: or below). A note sounding in the chord
-- before and the next one, played legato, goes on without being struck
-- again. A note ends with the last key that plays it, so none hang,
-- whatever is changed while keys are held. Notes outside 0-127 are left
-- out. The tables below are the place to add chords and scales.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local sched = require "sched"

-- The chords, in semitones above the root, low to high; the menu's order
local Chords = {
  { "Major", { 0, 4, 7 } }, { "Minor", { 0, 3, 7 } }, { "Dim", { 0, 3, 6 } },
  { "Aug", { 0, 4, 8 } }, { "Sus2", { 0, 2, 7 } }, { "Sus4", { 0, 5, 7 } },
  { "6", { 0, 4, 7, 9 } }, { "m6", { 0, 3, 7, 9 } }, { "7", { 0, 4, 7, 10 } },
  { "Maj7", { 0, 4, 7, 11 } }, { "m7", { 0, 3, 7, 10 } }, { "m7b5", { 0, 3, 6, 10 } },
  { "Dim7", { 0, 3, 6, 9 } }, { "mMaj7", { 0, 3, 7, 11 } }, { "7sus4", { 0, 5, 7, 10 } },
  { "Add9", { 0, 4, 7, 14 } }, { "mAdd9", { 0, 3, 7, 14 } }, { "6/9", { 0, 4, 7, 9, 14 } },
  { "9", { 0, 4, 7, 10, 14 } }, { "Maj9", { 0, 4, 7, 11, 14 } }, { "m9", { 0, 3, 7, 10, 14 } },
  { "7b9", { 0, 4, 7, 10, 13 } }, { "7#9", { 0, 4, 7, 10, 15 } },
  { "11", { 0, 7, 10, 14, 17 } },               -- (no third: it clashes with the 11th)
  { "m11", { 0, 3, 7, 10, 14, 17 } },
  { "13", { 0, 4, 10, 14, 21 } },               -- (no fifth, no 11th, as they are played)
  { "Maj13", { 0, 4, 11, 14, 21 } },
  { "Quartal", { 0, 5, 10, 15 } }, { "Power", { 0, 7, 12 } }, { "Octave", { 0, 12 } },
}

-- The scales' seven notes, in semitones above the key
local Scales = {
  { "Major", { 0, 2, 4, 5, 7, 9, 11 } }, { "Minor", { 0, 2, 3, 5, 7, 8, 10 } },
  { "Harm Minor", { 0, 2, 3, 5, 7, 8, 11 } }, { "Mel Minor", { 0, 2, 3, 5, 7, 9, 11 } },
  { "Dorian", { 0, 2, 3, 5, 7, 9, 10 } }, { "Phrygian", { 0, 1, 3, 5, 7, 8, 10 } },
  { "Lydian", { 0, 2, 4, 6, 7, 9, 11 } }, { "Mixolydian", { 0, 2, 4, 5, 7, 9, 10 } },
}

local Keys = { "C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B" }
local Sizes = { Triad = 3, ["7th"] = 4, ["9th"] = 5 }                -- notes a chord
local Inversions = { Root = 0, ["1st"] = 1, ["2nd"] = 2, ["3rd"] = 3 } -- (and Smooth)
local Bass = { Off = nil, ["-1 Oct"] = -12, ["-2 Oct"] = -24 }

-- The names, for the menu; the tables by name
local function names(list)
  local t, by = {}, {}
  for i, e in ipairs(list) do t[i], by[e[1]] = e[1], e[2] end
  return t, by
end
local chord_names, chord_of = names(Chords)
local scale_names, scale_of = names(Scales)

local cfg                       -- the settings: below
local down = {}                 -- [ch * 128 + key] = true: the keys down
local plays = {}                -- [ch * 128 + key] = { ch, vel, notes, on = how many
                                --   are struck so far, task = the strum's next }
local kept = {}                 -- [ch * 128 + key] = true: let go, kept sounding by Hold
local count = {}                -- [ch * 128 + note] = how many keys play it
local last = nil                -- the last chord's notes (no bass), for Smooth
local stroke_up = true          -- Alternate: the next strum goes up
local key_pc = 0                -- Key, in semitones above C

---------------------------------------------------------------------------
-- The chord: what it has, and how it is voiced

-- The intervals of the chord a note has: in Diatonic, its degree's, by
-- thirds in the scale (if it is in it); else the Chord's
local function intervals(note)
  if cfg.mode == "Diatonic" then
    local scale = scale_of[cfg.scale]
    local pc = (note - key_pc) % 12
    for d = 1, 7 do
      if scale[d] == pc then
        local t = {}
        for i = 0, Sizes[cfg.size] - 1 do
          local step = d - 1 + 2 * i            -- (the degree, from 0, of the note)
          t[#t + 1] = scale[step % 7 + 1] + 12 * math.floor(step / 7) - pc
        end
        return t
      end
    end
  end
  return chord_of[cfg.chord]
end

local function sort_unique(t)
  table.sort(t)
  for i = #t, 2, -1 do if t[i] == t[i - 1] then table.remove(t, i) end end
  return t
end

-- The intervals inverted (inv of the lowest notes an octave up), then voiced
local function shape(ivals, inv, voicing)
  local t = {}
  for i, v in ipairs(ivals) do t[i] = v end
  for i = 1, math.min(inv, #t - 1) do t[i] = t[i] + 12 end
  sort_unique(t)
  local n = #t
  if voicing == "Drop 2" and n >= 3 then t[n - 1] = t[n - 1] - 12
  elseif voicing == "Drop 3" and n >= 4 then t[n - 2] = t[n - 2] - 12
  elseif voicing == "Open" then
    for i = 2, n, 2 do t[i] = t[i] + 12 end
  end
  return sort_unique(t)
end

-- How far apart two chords are: each note to the nearest of the other's,
-- both ways (so chords of different sizes compare too)
local function distance(a, b)
  local d = 0
  for _ = 1, 2 do
    for _, x in ipairs(a) do
      local near = math.huge
      for _, y in ipairs(b) do near = math.min(near, math.abs(x - y)) end
      d = d + near
    end
    a, b = b, a
  end
  return d
end

-- The chord's notes for a root, low to high; then those with the bass
local function voice(root)
  local ivals = intervals(root)
  local notes
  if cfg.inversion == "Smooth" and last then
    local best = math.huge
    for inv = 0, #ivals - 1 do
      for _, octave in ipairs { 0, -12, 12 } do
        local t = shape(ivals, inv, cfg.voicing)
        for i = 1, #t do t[i] = root + octave + t[i] end
        local d = distance(t, last)
        if d < best then best, notes = d, t end
      end
    end
  else
    notes = shape(ivals, Inversions[cfg.inversion] or 0, cfg.voicing)
    for i = 1, #notes do notes[i] = root + notes[i] end
  end
  last = notes
  local all = {}
  if Bass[cfg.bass] then all[1] = root + Bass[cfg.bass] end
  for _, n in ipairs(notes) do all[#all + 1] = n end
  sort_unique(all)                      -- (the bass may be among them, or above a drop)
  for i = #all, 1, -1 do
    if all[i] < 0 or all[i] > 127 then table.remove(all, i) end
  end
  return all
end

---------------------------------------------------------------------------
-- Playing it

-- The next note of a chord
local function strike(p)
  p.on = p.on + 1
  local n = p.notes[p.on]
  local k = p.ch * 128 + n
  if not count[k] then midi.note_on(p.ch, n, p.vel) end      -- (legato: goes on)
  count[k] = (count[k] or 0) + 1
end

-- The next note, then the one after it strum ms later, to the last
local function strum(p)
  p.task = nil
  strike(p)
  if p.on < #p.notes then p.task = sched.after(cfg.strum, strum, p) end
end

-- A key's notes, each ended with the last key that plays it
local function let_go(key)
  local p = plays[key]
  if not p then return end
  if p.task then p.task:cancel() end
  for i = 1, p.on do
    local k = p.ch * 128 + p.notes[i]
    count[k] = (count[k] or 1) - 1
    if count[k] <= 0 then count[k] = nil midi.note_off(p.ch, p.notes[i]) end
  end
  plays[key], kept[key] = nil, nil
end

-- The chords Hold kept
local function release_kept()
  for key in pairs(kept) do let_go(key) end
end

-- The settings, saved with the performance; the menu is made of them
local function key_index()
  for i, k in ipairs(Keys) do if k == cfg.key then key_pc = i - 1 end end
end
cfg = performance.script_settings("chords", {
  { "mode", "choice", "Off", choices = { "Off", "Fixed", "Diatonic" } },
  { "chord", "choice", "Major", choices = chord_names },
  { "key", "choice", "C", choices = Keys },
  { "scale", "choice", "Major", choices = scale_names },
  { "size", "choice", "Triad", choices = { "Triad", "7th", "9th" } },
  { "inversion", "choice", "Root", choices = { "Root", "1st", "2nd", "3rd", "Smooth" } },
  { "voicing", "choice", "Close", choices = { "Close", "Drop 2", "Drop 3", "Open" } },
  { "bass", "choice", "Off", choices = { "Off", "-1 Oct", "-2 Oct" } },
  { "strum", "number", 0, min = 0, max = 200, step = 5, format = function(v) return v .. " ms" end },
  { "strum_dir", "choice", "Up", choices = { "Up", "Down", "Alternate" }, label = "Strum Dir" },
  { "hold", "bool", false },
}, function()                   -- a performance is loaded
  key_index()
  last = nil
  if not cfg.hold or cfg.mode == "Off" then release_kept() end
end, function(_, key)           -- one is set in the menu
  if key == "key" then key_index() end
  if not cfg.hold or cfg.mode == "Off" then release_kept() end
end)
key_index()

-- (after the scripts that move a note, which leave it in msg)
hooks.on("midi.note_on", function(ch, note, vel, msg)
  if cfg.mode == "Off" then return end
  local key = ch * 128 + note
  if cfg.hold and next(down) == nil then release_kept() end -- the next chord
  let_go(key)                           -- (the key played again)
  down[key] = true
  local notes = voice(msg.data[1])
  local up = cfg.strum_dir == "Up" or cfg.strum_dir == "Alternate" and stroke_up
  stroke_up = not stroke_up
  if not up then
    for i = 1, math.floor(#notes / 2) do
      notes[i], notes[#notes + 1 - i] = notes[#notes + 1 - i], notes[i]
    end
  end
  local p = { ch = ch, vel = vel, notes = notes, on = 0 }
  plays[key] = p
  if #notes == 0 then return true end
  if cfg.strum == 0 then
    while p.on < #notes do strike(p) end
  else
    strum(p)
  end
  return true                           -- (the key's own note is not played)
end, { order = 10 })

hooks.on("midi.note_off", function(ch, note, _, msg)
  local key = ch * 128 + note
  if not down[key] then return end      -- (not a key played since this was on)
  down[key] = nil
  if cfg.hold and cfg.mode ~= "Off" then kept[key] = true else let_go(key) end
  -- (the note off goes on to the synth too, unless a key of this script sounds its note: a key
  -- struck before this loaded and again since, with one note off, left the first note on)
  return count[ch * 128 + msg.data[1]] ~= nil
end, { order = 10 })

hooks.on("midi.panic", function(ch)      -- the channel's notes ended (all: ch nil)
  for key, p in pairs(plays) do
    if ch == nil or p.ch == ch then
      if p.task then p.task:cancel() end
      plays[key] = nil
    end
  end
  for _, t in ipairs { down, kept, count } do
    for key in pairs(t) do
      if ch == nil or math.floor(key / 128) == ch then t[key] = nil end
    end
  end
end)

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.settings("Chords", cfg))
end)

return {
  unload = function()
    for key in pairs(plays) do let_go(key) end
  end,
}
