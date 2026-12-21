-- demo.lua: the demo mode (setting debug.demo): a slow C major scale,
-- played until the first note on arrives. What it plays is the module's
-- constants (M.Scale, M.Channel, M.Step, ...: the modules setting may set
-- them, e.g. modules = { demo = { Channel = 2, Step = 250 } }).
--
--   demo.start([channel], [step])   channel 1..16 (M.Channel), step: ms a
--                                   note lasts (M.Step)
--   demo.stop()
--   demo.running()
--
-- The notes come in through midi.input, from the device M.Device, as if
-- received on the channel: the MIDI hooks see them (the screen's MIDI log,
-- a script's filter), then they play in whatever the TGs on that channel
-- have (the start-up performance at boot). A midi.in hook that runs before
-- any other stops the demo at the first note on from any other device (the
-- note itself plays as usual); a panic stops it too. As MIDI coming in,
-- the demo keeps a blanked screen shown (screenui.lua).

local bit = require "bit"
local midi = require "midi"
local sched = require "sched"
local hooks = require "hooks"
local performance = require "performance"
local log = require("util").logger("demo")

local M = {}

M.Scale = { 60, 62, 64, 65, 67, 69, 71, 72, 71, 69, 67, 65, 64, 62 }
M.Channel = 1                   -- as if received on it
M.Step = 500                    -- ms a note lasts
M.Velocity = 100
M.Gate = 0.8                    -- the part of a step a note sounds
M.Device = "demo"               -- the device its notes come in from (midi.input)

local NoteOn, NoteOff = 0x90, 0x80
local task, gate                -- the sched tasks
local channel, note, index = 0, nil, 0

local function note_off()
  if note then
    midi.input(M.Device, NoteOff + channel, note, 0)
    note = nil
  end
end

local function step(ms)
  note_off()
  if performance.busy() then return end -- the performance is loading
  index = index % #M.Scale + 1
  note = M.Scale[index]
  midi.input(M.Device, NoteOn + channel, note, M.Velocity)
  gate = sched.after(ms * M.Gate, note_off)
end

local function note_in(device, data, n)
  if device ~= M.Device and n >= 3 and bit.band(data[0], 0xF0) == NoteOn and data[2] > 0 then
    log("a note on arrived: stopped")
    M.stop()
  end
  return false                  -- the message is handled as usual
end

function M.running()
  return task ~= nil
end

function M.stop()
  if task then task:cancel() end
  if gate then gate:cancel() end
  task, gate = nil, nil
  note_off()
  hooks.off("midi.in", "demo", false)
  hooks.off("midi.panic", "demo", false)
end

function M.start(ch, ms)
  M.stop()
  ch, ms = ch or M.Channel, ms or M.Step
  if ch < 1 or ch > 16 or ms <= 0 then
    return nil, "demo: channel 1..16 and a step above 0 ms"
  end
  channel, index = ch - 1, 0
  -- (MiniDexed's, even if a script starts it: its unloading leaves them)
  local opts = { name = "demo", order = -math.huge, owner = false }
  hooks.on("midi.in", note_in, opts)
  hooks.on("midi.panic", function() M.stop() end, opts)
  task = sched.every(ms, step, ms)
  task.owner = nil
  log("a C major scale on channel %d until a note on arrives", ch)
  return true
end

return M
