-- cpuguard.lua: fewer voices while the CPU is slowed (setting
-- engine.cpu_guard). The Pi drops to its lowest clock when it is too hot
-- (above socmaxtemp in cmdline.txt) or its supply too low. At 600 MHz a
-- Pi 4 takes 2.5 times as long over an audio chunk, many TGs at full
-- polyphony no longer fit, and the sound breaks up; fewer notes is better.
-- Once a second this compares the clock with the most it can be. Slowed,
-- every TG's voices are capped at half the most any TG plays, then half
-- again while the chunks still take longer than M.Busy of their time (down
-- to M.Least). At full speed again, the cap goes and each TG has its
-- polyphony. Each change is logged. The notes given up fade out over a
-- block (no click): those released and quietest first, keys held last
-- (md_voices, the adapter's SetVoices).
--
--   cpuguard.configure(cfg)   starts or stops it, as engine.cpu_guard
--                             says (main.lua's boot; again when it changes)
--   cpuguard.start(cfg), cpuguard.stop()
--   cpuguard.state()  -> { on, slowed, voices, clock, most, temperature }

local N = require "native"
local sched = require "sched"

local M = {}

M.Period = 1000		-- ms between checks
M.Slow = 0.8		-- slowed: below this part of the most the clock can be
M.Busy = 0.9		-- not enough: the longest chunk over this part of its time
M.Least = 2		-- the fewest voices per TG it goes down to

local task
local most, budget = 0, 0
local slowed = false

-- No cap: as many voices as a TG can have (CConfig::MaxNotes)
local function uncap()
	N.md_voices(require("config").platform.MaxNotes)
end

-- The most voices a TG plays (its polyphony, capped)
local function largest()
	local n = 0
	for tg = 1, N.md_tg_count() do n = math.max(n, N.md_tg_voices(tg)) end
	return n
end

function M.state()
	return { on = task ~= nil, slowed = slowed, voices = largest(),
		 clock = N.md_cpu_clock(0), most = N.md_cpu_clock(1),
		 temperature = N.md_cpu_temperature() }
end

-- Caps every TG's voices at half of the most a TG plays now
local function halve()
	local full = largest()
	return N.md_voices(math.max(M.Least, math.floor(full / 2))), full
end

local function check()
	local clock = N.md_cpu_clock(0)
	if clock == 0 then return end
	if clock < most * M.Slow then
		if not slowed then
			slowed = true
			N.md_audio_chunk_max(1)
			local v, full = halve()
			print(("cpuguard: the CPU is at %d MHz (%d C): at most %d notes per TG, not %d, until it is back")
				:format(clock, N.md_cpu_temperature(), v, full))
		else
			local longest = N.md_audio_chunk_max(1)
			if longest > budget * M.Busy and largest() > M.Least then
				local v = halve()
				print(("cpuguard: still too slow (a chunk took %d of %d us): at most %d notes per TG")
					:format(longest, budget, v))
			end
		end
	elseif slowed then
		slowed = false
		uncap()
		print(("cpuguard: the CPU is back at %d MHz (%d C): %d notes per TG")
			:format(clock, N.md_cpu_temperature(), largest()))
	end
end

function M.start(cfg)
	M.stop()
	most = N.md_cpu_clock(1)
	local _, us = require("config").audio_chunk(cfg)
	budget = us
	if most == 0 then return end	-- no clock to watch (QEMU)
	task = sched.every(M.Period, check)
end

function M.stop()
	if task then task:cancel() end
	task = nil
	if slowed then
		slowed = false
		uncap()
	end
end

function M.configure(cfg)
	if cfg.engine.cpu_guard then M.start(cfg) else M.stop() end
end

-- The settings this module applies at once when they change (config.set)
require("config").on_change("engine.cpu_guard", M.configure)

return M
