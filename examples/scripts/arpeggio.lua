-- arpeggio.lua: a basic arpeggiator. While it is on, the keys held are
-- not played as they are; their notes are played one at a time, in turn,
-- at a steady rate.
--
-- Menu: Arpeggio (at the end of the main menu)
--   Mode      Off, Up, Down, Up/Down, Random or Played (the order the
--             keys went down)
--   Steps     notes a beat: 1 (quarter notes), 2 (eighths), 3 (triplets)
--             or 4 (sixteenths)
--   Octaves   the pattern repeats this many octaves up, 1-4
--   Gate      how long each note sounds, as a % of a step
--   Hold      On: the notes go on after the keys are let go, until the
--             next key goes down with none held (a new chord)
--
-- The steps follow the tempo (tempo.lua: MIDI menu > Tempo, or the MIDI
-- clock that comes in), on its grid, swung by tempo.swing. The settings
-- are saved with the performance (a performance saved with it off turns
-- it off). The notes go out on the channel of the last key pressed.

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

local function on() return cfg.mode > 1 end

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
  local mode = Modes[cfg.mode]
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

local early = nil               -- the beat of a note played at once (a key went down)

-- A step: beat is the grid's (nil: at once, for a key that went down)
local function step(beat)
  if beat and early and beat - early < 0.5 / cfg.steps then
    early = nil         -- just played at once: this step is skipped
    return
  end
  early = nil
  release()
  if #held == 0 then return end
  local notes = pattern()
  local n
  if Modes[cfg.mode] == "Random" then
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
end

hooks.on("midi.note_on", function(ch, note, vel)
  if not on() then return end
  if cfg.hold == 1 and not any_down() then held = {} end        -- a new chord
  for _, k in ipairs(held) do
    if k.note == note then              -- (kept by Hold, played again)
      k.down, k.vel, k.ch, channel = true, vel, ch, ch
      return true
    end
  end
  if #held == 0 then pos = 0 end
  held[#held + 1] = { ch = ch, note = note, vel = vel, down = true }
  channel = ch
  if #held == 1 then            -- the first note at once, then on the beat
    step()
    early = tempo.beat()
  end
  return true
end)

hooks.on("midi.note_off", function(ch, note)
  for i, k in ipairs(held) do
    if k.note == note and k.down then
      if cfg.hold == 1 then k.down = false else table.remove(held, i) end
      return true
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
end)

-- Saved with the performance: each its default, lowest and highest
cfg = performance.script_settings("arpeggio", {
  mode = { 1, 1, #Modes }, steps = { 2, 1, 4 }, octaves = { 1, 1, 4 },
  gate = { 50, 5, 100 }, hold = { 0, 0, 1 },
}, function()
  held = {}
  restart()
end)
restart()                       -- (loaded while a performance that has it on plays)

local function item(name, key, format)
  local min, max = performance.setting_range(cfg, key)
  return menu.value_item {
    name = name, min = min, max = max, format = format,
    get = function() return cfg[key] end,
    set = function(v)
      cfg[key] = v
      if key == "mode" and not on() then held = {} end
      if key == "hold" then
        if v == 0 then unhold() end
        return
      end
      restart()
    end,
  }
end

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Arpeggio", {
    item("Mode", "mode", function(v) return Modes[v] end),
    item("Steps", "steps"),
    item("Octaves", "octaves"),
    item("Gate", "gate", function(v) return v .. "%" end),
    item("Hold", "hold", function(v) return v == 1 and "On" or "Off" end),
  }))
end)

return { unload = release }
