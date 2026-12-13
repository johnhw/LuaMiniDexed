-- main.lua: MiniDexed's Lua main program.
--
-- The kernel calls main.start() once the synthesizer is running, then
-- main.tick() on every pass of its main loop (core 0). tick() must return
-- quickly: the main loop also polls the USB devices and refreshes the UI.
-- User scripts (scripts.lua) load at boot, before the start-up
-- performance, and hook in through hooks.lua; "tick" hooks run here.
--
-- Each part of tick() and each boot step runs through fault.call: an error
-- is logged and the rest goes on, so Lua never stops.

-- A card can stall a write for a second: that is not Lua stuck. After each
-- file operation the watchdog's time starts again (lua.watchdog_stop is
-- for code that computes too long), so a slow card does not stop the code
-- that writes, or code after it.
do
	local native = require "native"
	local kick = native.md_watchdog_kick
	local function after(...) kick() return ... end
	for _, name in ipairs { "remove", "rename" } do
		local fn = os[name]
		os[name] = function(...) return after(fn(...)) end
	end
	local open = io.open
	local file
	io.open = function(...)
		local f, err, code = open(...)
		kick()
		if f and not file then
			file = getmetatable(f).__index
			for _, name in ipairs { "write", "read", "close", "flush", "seek" } do
				local fn = file[name]
				file[name] = function(...) return after(fn(...)) end
			end
		end
		return f, err, code
	end
end

local events = require "events"
local console = require "console"
local midi = require "midi"
local ui = require "ui"
local menu = require "menu"
local display = require "display"
local performance = require "performance"
local synth = require "synth"
local config = require "config"
local net = require "net"
local hooks = require "hooks"
local scripts = require "scripts"
local fault = require "fault"
local sched = require "sched"

local M = {}

-- How program change is set up (C++ logged this at start-up)
local function log_program_change(cfg)
	if cfg.midi.program_change == false then
		print("Program Change: Disabled")
		return
	end
	local ch = cfg.performance.select_channel
	if ch == "off" then
		print("Program Change: Enabled for Voices")
	elseif ch == "omni" then
		print("Program Change: Enabled for Performances (Omni)")
	else
		print(("Program Change: Enabled for Performances (CH %d)"):format(ch))
	end
end

-- lua.restore_modules: each built-in module whose file is not in SD:/lua/
-- at all is written there, as the release has it (lua/embed.py --sd), to
-- be edited; files that are there, changed or not, are left alone. If none
-- was there, SD:/lua/BUILD is written too. Returns how many were written.
function M.restore_modules()
	local ffi = require "ffi"
	local N = require "native"
	local lfs = require "lfs"
	local datafile = require "datafile"
	local root = "SD:/lua"
	lfs.mkdir(root)
	local written, count = 0, 0
	local i = 0
	while true do
		local cname = N.md_lua_builtin_name(i)
		if cname == nil then break end
		local name = ffi.string(cname)
		local path = root .. "/" .. name:gsub("%.", "/") .. ".lua"
		count = count + 1
		if not lfs.attributes(path) then
			local dir = root
			for part in name:gmatch("([^.]+)%.") do	-- foo.bar: SD:/lua/foo/
				dir = dir .. "/" .. part
				lfs.mkdir(dir)
			end
			local size = N.md_lua_builtin_source(i, nil, 0)
			local buf = size >= 0 and ffi.new("char[?]", size)
			local ok, err = false, "built-in module is corrupt"
			if buf and N.md_lua_builtin_source(i, buf, size) == size then
				ok, err = datafile.write(path, ffi.string(buf, size))
			end
			if ok then
				print("restored " .. path)
				written = written + 1
			else
				print(("cannot restore %s: %s"):format(path, tostring(err)))
			end
		end
		i = i + 1
	end
	if written == count and not lfs.attributes(root .. "/BUILD") then
		datafile.write(root .. "/BUILD", ffi.string(N.md_lua_build()) .. "\n")
	end
	return written
end

-- modules = { name = { Constant = value, ... } }: each module's constant
-- (an M.Name field of the same type) set, others warned of
function M.set_constants(modules)
	for name, fields in pairs(modules or {}) do
		local ok, mod = pcall(require, name)
		if not ok or type(mod) ~= "table" then
			print(("modules.%s: no such module"):format(tostring(name)))
		else
			for k, v in pairs(fields) do
				if type(k) == "string" and k:match("^%u") and type(mod[k]) == type(v)
				   and type(v) ~= "function" then
					mod[k] = v
				else
					print(("modules.%s.%s: not a constant of that module, or not its type"):format(name, tostring(k)))
				end
			end
		end
	end
end

