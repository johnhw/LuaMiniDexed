-- main.lua: MiniDexed's Lua main program.
--
-- The kernel calls main.start() once the synthesizer is running, then
-- main.tick() on every pass of its main loop (core 0). tick() must return
-- quickly: the main loop also polls the USB devices and refreshes the UI.

local events = require "events"
local console = require "console"
local midi = require "midi"
local ui = require "ui"
local menu = require "menu"
local performance = require "performance"
local config = require "config"

local M = {}

function M.start()
	midi.start(config.current)
	ui.start(config.current)
	menu.start(config.current)
	if config.current and config.current.LuaPerformance then
		menu.enable(true)	-- the C++ menus would show stale state
	end
	performance.start(config.current)
	console.start()
	print("Lua main started")
end

-- Main loop timing, in microseconds: the longest gap between two ticks
-- (time spent outside Lua) and the longest tick
local native = require "native"
M.loop = { ticks = 0, max_gap = 0, max_tick = 0, gaps_over_5ms = 0 }
local loop = M.loop
local last_end = 0

function M.reset_loop()
	loop.ticks, loop.max_gap, loop.max_tick, loop.gaps_over_5ms = 0, 0, 0, 0
end

function M.tick()
	local t0 = tonumber(native.md_clock_us())
	if last_end > 0 then
		local gap = t0 - last_end
		if gap > loop.max_gap then loop.max_gap = gap end
		if gap > 5000 then loop.gaps_over_5ms = loop.gaps_over_5ms + 1 end
	end
	events.drain()
	performance.tick()
	ui.tick()
	-- While a performance is loaded or saved (in steps), the menus do not
	-- redraw and the console waits: C++ did it all in one main-loop pass
	if not performance.busy() then
		menu.tick()
		console.poll()
	end
	last_end = tonumber(native.md_clock_us())
	loop.ticks = loop.ticks + 1
	local d = last_end - t0
	if d > loop.max_tick then loop.max_tick = d end
end

return M
