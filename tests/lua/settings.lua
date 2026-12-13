-- Test of changing settings while running (config.set, and the modules' config.on_change)
-- and of checkpoints keeping them. Run with the console command "test
-- settings".
--
-- Errors; a live setting (midi.program_change: a program change is then
-- ignored); an effect setting, with the performance's own effect values
-- kept; one that applies from the next boot; back to the file's;
-- config.changes; a checkpoint restoring the settings. Leaves the settings
-- as the file has them.

local N = require "native"
local config = require "config"
local synth = require "synth"
local midi = require "midi"
local fx = require "fx"
local checkpoint = require "checkpoint"
local performance = require "performance"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
	local t = N.md_clock_us()
	while N.md_clock_us() - t < ms * 1000 do end
end

local function settle()
	local limit = N.md_clock_us() + 5000000
	while performance.busy() and N.md_clock_us() < limit do
		N.md_watchdog_kick()
		performance.tick()
	end
end

function M.run(log)
	local h = hash.new()
	local failed = 0
	local function check(cond, what)
		h:add(what .. (cond and " ok" or " FAILED"))
		if not cond then
			failed = failed + 1
			log("FAILED " .. what)
		end
	end
	local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

	settle()
	local start = checkpoint.take()
	fx.apply(nil)		-- no performance's own effect values (they win over settings)
	check(next(config.changes()) == nil, "no changes at first")
	local ok, err = config.set("midi.nothing", 1)
	check(ok == nil and err:find("not a setting"), "not a setting")
	ok, err = config.set("midi.program_change", "yes")
	check(ok == nil and err:find("midi.program_change", 1, true) == 1, "a wrong kind")

	-- live: program changes ignored
	local ch = synth.channel(1)
	if ch == "omni" then ch = 1 end
	local status = 0xC0 + (tonumber(ch) or 1) - 1
	local voice = synth.get(1, "voice")
	local other = voice == 6 and 7 or 6
	check(config.set("midi.program_change", false) == "live", "program_change: live")
	check(config.get("midi.program_change") == false, "get")
	midi.play(status, other - 1)			-- (MIDI's programs from 0)
	check(synth.get(1, "voice") == voice, "a program change ignored")
	check(config.set("midi.program_change", nil) == "live" and config.get("midi.program_change") == true,
	      "back to the file's")
	midi.play(status, other - 1)
	check(synth.get(1, "voice") == other, "a program change taken")
	midi.play(status, voice - 1)

	-- an effect: the setting changes, a performance's own value stays
	local size = fx.value("reverb", "size")
	fx.set("delay", "feedback", 0.31)		-- as a performance's would be
	check(config.set("reverb.size", 0.25) == "live", "reverb.size: live")
	check(math.abs(fx.value("reverb", "size") - 0.25) < 1e-6, "reverb.size applied")
	check(math.abs(fx.value("delay", "feedback") - 0.31) < 1e-6, "the performance's own value kept")

	-- from the next boot
	check(config.set("engine.polyphony", 4) == "reboot", "engine.polyphony: next boot")
	local changes = config.changes()
	check(count(changes) == 2 and changes["reverb.size"] == 0.25 and changes["engine.polyphony"] == 4,
	      "changes")

	-- a checkpoint keeps them
	local cp = checkpoint.take()
	check(cp.settings["reverb.size"] == 0.25, "checkpoint: the settings")
	config.set("reverb.size", nil)
	config.set("engine.polyphony", nil)
	config.set("midi.ignore_all_notes_off", true)
	check(checkpoint.restore(cp), "checkpoint: restore")
	settle()
	changes = config.changes()
	check(count(changes) == 2 and changes["reverb.size"] == 0.25
	      and config.get("midi.ignore_all_notes_off") == false, "checkpoint: the settings back")

	config.set("reverb.size", nil)
	config.set("engine.polyphony", nil)
	check(next(config.changes()) == nil and math.abs(fx.value("reverb", "size") - size) < 1e-6,
	      "as the file has them")
	checkpoint.restore(start)
	settle()

	log(("%d failed checks"):format(failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
