-- cues.lua: phrases launched from a tablet over OSC, each on the next bar of the stage clock
-- (MIDI > Time Sig says how long a bar is).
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
local osc = require "osc"
local sched = require "sched"
local sequence = require "sequence"
local targets = require "targets"
local tempo = require "tempo"

-- With a MIDI clock whose Start we have not seen (MiniDexed was started later), nobody knows where
-- the bar is. true: no cue then, and the tablet is told to press Start; false: launched all the same
local NeedStart = true

local XY = { "tg1.cutoff", "tg1.resonance" }    -- any names that MIDI learn has (targets.lua)

-- A cue: its channel and notes, { beat (0: its first), note, how long (beats) [, velocity] }; or a MIDI file:
--   drop = { file = "SD:/songs/drop.mid" },
-- With loop = true it goes round, in whole bars, until another cue or a stop
local Cues = {
  bass = { channel = 1, notes = {
    { 0, 36, 0.5 }, { 0.75, 36, 0.25 }, { 1.5, 39, 0.5 }, { 2, 36, 0.5 }, { 3, 34, 0.5 }, { 3.5, 31, 0.5 },
  } },
  chords = { channel = 1, notes = {
    { 0, 60, 3, 90 }, { 0, 63, 3, 80 }, { 0, 67, 3, 80 }, { 4, 58, 3, 90 }, { 4, 62, 3, 80 }, { 4, 65, 3, 80 },
  } },
}

local tablet                    -- the last message from it: where the answers go
local phrases = {}              -- [a cue's name] = its sequence
local waiting, playing          -- { name, seq }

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
-- The phrases

for name, cue in pairs(Cues) do
  if cue.file then
    local seq, why = sequence.load(cue.file)
    if not seq then print(("cues: %s: %s"):format(name, why)) end
    phrases[name] = seq
  else
    local seq = sequence.new()
    for _, n in ipairs(cue.notes) do assert(seq:add(n[1], "note", cue.channel, n[2], n[4] or 100, n[3])) end
    phrases[name] = seq
  end
end

-- Has the one that waits begun, or the one that plays ended?
local function look()
  local news = false
  if waiting and waiting.seq:state() ~= "waiting" then playing, waiting, news = waiting, nil, true end
  if playing and playing.seq:state() == "stopped" then playing, news = nil, true end
  if news then tell_cues() end
end

local function cancel()
  look()                                -- (one that has begun this moment is not waiting)
  if waiting then waiting.seq:stop() end
  waiting = nil
end

local function stop()
  if playing then playing.seq:stop() end        -- (its own notes end, and no others)
  playing = nil
end

local function go(name)
  if bar_unknown() then return tell_cues() end
  local seq = phrases[name]:twin()      -- (a twin: the cue that plays can be the next one too)
  if not seq then return tell_cues() end        -- (a long file, not read yet)
  cancel()
  seq:play { at = "bar", loop = Cues[name].loop, replace = playing and playing.seq }
  waiting = { name = name, seq = seq }
  tell_cues()
end

sched.every(20, look)

---------------------------------------------------------------------------
-- The tablet

-- A button's press: a 1, true or nothing at all. Its release is a 0
local function button(address, fn)
  osc.map[address] = function(args, msg)
    tablet = msg
    if args.n == 0 or (args[1] ~= 0 and args[1] ~= false) then fn() end
  end
end

for name in pairs(phrases) do button("/cue/go/" .. name, function() go(name) end) end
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
-- The clock (the phrases follow it by themselves)

hooks.on("tempo.start", function() cancel() stop() tell_cues() end)
for _, point in ipairs { "tempo.stop", "tempo.continue", "tempo.clock" } do hooks.on(point, tell_cues) end
