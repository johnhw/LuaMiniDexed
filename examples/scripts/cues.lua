-- cues.lua: phrases launched from a tablet over OSC, each on the next bar of the stage clock.
--
-- Copy it, put your own phrases in Cues, and keep the copy in SD:/lua/scripts/: it is then loaded at
-- each start. network.osc = true turns OSC on. A TouchOSC layout to go with it: docs/tablet_stage.md.
--
-- What the tablet sends:
--   /cue/go/NAME 1      the cue NAME waits for the next bar, in the place of one that waits already. The
--                       button's release (0) does nothing
--   /cue/cancel 1       the cue that waits is forgotten; the one that plays goes on
--   /cue/stop 1         both: the phrase ends now, with its notes. Nobody else's notes are touched
--   /cue/xy X Y         an XY pad (0 to 1 each): two settings at once, those in XY
--   /cue/state          asks for all of what follows
-- What it is told, as it changes, at the tablet that spoke last:
--   /cue/playing NAME   the cue that sounds, from the moment it starts ("-": none)
--   /cue/waiting NAME   the cue that waits for its bar
--   /cue/clock TEXT     whose clock is followed, and the tempo; or what is wrong with it
--   /cue/xy X Y         where the two settings are (only when asked)
--
-- Start on the sequencer clears both cues: the beat goes back to 0, and an old one would come round
-- again. Stop holds them, and Continue goes on.

local hooks = require "hooks"
local midi = require "midi"
local osc = require "osc"
local targets = require "targets"
local tempo = require "tempo"

local Bar = 4                   -- beats
-- With a MIDI clock whose Start we have not seen (MiniDexed was started later), nobody knows where
-- the bar is. true: no cue then, and the tablet is told to press Start; false: launched all the same
local NeedStart = true

local XY = { "tg1.cutoff", "tg1.resonance" }    -- any names that MIDI learn has (targets.lua)

-- A cue's notes: { beat (0: its first), note, how long (beats) [, velocity] }
local Cues = {
  bass = { channel = 1, notes = {
    { 0, 36, 0.5 }, { 0.75, 36, 0.25 }, { 1.5, 39, 0.5 }, { 2, 36, 0.5 }, { 3, 34, 0.5 }, { 3.5, 31, 0.5 },
  } },
  chords = { channel = 1, notes = {
    { 0, 60, 3, 90 }, { 0, 63, 3, 80 }, { 0, 67, 3, 80 }, { 4, 58, 3, 90 }, { 4, 62, 3, 80 }, { 4, 65, 3, 80 },
  } },
}

local tablet                    -- the last message from it: where the answers go
local waiting, playing          -- a cue's { name, task }; playing has its events, and the next one's place too

local function tell(address, ...)
  if tablet then osc.reply(tablet, address, ...) end
end

-- A clock that drives the beat, and no Start or Continue from it yet
local function bar_unknown()
  return NeedStart and tempo.source() == "midi" and tempo.moving() and not tempo.running()
end

local function clock_text()
  local device, coming = tempo.follows()
  if device and not coming then return "LOST: " .. device end
  if bar_unknown() then return device .. ": press Start" end
  return ("%s %.0f%s"):format(device or "internal", tempo.bpm(), tempo.moving() and "" or " (stopped)")
end

local function tell_cues()
  tell("/cue/playing", playing and playing.name or "-")
  tell("/cue/waiting", waiting and waiting.name or "-")
  tell("/cue/clock", clock_text())
end

---------------------------------------------------------------------------
-- The phrase

-- A cue's notes as events in order: { beat, note, velocity (0: its end) }
local function events_of(cue)
  local events = {}
  for _, n in ipairs(cue.notes) do
    events[#events + 1] = { n[1], n[2], n[4] or 100 }
    events[#events + 1] = { n[1] + n[3], n[2], 0 }
  end
  table.sort(events, function(a, b)
    if a[1] ~= b[1] then return a[1] < b[1] end
    return a[3] < b[3]          -- (an end first: the same note may begin there)
  end)
  return events
end

local function cancel()
  if waiting then waiting.task:cancel() end
  waiting = nil
end

local function stop()
  if playing and playing.task then playing.task:cancel() end
  playing = nil
  midi.release_own()            -- (this script's notes, and no others)
end

-- What is due now, and then again when the next is
local function step()
  local cue = playing
  local now = tempo.beat()
  while true do
    local e = cue.events[cue.next]
    if not e then
      playing = nil
      return tell_cues()
    end
    local due = cue.start + e[1]
    if due > now + 1e-6 then
      cue.task = tempo.at(due, step)
      return
    end
    if e[3] == 0 then
      midi.note_off(cue.channel, e[2])
    elseif now - due < 0.5 then         -- (else the sequencer jumped past it)
      midi.note_on(cue.channel, e[2], e[3])
    end
    cue.next = cue.next + 1
  end
end

local function begin(beat, name)
  stop()
  waiting = nil
  playing = { name = name, channel = Cues[name].channel, events = events_of(Cues[name]), start = beat, next = 1 }
  step()
  tell_cues()
end

local function go(name)
  if bar_unknown() then return tell_cues() end
  cancel()
  local bar = math.ceil(tempo.beat() / Bar - 1e-6) * Bar
  waiting = { name = name, task = tempo.at(bar, begin, name) }
  tell_cues()
end

---------------------------------------------------------------------------
-- The tablet

-- A button's press: a 1, true or nothing at all. Its release is a 0
local function button(address, fn)
  osc.map[address] = function(args, msg)
    tablet = msg
    if args.n == 0 or (args[1] ~= 0 and args[1] ~= false) then fn() end
  end
end

for name in pairs(Cues) do button("/cue/go/" .. name, function() go(name) end) end
button("/cue/cancel", function() cancel() tell_cues() end)
button("/cue/stop", function() cancel() stop() tell_cues() end)

for _, path in ipairs(XY) do assert(targets.find(path)) end      -- (a name spelt wrong: said as the script loads)
osc.map["/cue/xy"] = function(args, msg)
  tablet = msg
  for i, path in ipairs(XY) do osc.run("/param/" .. path .. "/norm", osc.float(tonumber(args[i]) or 0)) end
end

-- Where a setting is, 0 to 1 over its range
local function place(path)
  local t = targets.find(path)
  return osc.float(t and targets.to_unit(t, t.get(t.tg)) or 0)
end

button("/cue/state", function()
  tell_cues()
  tell("/cue/xy", place(XY[1]), place(XY[2]))
end)

---------------------------------------------------------------------------
-- The clock

hooks.on("tempo.start", function() cancel() stop() tell_cues() end)
hooks.on("tempo.continue", tell_cues)
hooks.on("tempo.stop", function() midi.release_own() tell_cues() end)     -- (the beat stands: a note's end would not come)
hooks.on("tempo.clock", function()
  if not tempo.moving() then midi.release_own() end
  tell_cues()
end)
hooks.on("midi.panic", function(ch)
  if playing and (ch == nil or ch == playing.channel) then stop() tell_cues() end
end)

return { unload = stop }
