-- chiptune.lua: what the tunes of old home computers did to a note, in six parts, each of use alone:
--
--   Arpeggio   a chord on ONE voice: its pitch jumps through the keys held, 50 times a second.
--              Or each key plays a chord of its own (Major, Minor...), with one finger
--   Ornaments  a few quick jumps as a note begins, before it settles: "kabloop". One for every
--              note, and another for those struck hard
--   Slides     up to a note, down to it, or a fall off it, when you say so: the actions
--              slide_up, slide_down and slide_fall
--   Vibrato    a note begins straight, and wobbles once it has lasted a while
--   Stutter    a note's volume chopped, in a pattern of frames
--   Echo       a note comes again after it is let go, once or twice, softer each time
--
-- The tables Chords, Shapes and Patterns below are yours to add to: a new line is in the menu at once.
--
-- Menu: Chiptune (at the end of the main menu)
--   Arpeggio   Chord     Off, Held (the keys held are the chord), or a chord for each key
--              Order     Up, Down or Up/Down
--              Step      how many frames each note of it lasts
--              Octaves   the chord, and again an octave up, or two: 1 to 3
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
--   Vibrato    Depth     how far up and down, in cents (0: off)
--              Delay     how long the note is straight first, in ms: from the end of its ornament
--                        or of a slide
--              Speed     how many times a second
--              Channel
--   Stutter    Pattern   Off, or one of Patterns
--              Channel
--   Echo       Repeats   Off, 1 or 2
--              Time      how long after the note, in ms
--              Level     how loud each is, as a % of the one before
--              Channel
--   Frames     how many times a second the pitch and the volume move. A tune moved it once for each picture
--              on the television: 50 times in Europe, 60 in America
--
-- slide_up and slide_down act on the notes held; with none held, on the next one. slide_fall
-- lets the notes held go at the bottom. In minidexed.lua, for a button or a foot switch:
--   controls.buttons = { { pin = 16, click = "slide_up", long_press = "slide_fall" } }
--   midi.cc[80] = "action:slide_fall"          (a CC on the channel controls.midi_channel)
-- and for a knob: midi.cc[20] = "script.chiptune.range"
--
-- How it works: but for an echo, no note is struck again. Each note that sounds has a pitch and a
-- gain of its own (expression.note_pitch, note_gain), over the key's, and only those move: so the wheel, its range and the
-- TG's tuning go on as ever, and a new note begins with none. A jump is counted in keys of the
-- TG's tuning (in a scale that has not 12 notes, 12 keys are not an octave).
-- It suits sounds that are there at once and stay: a slow attack hides an ornament.
--
-- An echo is a new note of the same key, so it waits until the key is up: of a long note it is the
-- last of it (as long as Time), of a short one all. A key struck again ends its echoes. An echo of
-- an arpeggio is an arpeggio, but it has no ornament, slide, vibrato, stutter or echo of its own.
-- What still sounds of the first note goes softer with it. On a sound that is Mono, an echo takes
-- the voice from the note you play next.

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

