-- looper.lua: a phrase looper. Record what you play for a few bars, in
-- time with the tempo; it then plays it round and round while you play
-- over it, and you can add more (overdub).
--
-- One button does most of it (the action loop):
--   empty     -> armed     recording starts at the next bar line (a note
--                          played just before it counts as on it)
--   recording -> playing   (or it plays by itself once Bars are recorded)
--   playing   -> overdub   what you play is added to the loop
--   overdub   -> playing
--   stopped   -> playing
-- loop_stop stops it, also as it records (or plays it again), loop_clear
-- throws it away.
--
-- It records the keys you play, and plays them back through the other
-- scripts, so with autochord or arpeggio on, the loop plays chords or
-- arpeggios too, as they are set when it plays. The bar lines and the
-- tempo are tempo.lua's (MIDI menu > Tempo, or a MIDI clock).
--
-- Menu: Looper (at the end of the main menu)
--   Loop      Select: as the loop action; the line shows the state
--   Bars      the loop's length: 1, 2, 4 or 8 bars of 4 beats (from
--             the next recording)
--   Stop      Select: stop, or play again
--   Clear     Select: throw the loop away
--
-- controls.buttons = { { pin = 16, click = "loop", long_press = "loop_clear" } }
--
-- The loop is not saved. A panic (All Notes Off, System Reset) stops it.

local hooks = require "hooks"
local menu = require "menu"
local midi = require "midi"
local actions = require "actions"
local tempo = require "tempo"

local BarsChoices = { 1, 2, 4, 8 }
local BeatsABar = 4
local Early = 0.125             -- beats before the start that count as on it

local cfg = { bars = 2 }        -- index into BarsChoices

local state = "empty"           -- empty, armed, recording, playing, overdub, stopped
local start = 0                 -- the beat the loop started on
local length = 8                -- in beats
local events = {}               -- { t (beats into the loop), on, ch, note, vel, skip }, by t
local nexti = 1                 -- the next event to play
local last = nil                -- the loop position at the last pass
local held = {}                 -- [ch * 128 + note] = true: keys down while recording
local sounding = {}             -- [ch * 128 + note] = ch: notes the loop is playing

local Names = { empty = "Empty", armed = "Armed", recording = "Recording",
    playing = "Playing", overdub = "Overdub", stopped = "Stopped" }

local function show()
  menu.message("Looper", Names[state],
    state == "empty" and "" or (BarsChoices[cfg.bars] .. " bars"))
end