-- The start-up sequence. C++ has read the settings (config.lua) and made
-- the hardware objects: the sound device, the display, the MIDI devices;
-- it set none of the state. Each step is { name, function(cfg) }; a script
-- may add or replace steps before main.start() runs.
M.boot = {
	{ "log", function(cfg)		-- debug.log
		require("logging").set(cfg.debug.log)
	end },
	{ "constants", function(cfg)	-- modules: module constants
		M.set_constants(cfg.modules)
	end },
	{ "restore", function(cfg)	-- lua.restore_modules (not in safe mode)
		if cfg.lua.restore_modules and not MINIDEXED_SAFE then
			M.restore_modules()
		end
	end },
	{ "modules", function(cfg)
		synth.start(cfg)	-- the state; loads the voice banks
		midi.start(cfg)		-- all MIDI, from every device
		ui.start(cfg)
		menu.start(cfg)
		require("learn").start()	-- the CCs learnt before
		performance.start(cfg)
	end },
	{ "tuning", function(cfg)	-- tuning.scale, .keymap, .offset
		require("tuning").start(cfg)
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
	{ "network", function(cfg)	-- once the start-up performance plays: USB
		-- and Wi-Fi take a second each to start, which would hold up the
		-- first notes. USB first (the Pi 3's Ethernet is on USB).
		local native = require "native"
		local started = false
		local function start()
			if started then return end
			if native.md_usb_started() == 0 then
				native.md_usb_start()		-- after this tick
				sched.after(1, start)
				return
			end
			started = true
			net.start(cfg)
		end
		hooks.on("performance.applied", start)
		sched.after(3000, start)	-- if no performance is applied
	end },
	{ "console", function()
		console.start()
	end },
	{ "demo", function(cfg)		-- debug.demo: a scale until a note on
		if cfg.debug.demo then
			require("demo").start(cfg.debug.demo_channel, cfg.debug.demo_step)
		end
	end },
	{ "cpuguard", function(cfg)	-- engine.cpu_guard: fewer notes while the CPU is slowed
		if cfg.engine.cpu_guard then require("cpuguard").start(cfg) end
	end },
	{ "live", function()		-- the settings config.set applies at once
		M.live_settings()
	end },
	{ "profile", function(cfg)	-- debug.profile: the longest audio chunk
		if cfg.debug.profile then
			local native = require "native"
			sched.every(1000, function()
				print(("GetChunk: Maximum duration was %dus"):format(
					native.md_audio_chunk_max(0)))
			end)
		end
	end },
}

-- The settings that apply at once when they change (config.set): the
-- modules read them again. The others (the sound device, the TG count,
-- the displays, the pins C++ reads...) apply from the next boot.
function M.live_settings()
	local N = require "native"
	local fx = require "fx"
	local on = config.on_change
	on({ "midi.thru", "midi.program_change", "midi.program_out",
	     "midi.ignore_all_notes_off", "debug.midi_dump", "midi_led" },
	   midi.configure)
	on("midi.cc", function(cfg)	-- the TGs' CCs, and the MIDI buttons
		midi.configure(cfg)
		ui.configure(cfg)
	end)
	on({ "midi.expand_pc_across_banks", "midi.auto_voice_dump_on_pc",
	     "midi.headerless_sysex_voices", "sound.compressor" }, synth.configure)
	on({ "reverb", "delay", "chorus", "eq" }, function(cfg)
		local over = fx.overrides()	-- the performance's own values stay
		fx.configure(cfg)
		fx.apply(over)
	end)
	on("sound.master_volume", function(cfg) N.md_master_volume(cfg.sound.master_volume / 127) end)
	on("sound.effects_route", function(cfg)
		local ok, err = fx.route(cfg.sound.effects_route or fx.DefaultRoute)
		if not ok then print("sound.effects_route: " .. err) end
	end)
	on("controls", ui.configure)
	on("performance.select_channel", function(cfg)
		synth.md_global_set(synth.G.PerformanceSelectChannel,
				    require("channels").from_file(cfg.performance.select_channel))
	end)
	on("performance.select_to_load", function() end)	-- the menus read it as they go
	on("performance.fade_ms", function(cfg) performance.fade_ms = cfg.performance.fade_ms end)
	on({ "display.midi_activity", "display.show_midi_edits" }, menu.configure)
	on("tuning", function(cfg) require("tuning").start(cfg) end)
	on("debug.log", function(cfg) require("logging").set(cfg.debug.log) end)
	on("engine.cpu_guard", function(cfg)
		local cpuguard = require "cpuguard"
		if cfg.engine.cpu_guard then cpuguard.start(cfg) else cpuguard.stop() end
	end)
end

-- SD:/lua/startup.lua, if it exists, runs before the boot steps: it may
-- change them (M.boot). An error in it is logged and the boot goes on.
M.StartupFile = "SD:/lua/startup.lua"

local function run_startup()
	if rawget(_G, "MINIDEXED_SAFE") then
		print("Safe mode: " .. M.StartupFile .. " not run")
		return
	end
	local chunk, err = loadfile(M.StartupFile)
	if not chunk then
		local f = io.open(M.StartupFile, "rb")
		if f then f:close() print(err) end	-- it exists, but is broken
		return
	end
	print("Running " .. M.StartupFile)
	jit.off(chunk, true)		-- interpreted: the watchdog can stop it
	local ok, run_err = xpcall(chunk, debug.traceback)
	if not ok then print(run_err) end
end

function M.start()
	local cfg = config.current or config.resolve({})
	local mark = require("native").md_boot_mark
	mark("lua main")
	run_startup()
	for _, step in ipairs(M.boot) do
		fault.call("boot " .. step[1], step[2], cfg)
		mark(step[1])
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

local call = fault.call

function M.tick()
	local t0 = tonumber(native.md_clock_us())
	if last_end > 0 then
		local gap = t0 - last_end
		if gap > loop.max_gap then loop.max_gap = gap end
		if gap > 5000 then loop.gaps_over_5ms = loop.gaps_over_5ms + 1 end
	end
	call("events", events.drain)
	call("sched", sched.run)	-- timed tasks (sched.lua)
	call("performance", performance.tick)
	call("ui", ui.tick)
	if hooks.lists.tick then hooks.run("tick", t0) end
	-- While a performance is loaded or saved (in steps), the menus do not
	-- redraw, the console waits and the network services wait (their IP
	-- address screen would be redrawn over): C++ did it all in one pass
	local ok, busy = call("performance", performance.busy)
	if not (ok and busy) then
		call("menu", menu.tick)
		call("net", net.tick)
		call("console", console.poll)
	end
	call("display", display.flush)	-- a write that waited for the display
	last_end = tonumber(native.md_clock_us())
	loop.ticks = loop.ticks + 1
	local d = last_end - t0
	if d > loop.max_tick then loop.max_tick = d end
end

return M