-- The stutters: how loud each frame is, 0 to 1, round and round
local Patterns = {
  { "Half", { 1, 1, 0, 0 } },
  { "Fast", { 1, 0 } },
  { "Slow", { 1, 1, 1, 1, 0, 0, 0, 0 } },
  { "Gallop", { 1, 1, 1, 1, 0, 0, 1, 0 } },
  { "Pluck", { 1, 0.7, 0.5, 0.35, 0.25, 0.15, 0.1, 0 } },
  { "Tremolo", { 1, 0.8, 0.6, 0.4, 0.6, 0.8 } },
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
local PatternNames, pattern_of = names({ "Off" }, Patterns)

local function channel_name(v) return v == 0 and "All" or tostring(v) end
local function ms(v) return v .. " ms" end
local function channel_row(name)
  return { name, "number", 0, min = 0, max = 16, label = "Channel", format = channel_name }
end

local loaded, changed           -- (below)
local cfg = performance.script_settings("chiptune", {
  { "chord", "choice", "Held", choices = ChordNames },
  { "order", "choice", "Up", choices = { "Up", "Down", "Up/Down" } },
  { "step", "number", 1, min = 1, max = 12 },
  { "octaves", "number", 1, min = 1, max = 3 },
  channel_row("chord_channel"),
  { "shape", "choice", "Off", choices = ShapeNames },
  { "accent", "choice", "Kabloop", choices = ShapeNames },
  { "accent_from", "number", 100, min = 1, max = 127, label = "From" },
  channel_row("shape_channel"),
  { "each_note", "choice", "Off", choices = { "Off", "Up", "Down" } },
  { "range", "number", 12, min = 1, max = 36 },
  { "time", "number", 200, min = 20, max = 2000, step = 10, format = ms },
  channel_row("slide_channel"),
  { "vibrato", "number", 0, min = 0, max = 200, step = 5, label = "Depth",
    format = function(v) return v == 0 and "Off" or require("kinds").with_unit(tostring(v), "ct") end },
  { "vibrato_delay", "number", 300, min = 0, max = 3000, step = 20, label = "Delay", format = ms },
  { "vibrato_speed", "number", 6, min = 1, max = 12, label = "Speed", format = function(v) return v .. " Hz" end },
  channel_row("vibrato_channel"),
  { "stutter", "choice", "Off", choices = PatternNames, label = "Pattern" },
  channel_row("stutter_channel"),
  { "echo", "number", 0, min = 0, max = 2, label = "Repeats", format = function(v) return v == 0 and "Off" or tostring(v) end },
  { "echo_time", "number", 160, min = 20, max = 1000, step = 10, label = "Time", format = ms },
  { "echo_level", "number", 50, min = 10, max = 90, step = 5, label = "Level", format = function(v) return v .. "%" end },
  channel_row("echo_channel"),
  { "frames", "number", 50, min = 10, max = 200 },
}, function() loaded() end, function(_, key) changed(key) end)

local function hears(setting, ch) return setting == 0 or setting == ch end

-- The notes whose pitch or volume moves, or may: as many tables as there will ever be (none is made as you play)
local voices = {}
for i = 1, Most do
  voices[i] = {
    on = false,                 -- in use
    ch = 1, note = 0, velocity = 0, down = false,
    echo = false, level = 1,    -- an echo, and how loud
    start = 0, frame = 0,       -- when it began (us), and the frame it is in, from 0
    shape = nil,                -- its ornament, a list of Shapes
    keys = nil,                 -- the keys held that it plays in turn: held[ch]
    slide = nil,                -- "Up", "Down" or "Fall", from
    slide_from = 0,             -- this time (us)
    straight = 0,               -- when its ornament or its slide was last on: vibrato counts from it
    gain = 1,                   -- as set
    keys_off = 0, semitones = 0,        -- where its pitch is: keys, and semitones, from the note
  }
end

-- The echoes to come and those that sound, one for all the repeats of a note
local echoes = {}
for i = 1, Most do
  echoes[i] = {
    left = 0,                   -- repeats (0: not in use)
    sounding = false, begins = 0, ends = 0,     -- the one that is next, or sounds (us)
    gap = 0,                    -- from each to the next (us)
    ch = 1, note = 0, velocity = 0, level = 1, ratio = 1,
    held = false, keys = {},    -- the chord, if it is one of Held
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

local function set_gain(v, gain)
  if gain == v.gain then return end
  v.gain = gain
  for tg = 1, synth.tg_count() do
    if channels.matches(synth.channel(tg), v.ch) then expression.note_gain(tg, v.note, gain) end
  end
end

-- A note is followed no more: as loud as it was, whatever the stutter was at
local function forget(v)
  set_gain(v, v.level)
  v.on = false
end

-- Whether a TG has a note that sounds, on this channel; whether one plays the channel at all
local function sounds(ch, any)
  for tg = 1, synth.tg_count() do
    if channels.matches(synth.channel(tg), ch) and (any or synth.voice_count(tg) > 0) then return true end
  end
  return false
end

---------------------------------------------------------------------------
-- What moves it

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

-- The vibrato, t us after it begins: semitones, a triangle
local function vibrato(t)
  local x = t * cfg.vibrato_speed / 1e6 % 1
  return cfg.vibrato / 100 * (x < 0.25 and 4 * x or x < 0.75 and 2 - 4 * x or 4 * x - 4)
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

-- The pitch and volume of a note in the frame it is in; done with it, it is followed no more
local function move(v, now)
  local keys, semitones, gain, frame = 0, 0, v.level, v.frame
  local busy, round = false, false      -- (it has more to do; it goes round for as long as it sounds)
  local length = v.shape and #v.shape or 0
  if v.keys and not v.echo then thin(v.keys, now) end
  local list, base = chord(v)
  if frame < length then
    keys, busy, v.straight = v.shape[frame + 1], true, now
  elseif list and #list > 0 then
    local at = place(math.floor((frame - length) / cfg.step), #list * cfg.octaves) - 1
    keys = list[at % #list + 1] - base + 12 * math.floor(at / #list)
    round = true
  end
  if v.slide then
    local s = slide(v, now)
    if s then
      semitones, busy, v.straight = s, true, now
    elseif v.slide == "Fall" then       -- (it dies away where it is)
      set_pitch(v, keys, -cfg.range)
      forget(v)
      return let_go(v.ch, v.note)
    else v.slide = nil end
  end
  if cfg.vibrato > 0 and not v.echo and hears(cfg.vibrato_channel, v.ch) then
    local t = now - v.straight - cfg.vibrato_delay * 1000
    if t > 0 then semitones = semitones + vibrato(t) end
    round = true
  end
  local pattern = pattern_of[cfg.stutter]
  if pattern and not v.echo and hears(cfg.stutter_channel, v.ch) then
    gain, round = gain * pattern[frame % #pattern + 1], true
  end
  set_pitch(v, keys, semitones)
  set_gain(v, gain)
  -- (let go, it goes round as the sound dies away, or a pedal holds it)
  if not v.down and not busy and not (round and (frame % 16 ~= 0 or sounds(v.ch))) then forget(v) end
end

local run_echoes                -- (below)
hooks.on("tick", function()
  local now = sched.now()               -- (not the hook's own time: that clock began before Lua's did)
  run_echoes(now)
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
  forget(best)
  return best
end

-- Follows a note as it is struck: it has no pitch or gain of its own yet
local function follow(ch, note, velocity, keys, now)
  look(now)
  local v = find(ch, note) or take()
  v.on, v.ch, v.note, v.velocity, v.down, v.keys = true, ch, note, velocity, true, keys
  v.start, v.frame, v.straight = now, 0, now
  v.keys_off, v.semitones, v.gain = 0, 0, 1
  v.echo, v.level, v.shape, v.slide = false, 1, nil, nil
  return v
end

-- A note has just been struck by a key
local function begin(ch, note, velocity, keys)
  if not sounds(ch, true) then return end       -- (no TG plays it: a pad that is a button, say)
  local now = sched.now()
  local v = follow(ch, note, velocity, keys, now)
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

local add_echo                  -- (below)
local function ended(ch, note)
  local v = find(ch, note)
  if not v or not v.down then return end
  v.down = false
  if not v.echo and v.slide ~= "Fall" then add_echo(v) end
end

---------------------------------------------------------------------------
-- The echoes: notes of the script's own, of a key that is up

-- A note let go: its echoes, each Time after the one before, and the last of it, as long as Time at
-- the most, so that none begins before the one before it has ended
function add_echo(v)
  if cfg.echo == 0 or not hears(cfg.echo_channel, v.ch) then return end
  for i = 1, Most do
    local e = echoes[i]
    if e.left == 0 then
      local now = sched.now()
      e.gap = cfg.echo_time * 1000
      e.ends = now + e.gap
      e.begins = e.ends - math.max(10000, math.min(now - v.start, e.gap))
      e.left, e.sounding = cfg.echo, false
      e.ch, e.note, e.velocity = v.ch, v.note, v.velocity
      e.ratio = cfg.echo_level / 100
      e.level = e.ratio
      e.held = v.keys ~= nil
      for k = 1, math.max(#e.keys, v.keys and #v.keys or 0) do e.keys[k] = v.keys and v.keys[k] or nil end
      return
    end
  end
end

local function end_echo(e)
  if not e.sounding then return end
  e.sounding = false
  ended(e.ch, e.note)
  midi.note_off(e.ch, e.note)
end

function run_echoes(now)
  for i = 1, Most do
    local e = echoes[i]
    if e.sounding and now >= e.ends then
      end_echo(e)
      e.left, e.level = e.left - 1, e.level * e.ratio
      e.begins, e.ends = e.begins + e.gap, e.ends + e.gap
    end
    if e.left > 0 and not e.sounding and now >= e.begins then
      e.sounding = true
      midi.note_on(e.ch, e.note, e.velocity)
      local v = follow(e.ch, e.note, e.velocity, e.held and e.keys or nil, now)
      v.echo, v.level = true, e.level
      move(v, now)
    end
  end
end

-- The echoes of a channel (nil: every one's), or of one key of it, are no more
local function drop_echoes(ch, note)
  for i = 1, Most do
    local e = echoes[i]
    if e.left > 0 and (not ch or e.ch == ch) and (not note or e.note == note) then
      end_echo(e)
      e.left = 0
    end
  end
end

---------------------------------------------------------------------------
-- What is played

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
  drop_echoes(ch, m.data[1])            -- (before the key is struck: the note off would end that one)
  if cfg.chord ~= "Held" or not hears(cfg.chord_channel, ch) then return end
  local keys, note, velocity = held[ch], m.data[1], m.data[2]
  if keys.down == 0 then                -- a new chord: what the last one had goes
    for i = #keys, 1, -1 do
      keys.up[keys[i]] = nil
      keys[i] = nil
    end
    for i = 1, Most do
      if voices[i].on and voices[i].keys == keys then
        forget(voices[i])               -- (its sound dies away where its pitch is)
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
  drop_echoes(which)
  for i = 1, Most do
    local v = voices[i]
    if v.on and (not which or v.ch == which) then
      set_pitch(v, 0, 0)
      forget(v)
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
  if key == "echo" or key == "echo_channel" then drop_echoes() end
end

---------------------------------------------------------------------------
-- The slides' actions, and the menu

local function start_slide(kind)
  local now, any = sched.now(), false
  for i = 1, Most do
    local v = voices[i]
    if v.on and v.down and not v.echo and hears(cfg.slide_channel, v.ch) then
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
    format = function() return armed == kind and "The next note" or "Press: slide" end }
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
    menu.submenu_item("Arpeggio", items("chord", "order", "step", "octaves", "chord_channel")),
    menu.submenu_item("Ornaments", items("shape", "accent", "accent_from", "shape_channel")),
    menu.submenu_item("Slides", slides),
    menu.submenu_item("Vibrato", items("vibrato", "vibrato_delay", "vibrato_speed", "vibrato_channel")),
    menu.submenu_item("Stutter", items("stutter", "stutter_channel")),
    menu.submenu_item("Echo", items("echo", "echo_time", "echo_level", "echo_channel")),
    menu.setting_item(cfg, "frames"),
  }))
end)

return { unload = function() stop() end }
