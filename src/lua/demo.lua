-- demo.lua: the demo mode (setting debug.demo): a slow C major scale,
-- played until the first note on arrives.
--
--   demo.start([channel], [step])   channel 1..16 (default 1), step: ms a
--                                   note lasts (default 500)
--   demo.stop()
--   demo.running()
--
-- The notes go through midi.play: the built-in handling, as if they came
-- in on the channel, without the hooks. So they play in whatever the TGs
-- on that channel have (the start-up performance at boot). A midi.in hook
-- that runs before any other stops the demo at the first note on from any
-- device (the note itself plays as usual); a panic stops it too.

local bit = require "bit"
local midi = require "midi"
local sched = require "sched"
local hooks = require "hooks"
local performance = require "performance"

local M = {}

M.Scale = { 60, 62, 64, 65, 67, 69, 71, 72, 71, 69, 67, 65, 64, 62 }
M.Velocity = 100
M.Gate = 0.8			-- the part of a step a note sounds

local NoteOn, NoteOff = 0x90, 0x80
local task, gate		-- the sched tasks
local channel, note, index = 0, nil, 0

local function note_off()
	if note then
		midi.play(NoteOff + channel, note, 0)
		note = nil
	end
end

local function step(ms)
	note_off()
	if performance.busy() then return end	-- the performance is loading
	index = index % #M.Scale + 1
	note = M.Scale[index]
	midi.play(NoteOn + channel, note, M.Velocity)
	gate = sched.after(ms * M.Gate, note_off)
end

local function note_in(_, data, n)
	if n >= 3 and bit.band(data[0], 0xF0) == NoteOn and data[2] > 0 then
		print("demo: a note on arrived: stopped")
		M.stop()
	end
	return false			-- the message is handled as usual
end

function M.running()
	return task ~= nil
end

function M.stop()
	if task then task:cancel() end
	if gate then gate:cancel() end
	task, gate = nil, nil
	note_off()
	hooks.off("midi.in", "demo")
	hooks.off("midi.panic", "demo")
end

function M.start(ch, ms)
	M.stop()
	ch, ms = ch or 1, ms or 500
	if ch < 1 or ch > 16 or ms <= 0 then
		return nil, "demo: channel 1..16 and a step above 0 ms"
	end
	channel, index = ch - 1, 0
	local opts = { name = "demo", order = -math.huge }
	hooks.on("midi.in", note_in, opts)
	hooks.on("midi.panic", function() M.stop() end, opts)
	task = sched.every(ms, step, ms)
	print(("demo: a C major scale on channel %d until a note on arrives"):format(ch))
	return true
end

return M
