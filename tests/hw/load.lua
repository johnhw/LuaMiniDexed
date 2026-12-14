-- The audio load test (tests/hw/load.sh puts it on the card as
-- SD:/lua/startup.lua): every TG plays as many notes as it can, with every
-- effect on and every TG sending to them, and the longest audio chunk of
-- each step (md_audio_chunk_max) goes to SD:/loadtest.txt with the budget,
-- the time a chunk plays for. No listening needed: a chunk that takes
-- longer than its budget means the sound breaks up. With LOAD_SOAK_MINUTES
-- set (load.sh -s), a soak follows: every note struck again twice a
-- second (held with LOAD_SOAK_HOLD), the longest chunk of each minute.
-- With LOAD_WAVE set (load.sh -w), every operator of every TG plays that
-- wave (1-8: W1-W8, or a name of waves.lua's: a blend at amount 70).

local sched, N = require "sched", require "native"
local fx, synth, config = require "fx", require "synth", require "config"
local main = require "main"

local Start = 20000		-- ms after boot: the network is up by then
local Notes = 32		-- per TG (the most any Pi plays): all its voices

local out = {}
local function rec(fmt, ...)
	local s = fmt:format(...)
	out[#out + 1] = s
	print("load test: " .. s)
	require("datafile").write("SD:/loadtest.txt", table.concat(out, "\n") .. "\n")
end

local tgs, budget = 0, 0
local function keys(down)
	for t = 1, tgs do
		for i = 0, Notes - 1 do
			if down then N.md_keydown(t, 36 + i, 100) else N.md_keyup(t, 36 + i) end
		end
	end
end

local steps = {
	{ "idle", 3000, function()
		require("demo").stop()
		if not rawget(_G, "LOAD_KEEP_GUARD") then
			require("cpuguard").stop()	-- the whole load, even if the CPU slows
		end
	end },
	{ "effects on, every TG sending", 3000, function()
		for _, s in ipairs {
			{ "reverb", "enabled", true }, { "reverb", "level", 1 },
			{ "reverb", "type", "plate" },
			{ "delay", "enabled", true }, { "delay", "level", 0.7 },
			{ "delay", "reverb_send", 0.5 },
			{ "chorus", "enabled", true }, { "chorus", "level", 0.5 },
			{ "eq", "enabled", true }, { "eq", "low_gain", 6 }, { "eq", "mid1_gain", 3 },
			{ "eq", "mid2_gain", -3 }, { "eq", "mid3_gain", 3 }, { "eq", "high_gain", 6 },
		} do
			if fx.set(s[1], s[2], s[3]) == nil then rec("fx.set %s.%s failed", s[1], s[2]) end
		end
		for t = 1, tgs do
			synth.set(t, "reverb_send", 99)
			synth.set(t, "delay_send", 99)
			synth.set(t, "delay", 100)	-- the TG's own delay line
		end
	end },
	{ "all notes on, plate reverb", 6000, function() keys(true) end },
	{ "all notes held, dattorro reverb", 6000, function() fx.set("reverb", "type", "dattorro") end },
	{ "all notes struck again", 4000, function() keys(false); keys(true) end },
	{ "all released (tails)", 4000, function() keys(false) end },
}

local soak = rawget(_G, "LOAD_SOAK_MINUTES")
if soak then
	local again
	steps[#steps + 1] = { "soak: notes on", 1000, function()
		keys(true)
		if not rawget(_G, "LOAD_SOAK_HOLD") then
			again = sched.every(500, function() keys(false); keys(true) end)
		end
	end }
	for minute = 1, soak do
		steps[#steps + 1] = { ("soak minute %d"):format(minute), 60000, function() end }
	end
	steps[#steps + 1] = { "soak: released", 4000, function()
		if again then again:cancel() end
		keys(false)
	end }
end

local function run(i)
	local s = steps[i]
	if not s then rec("done"); return end
	s[3]()
	N.md_audio_chunk_max(1)
	main.reset_loop()
	sched.after(s[2], function()
		local us = N.md_audio_chunk_max(0)
		local loop = main.loop		-- core 0: the longest main-loop tick and gap
		rec("%-32s %5d us  %3d%%  %-4s  %2d C %4d MHz %2d voices  Lua %5d KB, tick %5d us, gap %5d us",
		    s[1], us, math.floor(100 * us / budget + 0.5),
		    us < budget and "ok" or "OVER", N.md_cpu_temperature(), N.md_cpu_clock(0), N.md_voices(0),
		    collectgarbage("count"), loop.max_tick, loop.max_gap)
		run(i + 1)
	end)
end

sched.after(Start, function()
	local c = config.current
	local frames, us = config.audio_chunk(c)
	tgs = N.md_tg_count()
	budget = math.floor(us)
	local wave = rawget(_G, "LOAD_WAVE")
	if wave then
		local waves = require "waves"
		local w = waves.find(wave) or waves.find("W" .. wave)
		assert(w, "LOAD_WAVE: no wave " .. tostring(wave))
		local ext = require("ffi").new("uint8_t[9]")
		ext[0] = w.id
		if #w.params > 0 then ext[1] = 70 end
		for t = 1, tgs do
			for op = 1, 6 do N.md_op_ext(t, op, ext) end
		end
		rec("every operator on %s%s", w.name, #w.params > 0 and " at 70" or "")
	end
	rec("%d TGs, %d notes each; %d frames at %d Hz: budget %d us",
	    tgs, c.engine.polyphony, frames, c.sound.sample_rate, budget)
	run(1)
end)
