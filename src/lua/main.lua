-- main.lua: MiniDexed's Lua main program.
--
-- The kernel calls main.start() once the synthesizer is running, then
-- main.tick() on every pass of its main loop (core 0). tick() must return
-- quickly: the main loop also polls the USB devices and refreshes the UI.
-- User scripts (scripts.lua) load at boot, before the start-up
-- performance, and hook in through hooks.lua; "tick" hooks run here.

local events = require "events"
local console = require "console"
local midi = require "midi"
local ui = require "ui"
local menu = require "menu"
local performance = require "performance"
local synth = require "synth"
local config = require "config"
local net = require "net"
local hooks = require "hooks"
local scripts = require "scripts"

local M = {}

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

-- The start-up sequence. C++ has read the settings (config.lua) and made
-- the hardware objects: the sound device, the display, the MIDI devices;
-- it set none of the state. Each step is { name, function(cfg) }; a script
-- may add or replace steps before main.start() runs.
M.boot = {
	{ "modules", function(cfg)
		synth.start(cfg)	-- the state; loads the voice banks
		midi.start(cfg)		-- all MIDI, from every device
		ui.start(cfg)
		menu.start(cfg)
		performance.start(cfg)
	end },
	{ "synth", function(cfg)	-- the defaults and program 0
		log_program_change(cfg)
		synth.boot(cfg)
	end },
	{ "scripts", function(cfg)	-- SD:/lua/scripts/*.lua (scripts.lua)
		scripts.start(cfg)
	end },
	{ "performance", function()	-- the start-up performance (in steps)
		performance.apply_startup()
	end },
	{ "network", function(cfg)
		net.start(cfg)
	end },
	{ "console", function()
		console.start()
	end },
}

-- SD:/lua/startup.lua, if it exists, runs before the boot steps: it may
-- change them (M.boot). An error in it is logged and the boot goes on.
M.StartupFile = "SD:/lua/startup.lua"

local function run_startup()
	local chunk, err = loadfile(M.StartupFile)
	if not chunk then
		local f = io.open(M.StartupFile, "rb")
		if f then f:close() print(err) end	-- it exists, but is broken
		return
	end
	print("Running " .. M.StartupFile)
	local ok, run_err = xpcall(chunk, debug.traceback)
	if not ok then print(run_err) end
end

function M.start()
	local cfg = config.current or {}
	run_startup()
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
	if hooks.lists.tick then hooks.run("tick", t0) end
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
