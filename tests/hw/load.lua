-- The audio load test (tests/hw/load.sh puts it on the card as
-- SD:/lua/startup.lua): every TG plays as many notes as it can, with every
-- effect on and every TG sending to them, and the longest audio chunk of
-- each step (md_audio_chunk_max) goes to SD:/loadtest.txt with the budget,
-- the time a chunk plays for. No listening needed: a chunk that takes
-- longer than its budget means the sound breaks up.

local sched, N = require "sched", require "native"
local fx, synth, config = require "fx", require "synth", require "config"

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
	for t = 0, tgs - 1 do
		for i = 0, Notes - 1 do
			if down then N.md_keydown(t, 36 + i, 100) else N.md_keyup(t, 36 + i) end
		end
	end
end

local steps = {
	{ "idle", 3000, function() require("demo").stop() end },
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
		for t = 0, tgs - 1 do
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

local function run(i)
	local s = steps[i]
	if not s then rec("done"); return end
	s[3]()
	N.md_audio_chunk_max(1)
	sched.after(s[2], function()
		local us = N.md_audio_chunk_max(0)
		rec("%-32s %5d us  %3d%%  %s", s[1], us, math.floor(100 * us / budget + 0.5),
		    us < budget and "ok" or "OVER")
		run(i + 1)
	end)
end

sched.after(Start, function()
	local c = config.current
	local frames = c.sound.chunk_size / (c.sound.quad_dac_8chan and 8 or 2)	-- per chunk
	tgs = N.md_tg_count()
	budget = math.floor(frames * 1e6 / c.sound.sample_rate)
	rec("%d TGs, %d notes each; %d frames at %d Hz: budget %d us",
	    tgs, c.engine.polyphony, frames, c.sound.sample_rate, budget)
	run(1)
end)
