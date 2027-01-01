-- autochord.lua: one key plays a whole chord. Each note played adds the
-- other notes of the chosen chord above it, on the same channel.
--
-- Menu (at the end of the main menu):
--   Auto Chord   Off, Major, Minor, 7th, Maj7, Min7, Sus4, Power or Octave
--   Chord Hold   On: the chords go on sounding after the keys are let go,
--                until a key goes down with none held (the next chord);
--                with Auto Chord Off, keys are not held
--
-- Both are saved with the performance (a performance saved with them off
-- turns them off). A note ends with the last key that plays it (with
-- Chord Hold, with the next chord), so none hang, even if the chord type changes
-- while keys are held, and chords played legato keep the notes they share.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"

-- The notes added above the root, in semitones
local Chords = {
  Off = {}, Major = { 4, 7 }, Minor = { 3, 7 }, ["7th"] = { 4, 7, 10 }, Maj7 = { 4, 7, 11 },
  Min7 = { 3, 7, 10 }, Sus4 = { 5, 7 }, Power = { 7, 12 }, Octave = { 12 },
}

local cfg                       -- the settings: below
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

-- The settings, saved with the performance; the menu's items are made of them
local function hold_off() if not cfg.hold or cfg.chord == "Off" then release_kept() end end
cfg = performance.script_settings("autochord", {
  { "chord", "choice", "Off", label = "Auto Chord", choices = { "Off", "Major", "Minor", "7th", "Maj7", "Min7", "Sus4", "Power", "Octave" } },
  { "hold", "bool", false, label = "Chord Hold" },
}, hold_off, hold_off)

-- (after the scripts that move a note, which leave it in msg)
hooks.on("midi.note_on", function(ch, note, vel, msg)
  if cfg.chord == "Off" then return end -- (the key is not taken: a script after this one may)
  local key, root = ch * 128 + note, msg.data[1]
  if cfg.hold and next(down) == nil then release_kept() end -- the next chord
  let_go(key)                           -- (the key played again)
  down[key] = true
  local notes = { root }
  for _, step in ipairs(Chords[cfg.chord]) do
    local n = root + step
    if n <= 127 then notes[#notes + 1] = n end
  end
  for _, n in ipairs(notes) do
    midi.note_on(ch, n, vel)
    count[ch * 128 + n] = (count[ch * 128 + n] or 0) + 1
  end
  plays[key] = notes
  -- (its root too: a key whose note off it takes, it takes the note on of, so that a script after
  -- this one sees neither. It saw the note on and not the note off, and its notes hung)
  return true
end, { order = 10 })

hooks.on("midi.note_off", function(ch, note, _, msg)
  local key = ch * 128 + note
  if not down[key] then return end      -- (not a key played since this loaded)
  down[key] = nil
  if cfg.hold and cfg.chord ~= "Off" then kept[key] = true else let_go(key) end
  -- (the note off goes on to the synth too, unless a key of this script sounds its note: a key
  -- struck before this loaded and again since, with one note off, left the first note on)
  return count[ch * 128 + msg.data[1]] ~= nil
end, { order = 10 })

hooks.on("midi.panic", function(ch)      -- the channel's notes ended (all: ch nil)
  for _, t in ipairs { plays, down, kept, count } do
    for key in pairs(t) do
      if ch == nil or math.floor(key / 128) == ch then t[key] = nil end
    end
  end
end)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.setting_item(cfg, "chord"))
  menu.add(menus.main, menu.setting_item(cfg, "hold"))
end)

return {
  unload = function()
    for key in pairs(plays) do let_go(key) end
  end,
}
