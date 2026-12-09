-- main.lua: MiniDexed's Lua main program.
--
-- The kernel calls main.start() once the synthesizer is running, then
-- main.tick() on every pass of its main loop (core 0). tick() must return
-- quickly: the main loop also polls the USB devices and refreshes the UI.

local events = require "events"
local console = require "console"
local midi = require "midi"
local config = require "config"

local M = {}

function M.start()
	midi.start(config.current)
	console.start()
	print("Lua main started")
end

function M.tick()
	events.drain()
	console.poll()
end

return M
