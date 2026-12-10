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
local synth = require "synth"
local config = require "config"
local net = require "net"

local M = {}

-- Lua runs the synthesizer (on: the LuaSynth setting or "synth on"): it
-- holds the TG and global state (synth.lua), handles the MIDI of every
-- device, the UI and the menus, and owns the performances. C++ keeps its
-- copy of the state up to date meanwhile, so off hands all of it back.
function M.own(on)
	if on then
		synth.enable(true)	-- first: takes C++'s state over
		midi.route("*", true)
		midi.parse("*", true)
		menu.enable(true)	-- the UI too
		performance.enable(true)
	else
		performance.enable(false)
		ui.enable(false)	-- the menus too
		midi.route("*", false)
		midi.parse("*", false)
		synth.enable(false)
	end
end

function M.start()
	local cfg = config.current
	synth.start(cfg)
	midi.start(cfg)
	ui.start(cfg)
	menu.start(cfg)
	if cfg and cfg.LuaPerformance then
		menu.enable(true)	-- the C++ menus would show stale state
	end
	performance.start(cfg)
	if cfg and cfg.LuaSynth then
		M.own(true)
		-- what CMiniDexed::Initialize left to Lua
		synth.startup()
		performance.apply_startup()
		net.start(cfg)		-- also left to Lua (phase I)
	end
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
	-- redraw, the console waits and the network services wait (their IP
	-- address screen would be redrawn over): C++ did it all in one pass
	if not performance.busy() then
		menu.tick()
		net.tick()
		console.poll()
	end
	last_end = tonumber(native.md_clock_us())
	loop.ticks = loop.ticks + 1
	local d = last_end - t0
	if d > loop.max_tick then loop.max_tick = d end
end

return M