---------------------------------------------------------------------------
-- Playing: as keys that come in from a device "looper", so through the
-- other scripts too (not this one's hooks)

local function play(on, ch, note, vel)
  local key = ch * 128 + note
  if on then
    if sounding[key] then play(false, ch, note) end
    sounding[key] = ch
  else
    sounding[key] = nil
  end
  midi.input("looper", (on and 0x90 or 0x80) + ch - 1, note, on and vel or 0)
end

local function release()
  for key, ch in pairs(sounding) do play(false, ch, key % 128) end
  sounding = {}
end

---------------------------------------------------------------------------
-- Recording

local function position()
  return (tempo.beat() - start) % length
end

-- Adds an event at the position now, after those there already. It was
-- just played by hand: overdubbing, it is skipped this time round
local function add(on, ch, note, vel)
  local t = position()
  if state == "recording" and tempo.beat() < start then t = 0 end       -- (early)
  local i = #events + 1
  while i > 1 and events[i - 1].t > t do i = i - 1 end
  local e = { t = t, on = on, ch = ch, note = note, vel = vel }
  table.insert(events, i, e)
  if i < nexti then nexti = nexti + 1
  elseif state == "overdub" then e.skip = true end
end

-- A recording armed or under way starts at this beat instead
local function begin_at(beat)
  start, events, held, nexti = beat, {}, {}, 1
end

local function next_bar()
  return math.ceil(tempo.beat() / BeatsABar) * BeatsABar
end

local function recording()
  return state == "recording" or state == "overdub"
    or (state == "armed" and tempo.beat() >= start - Early)
end

hooks.on("midi.note_on", function(ch, note, vel, m)
  if m.device == "looper" then return end
  if state == "armed" and recording() then
    state = "recording"
    show()
  end
  if recording() then
    add(true, ch, note, vel)
    held[ch * 128 + note] = true
  end
end, { order = -100 })          -- (before the scripts that use keys up)

hooks.on("midi.note_off", function(ch, note, _, m)
  if m.device == "looper" then return end
  local key = ch * 128 + note
  if recording() and held[key] then add(false, ch, note, 0) end
  held[key] = nil
end, { order = -100 })

-- Keys still down when recording ends: let go at the loop's end
local function close()
  for key in pairs(held) do
    local ch, note = math.floor(key / 128), key % 128
    events[#events + 1] = { t = length - 1e-6, on = false, ch = ch, note = note, vel = 0 }
  end
  held = {}
end

---------------------------------------------------------------------------
-- Each pass: start recording on the bar line, end it after the bars, and
-- play the events passed since the last pass

local function fire(from, to)           -- (from, to]
  while nexti <= #events and events[nexti].t <= to do
    local e = events[nexti]
    nexti = nexti + 1
    if e.skip then e.skip = nil
    elseif e.t > from or from < 0 then play(e.on, e.ch, e.note, e.vel) end
  end
end

hooks.on("tick", function()
  if state == "empty" or state == "stopped" then return end
  local beat = tempo.beat()
  -- (the beat went back, as a DAW does with Song Position: the bar line waited for would not come)
  if (state == "armed" or state == "recording") and beat < start - BeatsABar then begin_at(next_bar()) end
  if state == "armed" then
    if beat < start then return end
    state = "recording"
    show()
  end
  if state == "recording" and beat >= start + length then
    close()
    state = "playing"
    last, nexti = -1e-9, 1              -- (from the top: the notes on the 1 too)
    show()
  end
  if state == "recording" then return end
  local pos = (beat - start) % length
  if last == nil or (pos - last) % length > 1 then      -- (the beat jumped: on from here)
    last, nexti = pos, 1
    for _, e in ipairs(events) do e.skip = nil end
    while nexti <= #events and events[nexti].t <= pos do nexti = nexti + 1 end
    return
  end
  if pos < last then                    -- round again
    fire(last, length)
    nexti = 1
    fire(-1, pos)
  else
    fire(last, pos)
  end
  last = pos
end)

-- Armed or recording, then a DAW's start: from its first beat (the beat goes back to 0)
hooks.on("tempo.start", function()
  if state == "armed" or state == "recording" then begin_at(0) end
end)

---------------------------------------------------------------------------
-- The controls

local function clear()
  release()
  events, held, nexti, last = {}, {}, 1, nil
  state = "empty"
end

local function loop()
  if state == "empty" then
    length = BarsChoices[cfg.bars] * BeatsABar
    begin_at(next_bar())
    last = nil
    state = "armed"
  elseif state == "armed" then
    state = "empty"
  elseif state == "recording" then
    close()
    state = "playing"
  elseif state == "playing" then
    state = "overdub"
  elseif state == "overdub" then
    close()
    state = "playing"
  elseif state == "stopped" then
    last = nil
    state = "playing"
  end
  show()
end

local function stop()
  if state == "armed" then
    state = "empty"
  elseif state == "playing" or state == "overdub" or state == "recording" then
    close()
    release()
    state = "stopped"
  elseif state == "stopped" then
    last = nil
    state = "playing"
  end
  show()
end

actions.register("loop", loop)
actions.register("loop_stop", stop)
actions.register("loop_clear", function() clear() show() end)

-- The transport stopped: the beat stands still, and the loop's note offs with it
hooks.on("tempo.stop", release)

hooks.on("midi.panic", function(ch)
  for key, c in pairs(sounding) do      -- (the channel's notes ended already; all: ch nil)
    if ch == nil or c == ch then sounding[key] = nil end
  end
  release()
  if state == "armed" or state == "recording" then
    clear()
  elseif state ~= "empty" then
    close()                     -- (keys down overdubbing: let go at the loop's end)
    state = "stopped"
  end
  held = {}
end)

hooks.on("menu.build", function(menus)
  table.insert(menus.main, menu.submenu_item("Looper", {
    menu.command_item { name = "Loop", run = loop, format = function() return Names[state] end },
    menu.value_item { name = "Bars", min = 1, max = #BarsChoices,
      get = function() return cfg.bars end,
      set = function(v) cfg.bars = v end,
      format = function(v) return tostring(BarsChoices[v]) end },
    menu.command_item { name = "Stop", run = stop,
      format = function() return state == "stopped" and "Select: play" or "Select: stop" end },
    menu.command_item { name = "Clear", run = clear,
      format = function() return #events .. " events" end },
  }))
end)

return { unload = release }
