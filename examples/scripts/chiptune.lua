-- chiptune.lua: what the tunes of old home computers did to a note, in three parts, each of use alone:
--
--   Arpeggio   a chord on ONE voice: its pitch jumps through the keys held, 50 times a second.
--              Or each key plays a chord of its own (Major, Minor...), with one finger
--   Ornaments  a few quick jumps as a note begins, before it settles: "kabloop". One for every
--              note, and another for those struck hard
--   Slides     up to a note, down to it, or a fall off it, when you say so: the actions
--              slide_up, slide_down and slide_fall
--
-- The tables Chords and Shapes below are yours to add to: a new line is in the menu at once.
--
-- Menu: Chiptune (at the end of the main menu)
--   Arpeggio   Chord     Off, Held (the keys held are the chord), or a chord for each key
--              Order     Up, Down or Up/Down
--              Step      how many frames each note of it lasts
--              Channel   whose keys it takes: All, or one MIDI channel's
--   Ornaments  Shape     what every note begins with
--              Accent    what a note struck hard begins with instead (Off: as the others)
--              From      the velocity that counts as hard
--              Channel
--   Slides     Up To, Down To, Fall    Select: as the actions
--              Each Note Off, or every note slides Up to its pitch, or Down to it
--              Range     how far, in semitones
--              Time      how long, in ms
--              Channel
--   Frames     how many times a second the pitch moves. A tune moved it once for each picture
--              on the television: 50 times in Europe, 60 in America
--
-- slide_up and slide_down act on the notes held; with none held, on the next one. slide_fall
-- lets the notes held go at the bottom. In minidexed.lua, for a button or a foot switch:
--   controls.buttons = { { pin = 16, click = "slide_up", long_press = "slide_fall" } }
--   midi.cc[80] = "action:slide_fall"          (a CC on the channel controls.midi_channel)
-- and for a knob: midi.cc[20] = "script.chiptune.range"
--
-- How it works: no note is struck again. Each note that sounds has a pitch of its own
-- (expression.note_pitch), over the key's, and only that moves: so the wheel, its range and the
-- TG's tuning go on as ever, and a new note begins with none. A jump is counted in keys of the
-- TG's tuning (in a scale that has not 12 notes, 12 keys are not an octave).
-- It suits sounds that are there at once and stay: a slow attack hides an ornament.

local bit = require "bit"
local actions = require "actions"
local channels = require "channels"
local expression = require "expression"
local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local performance = require "performance"
local sched = require "sched"
local synth = require "synth"
local tuning = require "tuning"

-- The chords of one finger: keys above the one played
local Chords = {
  { "Major", { 0, 4, 7 } },
  { "Minor", { 0, 3, 7 } },
  { "7th", { 0, 4, 7, 10 } },
  { "Minor 7th", { 0, 3, 7, 10 } },
  { "Major 7th", { 0, 4, 7, 11 } },
  { "Sus 4", { 0, 5, 7 } },
  { "Dim", { 0, 3, 6 } },
  { "Fifth", { 0, 7, 12 } },
  { "Octave", { 0, 12 } },
}

-- The ornaments: where the pitch is in each frame, in keys from the note; then the note
local Shapes = {
  { "Kabloop", { 12, -12, -12, -5 } },          -- "ka", and "bloop" up from below
  { "Octave", { 12, 12 } },
  { "Fifth", { 7, 7 } },
  { "Tumble", { 12, 12, 7, 7 } },
  { "Flip", { 12, 0, 12, 0 } },
  { "Trill", { 0, 0, 2, 2, 0, 0, 2, 2 } },
  { "Zap", { 36, 28, 21, 15, 10, 6, 3 } },
}

local Most = 16                 -- the notes followed at once: past these the oldest is left as it is
local Together = 60000          -- us: keys let go within this of each other were let go together

