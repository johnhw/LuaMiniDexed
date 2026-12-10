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

-- How program change is set up (C++ logged this at start-up)
local function log_program_change(cfg)
	if cfg.MIDIRXProgramChange == false then
		print("Program Change: Disabled")
		return
	end
	local ch = cfg.PerformanceSelectChannel or 0
	if ch == 0 then
		print("Program Change: Enabled for Voices")
	elseif ch >= 16 then	-- quirk: 16 is omni too
		print("Program Change: Enabled for Performances (Omni)")
	else
		print(("Program Change: Enabled for Performances (CH %d)"):format(ch))
	end
end

-- The start-up sequence (phase J). C++ has read the settings (config.lua)
-- and made the hardware objects: the sound device, the display, the MIDI
-- devices. With LuaSynth, the steps after "modules" are Lua's: C++ set
-- none of the state. Each step is { name, function(cfg) }; a script may
-- add or replace steps before main.start() runs.
M.boot = {
	{ "modules", function(cfg)
		synth.start(cfg)	-- LuaSynth: takes the state, loads the voice banks
		midi.start(cfg)
		ui.start(cfg)
		menu.start(cfg)
		if cfg.LuaPerformance then
			menu.enable(true)	-- the C++ menus would show stale state
		end
		performance.start(cfg)
	end },
	{ "own", function(cfg)
		if cfg.LuaSynth then M.own(true) end
	end },
	{ "synth", function(cfg)	-- the defaults and program 0
		if cfg.LuaSynth then
			log_program_change(cfg)
			synth.boot(cfg)
		end
	end },
	{ "performance", function(cfg)	-- the start-up performance (in steps)
		if cfg.LuaSynth then performance.apply_startup() end
	end },
	{ "network", function(cfg)
		if cfg.LuaSynth then net.start(cfg) end
	end },
	{ "console", function()
		console.start()
	end },
}

function M.start()
	local cfg = config.current or {}
	for _, step in ipairs(M.boot) do
		step[2](cfg)
	end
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
