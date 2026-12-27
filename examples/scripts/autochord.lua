-- autochord.lua: one key plays a whole chord. Each note played adds the
-- other notes of the chosen chord above it, on the same channel.
--
-- Menu (at the end of the main menu):
--   Chord        Off, Major, Minor, 7th, Maj7, Min7, Sus4, Power or Octave
--   Chord Hold   On: the chords go on sounding after the keys are let go,
--                until a key goes down with none held (the next chord);
--                with Chord Off, keys are not held
--
-- Both are saved with the performance (a performance saved with them off
-- turns them off). A note ends with the last key that plays it (with
-- Chord Hold, with the next chord), so none hang, even if the chord type changes
-- while keys are held, and chords played legato keep the notes they share.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"

-- The notes added above the root, in semitones
local Chords = {
  { "Off",    {} },
  { "Major",  { 4, 7 } },
  { "Minor",  { 3, 7 } },
  { "7th",    { 4, 7, 10 } },
  { "Maj7",   { 4, 7, 11 } },
  { "Min7",   { 3, 7, 10 } },
  { "Sus4",   { 5, 7 } },
  { "Power",  { 7, 12 } },
  { "Octave", { 12 } },
}

local chord = 1                 -- index into Chords
local hold = false              -- Chord Hold
local down = {}                 -- [ch * 128 + key] = true: the keys down
local plays = {}                -- [ch * 128 + key] = { the notes it plays, its own first }
local kept = {}                 -- [ch * 128 + key] = true: let go, kept sounding by Hold
local count = {}                -- [ch * 128 + note] = how many keys play it

-- A key's notes, each ended with the last key that plays it
local function let_go(key)
  local ch = math.floor(key / 128)
  for _, n in ipairs(plays[key] or {}) do
    local k = ch * 128 + n
    count[k] = (count[k] or 1) - 1
    if count[k] <= 0 then count[k] = nil midi.note_off(ch, n) end
  end
  plays[key], kept[key] = nil, nil
end

-- The chords Hold kept
local function release_kept()
  for key in pairs(kept) do let_go(key) end
end

-- (after the scripts that move a note, which leave it in msg)
hooks.on("midi.note_on", function(ch, note, vel, msg)
  local key, root = ch * 128 + note, msg.data[1]
  if hold and next(down) == nil then release_kept() end -- the next chord
  let_go(key)                           -- (the key played again)
  down[key] = true
  local notes = { root }
  for _, step in ipairs(Chords[chord][2]) do
    local n = root + step
    if n <= 127 then
      midi.note_on(ch, n, vel)
      notes[#notes + 1] = n
    end
  end
  for _, n in ipairs(notes) do count[ch * 128 + n] = (count[ch * 128 + n] or 0) + 1 end
  plays[key] = notes
end, { order = 10 })

hooks.on("midi.note_off", function(ch, note)
  local key = ch * 128 + note
  if not down[key] then return end      -- (not a key played since this loaded)
  down[key] = nil
  if hold and chord > 1 then kept[key] = true else let_go(key) end
  return true                           -- (its own note is among them)
end, { order = 10 })

hooks.on("midi.panic", function(ch)      -- the channel's notes ended (all: ch nil)
  for _, t in ipairs { plays, down, kept, count } do
    for key in pairs(t) do
      if ch == nil or math.floor(key / 128) == ch then t[key] = nil end
    end
  end
end)

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.value_item {
    name = "Chord", min = 1, max = #Chords,
    get = function() return chord end,
    set = function(v) chord = v end,
    format = function(v) return Chords[v][1] end,
  })
  table.insert(menus.main, menu.value_item {
    name = "Chord Hold", min = 0, max = 1,
    get = function() return hold and 1 or 0 end,
    set = function(v)
      hold = v == 1
      if not hold then release_kept() end
    end,
    format = function(v) return v == 1 and "On" or "Off" end,
  })
end)

-- Saved with the performance: { chord = "Major", hold = true }
hooks.on("performance.save", function(_, extra)
  if chord > 1 or hold then
    extra.autochord = { chord = chord > 1 and Chords[chord][1] or nil, hold = hold or nil }
  end
end)

hooks.on("performance.load", function(_, data)
  local saved = data.scripts and data.scripts.autochord
  saved = type(saved) == "table" and saved or {}
  chord = 1
  if hold and saved.hold ~= true then release_kept() end
  hold = saved.hold == true
  for i, c in ipairs(Chords) do
    if c[1] == saved.chord then chord = i end
  end
end)

return {
  unload = function()
    for key in pairs(plays) do let_go(key) end
  end,
}