-- The names of a table above, after others; and what each stands for: choices, by_name
local function names(first, list)
  local by_name = {}
  for _, row in ipairs(list) do
    first[#first + 1] = row[1]
    by_name[row[1]] = row[2]
  end
  return first, by_name
end
local ChordNames, chord_of = names({ "Off", "Held" }, Chords)
local ShapeNames, shape_of = names({ "Off" }, Shapes)

local function channel_name(v) return v == 0 and "All" or tostring(v) end
local function channel_row(name)
  return { name, "number", 0, min = 0, max = 16, label = "Channel", format = channel_name }
end

local loaded, changed           -- (below)
local cfg = performance.script_settings("chiptune", {
  { "chord", "choice", "Held", choices = ChordNames },
  { "order", "choice", "Up", choices = { "Up", "Down", "Up/Down" } },
  { "step", "number", 1, min = 1, max = 12 },
  channel_row("chord_channel"),
  { "shape", "choice", "Off", choices = ShapeNames },
  { "accent", "choice", "Kabloop", choices = ShapeNames },
  { "accent_from", "number", 100, min = 1, max = 127, label = "From" },
  channel_row("shape_channel"),
  { "each_note", "choice", "Off", choices = { "Off", "Up", "Down" } },
  { "range", "number", 12, min = 1, max = 36 },
  { "time", "number", 200, min = 20, max = 2000, step = 10, format = function(v) return v .. " ms" end },
  channel_row("slide_channel"),
  { "frames", "number", 50, min = 10, max = 200 },
}, function() loaded() end, function(_, key) changed(key) end)

local function hears(setting, ch) return setting == 0 or setting == ch end

-- The notes whose pitch moves, or may: as many tables as there will ever be (none is made as you play)
local voices = {}
for i = 1, Most do
  voices[i] = {
    on = false,                 -- in use
    ch = 1, note = 0, down = false,
    start = 0, frame = 0,       -- when it began (us), and the frame it is in, from 0
    shape = nil,                -- its ornament, a list of Shapes
    keys = nil,                 -- the keys held that it plays in turn: held[ch]
    slide = nil,                -- "Up", "Down" or "Fall", from
    slide_from = 0,             -- this time (us)
    keys_off = 0, semitones = 0,        -- where its pitch is: keys, and semitones, from the note
  }
end

-- Chord at Held: the keys of each channel, from the lowest
local held = {}
for ch = 1, 16 do
  held[ch] = { up = {}, down = 0, note = nil }  -- (up: [key] = when it was let go; down: how many
end                                             -- are not; note: the one that was struck, and sounds)

local armed = nil               -- the slide the next note has: "Up" or "Down"

---------------------------------------------------------------------------
-- The pitch of a note

-- The tunings of the TGs that have one ([tg] = Hz by key), looked at once a second at the most, as
-- a note begins: tuning.custom makes a table (nil, for equal temperament)
local scales, shifts, looked = {}, {}, -math.huge
local function look(now)
  if now - looked < 1e6 then return end
  looked = now
  for tg = 1, synth.tg_count() do
    scales[tg], shifts[tg] = tuning.custom(tg), synth.get(tg, "note_shift")
  end
end

-- So many keys up from a note, in semitones
local function interval(tg, note, keys)
  local hz = scales[tg]
  if not hz or keys == 0 then return keys end
  note = note + shifts[tg]
  local from, to = hz[note], hz[note + keys]
  return from and to and 12 * math.log(to / from) / math.log(2) or keys
end

local function set_pitch(v, keys, semitones)
  if keys == v.keys_off and semitones == v.semitones then return end
  v.keys_off, v.semitones = keys, semitones
  for tg = 1, synth.tg_count() do
    if channels.matches(synth.channel(tg), v.ch) then
      expression.note_pitch(tg, v.note, interval(tg, v.note, keys) + semitones)
    end
  end
end

-- Whether a TG has a note that sounds, on this channel; whether one plays the channel at all
local function sounds(ch, any)
  for tg = 1, synth.tg_count() do
    if channels.matches(synth.channel(tg), ch) and (any or synth.voice_count(tg) > 0) then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- The three parts

-- The arpeggio: which of count notes plays at step n (from 0)
local function place(n, count)
  if cfg.order == "Down" then return count - n % count end
  if cfg.order == "Up" or count < 3 then return n % count + 1 end
  n = n % (2 * count - 2)
  return n < count and n + 1 or 2 * count - 1 - n
end

-- The chord a note plays: its keys, and what to take from each; nil: none
local function chord(v)
  if v.keys then return v.keys, v.note end
  if hears(cfg.chord_channel, v.ch) then return chord_of[cfg.chord], 0 end
end

-- A slide: semitones from the note at a time; nil: it is over
local function slide(v, now)
  local part = (now - v.slide_from) / (cfg.time * 1000)
  if part >= 1 then return nil end
  if v.slide == "Up" then return cfg.range * (part - 1) end
  if v.slide == "Down" then return cfg.range * (1 - part) end
  return -cfg.range * part
end

-- A key let go, of those Held: it goes from the chord a little later, and stays if the others go
-- too, so that the chord dies away as the chord it was
local function thin(keys, now)
  if keys.down == 0 then return end
  for i = #keys, 1, -1 do
    local up = keys.up[keys[i]]
    if up and now - up > Together then
      keys.up[keys[i]] = nil
      table.remove(keys, i)
    end
  end
end

local function let_go(ch, note)
  midi.note_off(ch, note)
  if held[ch].note == note then held[ch].note = nil end
end

-- The pitch of a note in the frame it is in; done with it, it is followed no more
local function move(v, now)
  local keys, semitones, frame, busy = 0, 0, v.frame, false
  local length = v.shape and #v.shape or 0
  if v.keys then thin(v.keys, now) end
  local list, base = chord(v)
  if frame < length then
    keys, busy = v.shape[frame + 1], true
  elseif list and #list > 0 then
    keys = list[place(math.floor((frame - length) / cfg.step), #list)] - base
    -- (let go, it goes on as the sound dies away, or a pedal holds it)
    busy = frame % 16 ~= 0 or sounds(v.ch)
  end
  if v.slide then
    local s = slide(v, now)
    if s then
      semitones, busy = s, true
    elseif v.slide == "Fall" then       -- (it dies away where it is)
      set_pitch(v, keys, -cfg.range)
      v.on = false
      return let_go(v.ch, v.note)
    else v.slide = nil end
  end
  set_pitch(v, keys, semitones)
  if not v.down and not busy then v.on = false end
end

hooks.on("tick", function()
  local now = sched.now()               -- (not the hook's own time: that clock began before Lua's did)
  for i = 1, Most do
    local v = voices[i]
    if v.on then
      local frame = math.floor((now - v.start) * cfg.frames / 1e6)
      if frame ~= v.frame then
        v.frame = frame
        move(v, now)
      end
    end
  end
end)

---------------------------------------------------------------------------
-- Notes that begin and end

local function find(ch, note)
  for i = 1, Most do
    local v = voices[i]
    if v.on and v.ch == ch and v.note == note then return v end
  end
end

-- One for a new note: free, else the oldest let go, else the oldest
local function take()
  local best
  for i = 1, Most do
    local v = voices[i]
    if not v.on then return v end
    if not best or best.down and not v.down or best.down == v.down and v.start < best.start then best = v end
  end
  set_pitch(best, 0, 0)
  return best
end

-- A note has just been struck: it has no pitch of its own yet
local function begin(ch, note, velocity, keys)
  if not sounds(ch, true) then return end       -- (no TG plays it: a pad that is a button, say)
  local now = sched.now()
  look(now)
  local v = find(ch, note) or take()
  v.on, v.ch, v.note, v.down, v.keys = true, ch, note, true, keys
  v.start, v.frame, v.keys_off, v.semitones = now, 0, 0, 0
  v.shape, v.slide = nil, nil
  if hears(cfg.shape_channel, ch) then
    local hard = cfg.accent ~= "Off" and velocity >= cfg.accent_from
    v.shape = shape_of[hard and cfg.accent or cfg.shape]
  end
  if hears(cfg.slide_channel, ch) then
    v.slide = armed or cfg.each_note ~= "Off" and cfg.each_note or nil
    v.slide_from, armed = now, nil
  end
  move(v, now)
end

local function ended(ch, note)
  local v = find(ch, note)
  if v then v.down = false end
end

-- Notes that play as they are: seen once the other scripts, and the TGs, have had them
hooks.on("midi.after", function(_, data, n)
  if n < 3 then return end
  local kind, ch = bit.rshift(data[0], 4), bit.band(data[0], 15) + 1
  if kind == 9 and data[2] > 0 then begin(ch, data[1], data[2])
  elseif kind == 8 or kind == 9 then ended(ch, data[1]) end
end)

-- Chord at Held: the first key is struck, and the others only join it. (Order: after the scripts
-- that change the notes. A key's note is in m.data: as they left it)
hooks.on("midi.note_on", function(ch, _, _, m)
  if cfg.chord ~= "Held" or not hears(cfg.chord_channel, ch) then return end
  local keys, note, velocity = held[ch], m.data[1], m.data[2]
  if keys.down == 0 then                -- a new chord: what the last one had goes
    for i = #keys, 1, -1 do
      keys.up[keys[i]] = nil
      keys[i] = nil
    end
    for i = 1, Most do
      if voices[i].on and voices[i].keys == keys then
        voices[i].on = false            -- (its sound dies away where its pitch is)
      end
    end
  end
  local at = 1
  while keys[at] and keys[at] < note do at = at + 1 end
  if keys[at] ~= note then
    table.insert(keys, at, note)
    keys.down = keys.down + 1
  elseif keys.up[note] then             -- (let go a moment ago)
    keys.up[note] = nil
    keys.down = keys.down + 1
  end
  if not keys.note then
    keys.note = note
    midi.note_on(ch, note, velocity)
    begin(ch, note, velocity, keys)
  end
  return true
end, { order = 10 })

hooks.on("midi.note_off", function(ch, _, _, m)
  local keys, note = held[ch], m.data[1]
  local ours = false
  for i = 1, #keys do ours = ours or keys[i] == note and not keys.up[note] end
  if not ours then return end           -- (struck before Held was on: it ends as usual)
  keys.up[note] = sched.now()
  keys.down = keys.down - 1
  local struck = keys.note == note
  if keys.down == 0 and keys.note then
    ended(ch, keys.note)
    let_go(ch, keys.note)
  end
  return struck                         -- (the others may have been down since before Held: to the TGs)
end, { order = 10 })

-- All of a channel's notes (nil: every one's) left as they were struck, and those of Held let go
local function stop(which)
  for i = 1, Most do
    local v = voices[i]
    if v.on and (not which or v.ch == which) then
      set_pitch(v, 0, 0)
      v.on = false
    end
  end
  for ch = which or 1, which or 16 do
    local keys = held[ch]
    if keys.note then let_go(ch, keys.note) end
    for i = #keys, 1, -1 do
      keys.up[keys[i]] = nil
      keys[i] = nil
    end
    keys.down = 0
  end
  armed = nil
end

hooks.on("midi.panic", function(ch) stop(ch) end)

local was = cfg.chord
function loaded()                       -- a performance is
  stop()
  was, looked = cfg.chord, -math.huge
end
function changed(key)                   -- a setting is, in the menu or by a CC
  if key == "chord_channel" or key == "chord" and (was == "Held" or cfg.chord == "Held") then stop() end
  was = cfg.chord
end

---------------------------------------------------------------------------
-- The slides' actions, and the menu

local function start_slide(kind)
  local now, any = sched.now(), false
  for i = 1, Most do
    local v = voices[i]
    if v.on and v.down and hears(cfg.slide_channel, v.ch) then
      v.slide, v.slide_from, any = kind, now, true
      move(v, now)
    end
  end
  if any then armed = nil elseif kind ~= "Fall" then armed = kind end
  return any or kind ~= "Fall"          -- (false: there was nothing to do)
end
local function slide_up() return start_slide("Up") end
local function slide_down() return start_slide("Down") end
local function slide_fall() return start_slide("Fall") end
actions.register("slide_up", slide_up)
actions.register("slide_down", slide_down)
actions.register("slide_fall", slide_fall)

local function slide_item(name, kind, run)
  return menu.command_item { name = name, run = run, live = true,
    format = function() return armed == kind and "The next note" or "Select: slide" end }
end

hooks.on("menu.build", function(menus)
  local function items(...)
    local list = {}
    for i, key in ipairs { ... } do list[i] = menu.setting_item(cfg, key) end
    return list
  end
  local slides = items("each_note", "range", "time", "slide_channel")
  table.insert(slides, 1, slide_item("Up To", "Up", slide_up))
  table.insert(slides, 2, slide_item("Down To", "Down", slide_down))
  table.insert(slides, 3, slide_item("Fall", "Fall", slide_fall))
  menu.add(menus.main, menu.submenu_item("Chiptune", {
    menu.submenu_item("Arpeggio", items("chord", "order", "step", "chord_channel")),
    menu.submenu_item("Ornaments", items("shape", "accent", "accent_from", "shape_channel")),
    menu.submenu_item("Slides", slides),
    menu.setting_item(cfg, "frames"),
  }))
end)

return { unload = function() stop() end }
