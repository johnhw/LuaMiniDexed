-- arpeggio.lua: a basic arpeggiator. While it is on, the keys held are
-- not played as they are; their notes are played one at a time, in turn,
-- at a steady rate. It is on as it is loaded: a performance that has it
-- off is saved with it off.
--
-- Menu: Arpeggio (at the end of the main menu)
--   Mode      Off, Up, Down, Up/Down, Random or Played (the order the
--             keys went down)
--   Channel   the keys it takes: All, or one MIDI channel's, so that a bass
--             or drums on others play as they are
--   Chord Channel  Off, or a MIDI channel on which the keys held are played
--             as they are, as long as the notes run: a bass, a soft pad
--   Steps     notes a beat: 1 (quarter notes), 2 (eighths), 3 (triplets)
--             or 4 (sixteenths)
--   Octaves   the pattern repeats this many octaves up, 1-4
--   Gate      how long each note sounds, as a % of a step
--   Hold      On: the notes go on after the keys are let go, until the
--             next key goes down with none held (a new chord)
--
-- The steps follow the tempo (tempo.lua: MIDI menu > Tempo, or the MIDI
-- clock that comes in), on its grid, swung by tempo.swing. The settings
-- are saved with the performance. The notes go out on the channel of the
-- last key pressed.
--
-- A Stop (a sequencer's, a DAW's) stops it, though the keys are down or
-- held: without this it would go on at the tempo set here, once the
-- sequencer's clock has gone. A Start or Continue has it go on; so does the
-- next key, for who plays on alone.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local sched = require "sched"
local tempo = require "tempo"

local Modes = { "Off", "Up", "Down", "Up/Down", "Random", "Played" }

local cfg                       -- the settings: below

local held = {}                 -- the keys held (or kept by Hold), in the order pressed:
        -- { ch, note, vel, down = the key is down }
local channel = 1               -- the channel of the last key pressed (1-16)
local pos = 0                   -- the step in the pattern
local sounding = nil            -- { ch, note } playing now
local task = nil                -- the step task
local stopped = false           -- by a Stop: no steps until a Start, a Continue or a key

local function on() return cfg.mode ~= "Off" end

local function release()
  if sounding then
    midi.note_off(sounding[1], sounding[2])
    sounding = nil
  end
end

-- The pattern: the notes held, in mode order, over the octaves
local function pattern()
  local keys = {}
  for i, k in ipairs(held) do keys[i] = k end
  local mode = cfg.mode
  if mode ~= "Played" then
    table.sort(keys, function(a, b) return a.note < b.note end)
  end
  local notes = {}
  for o = 0, cfg.octaves - 1 do
    for _, k in ipairs(keys) do
      local n = k.note + 12 * o
      if n <= 127 then notes[#notes + 1] = { n, k.vel } end
    end
  end
  if mode == "Down" then
    for i = 1, math.floor(#notes / 2) do
      notes[i], notes[#notes + 1 - i] = notes[#notes + 1 - i], notes[i]
    end
  elseif mode == "Up/Down" then
    for i = #notes - 1, 2, -1 do notes[#notes + 1] = notes[i] end
  end
  return notes
end

-- The chord itself, on a channel of its own (Chord Channel): what is held, and no more
local under = {}                -- [note] = the channel it sounds on
local function chord()
  local want = {}
  if on() and not stopped and cfg.chord_channel > 0 then
    for _, k in ipairs(held) do want[k.note] = k.vel end
  end
  for note, ch in pairs(under) do
    if not want[note] or ch ~= cfg.chord_channel then
      midi.note_off(ch, note)
      under[note] = nil
    end
  end
  for note, vel in pairs(want) do
    if not under[note] then
      midi.note_on(cfg.chord_channel, note, vel)
      under[note] = cfg.chord_channel
    end
  end
end

local early = nil               -- the beat of a note played at once (a key went down)

-- A step: beat is the grid's (nil: at once, for a key that went down)
local function step(beat)
  if beat and early and beat - early < 0.5 / cfg.steps then
    early = nil         -- just played at once: this step is skipped
    return
  end
  early = nil
  release()
  if #held == 0 or stopped then return end
  local notes = pattern()
  local n
  if cfg.mode == "Random" then
    n = notes[math.random(#notes)]
  else
    n = notes[pos % #notes + 1]
    pos = pos + 1
  end
  midi.note_on(channel, n[1], n[2])
  local this = { channel, n[1] }
  sounding = this
  local gate = tempo.ms(1 / cfg.steps) * cfg.gate / 100
  sched.after(gate, function()
    if sounding == this then release() end
  end)
end

-- Starts (or restarts, at a new rate) the step task
local function restart()
  if task then task:cancel() task = nil end
  release()
  if on() then task = tempo.every(1 / cfg.steps, step) end
end

local function any_down()
  for _, k in ipairs(held) do if k.down then return true end end
  return false
end

-- Hold off: the keys let go are dropped
local function unhold()
  for i = #held, 1, -1 do
    if not held[i].down then table.remove(held, i) end
  end
  if #held == 0 then release() end
  chord()
end

hooks.on("midi.note_on", function(ch, note, vel)
  if not on() or cfg.channel ~= 0 and ch ~= cfg.channel then return end
  local again = stopped
  stopped = false
  if cfg.hold and not any_down() then held = {} end        -- a new chord
  for _, k in ipairs(held) do
    if k.note == note and k.ch == ch then       -- (kept by Hold, played again)
      k.down, k.vel, channel = true, vel, ch
      return true
    end
  end
  if #held == 0 then pos = 0 end
  held[#held + 1] = { ch = ch, note = note, vel = vel, down = true }
  channel = ch
  if #held == 1 or again then   -- the first note at once, then on the beat
    step()
    early = tempo.beat()
  end
  chord()
  return true
end)

hooks.on("midi.note_off", function(ch, note)
  for i, k in ipairs(held) do
    if k.note == note and k.ch == ch and k.down then    -- (the channel too: a key on another let
      if cfg.hold then k.down = false else table.remove(held, i) end    -- go took this one's)
      -- (the note off goes on, to the scripts after this one and to the synth: a key struck before the arpeggio was on and
      -- again since, with one note off, left on what it had played first. The arpeggio's own, of that note, ends with it)
      if sounding and sounding[1] == ch and sounding[2] == note then release() end
      chord()
      return
    end
  end
  -- not one of ours (held before the arpeggio was on): plays as usual
end)

-- A channel's notes ended (all: ch nil): its keys are up
hooks.on("midi.panic", function(ch)
  for i = #held, 1, -1 do
    if ch == nil or held[i].ch == ch then table.remove(held, i) end
  end
  if sounding and (ch == nil or sounding[1] == ch) then sounding = nil end
  for note, on_ch in pairs(under) do if ch == nil or on_ch == ch then under[note] = nil end end
  chord()
end)

hooks.on("tempo.stop", function()
  stopped = true
  release()
  chord()
end)
hooks.on("tempo.start", function() stopped, pos = false, 0 chord() end)
hooks.on("tempo.continue", function() stopped = false chord() end)

-- The settings, saved with the performance; the menu is made of them
cfg = performance.script_settings("arpeggio", {
  { "mode", "choice", "Up", choices = Modes },
  { "channel", "number", 0, min = 0, max = 16, format = function(v) return v == 0 and "All" or tostring(v) end },
  { "chord_channel", "number", 0, min = 0, max = 16, label = "Chord Channel", format = function(v) return v == 0 and "Off" or tostring(v) end },
  { "steps", "number", 2, min = 1, max = 4 },
  { "octaves", "number", 1, min = 1, max = 4 },
  { "gate", "number", 50, min = 5, max = 100, format = function(v) return v .. "%" end },
  { "hold", "bool", false },
}, function()                   -- a performance is loaded
  held = {}
  chord()
  restart()
end, function(_, key)           -- one is set in the menu
  if key == "hold" then
    if not cfg.hold then unhold() end
    return
  end
  if key == "mode" and not on() or key == "channel" then held = {} end
  chord()
  restart()
end)
restart()                       -- (loaded while a performance that has it on plays)

hooks.on("menu.build", function(menus)
  menu.add(menus.main, menu.settings("Arpeggio", cfg))
end)

return { unload = function() held = {} chord() release() end }
