-- Equivalence test for lua/buttons.lua against CUIButton (phase E of
-- notes/lua-plan.md). Run with the console command "test buttons".
--
-- Both state machines step through the same generated sequences of pin
-- levels (presses and releases of lengths around the debounce time and the
-- timeouts), for several timeouts and event bindings. The events returned
-- at each step must be the same (see md_test_button in luatest.cpp).

local ffi = require "ffi"
local native = require "native"
local buttons = require "buttons"

local M = {}

-- Timeouts in steps: { double, long }. The config default is 400 and
-- 600 ms (4000 and 6000 steps); the small ones keep the runs short.
local Timeouts = { { 40, 60 }, { 10, 30 }, { 30, 30 }, { 0, 0 }, { 0, 25 }, { 25, 26 },
		   { 4000, 6000 } }

-- Event bindings { click, double click, long press } (0: none)
local Bindings = { { 1, 0, 0 }, { 1, 2, 0 }, { 1, 2, 3 }, { 0, 0, 3 }, { 0, 2, 0 },
		   { 1, 0, 3 }, { 0, 0, 0 } }

-- A sequence of levels: presses and releases of random lengths, scaled to
-- the timeouts so that all paths are reached
local function sequence(rnd, double, long, steps)
	local levels, level = {}, 1
	local scale = math.max(long, 30)
	while #levels < steps do
		local r = rnd()
		local len
		if r < 0.3 then
			len = math.floor(rnd() * 25) + 1		-- around the debounce
		elseif r < 0.7 then
			len = math.floor(rnd() * (double + 25)) + 1	-- within double click
		else
			len = math.floor(rnd() * (scale * 1.5)) + 1	-- up to past long press
		end
		for _ = 1, len do levels[#levels + 1] = level end
		level = 1 - level
	end
	return levels
end

-- A small LCG, so the sequences are the same every run
local function rng(seed)
	local s = seed
	return function()
		s = (s * 1103515245 + 12345) % 2147483648
		return s / 2147483648
	end
end

function M.run(log)
	local failed, cases, steps_total, events_total = 0, 0, 0, 0
	local config = ffi.new("unsigned[5]")
	for ti, t in ipairs(Timeouts) do
		for bi, bind in ipairs(Bindings) do
			for seed = 1, 3 do
				local steps = t[2] > 1000 and 40000 or 4000
				local seq = sequence(rng(ti * 100 + bi * 10 + seed), t[1], t[2], steps)
				local n = #seq
				local levels = ffi.new("uint8_t[?]", n)
				for i = 1, n do levels[i - 1] = seq[i] end
				local out = ffi.new("uint8_t[?]", n)
				config[0], config[1] = t[1], t[2]
				config[2], config[3], config[4] = bind[1], bind[2], bind[3]
				native.md_test_button(config, levels, n, out)

				local b = buttons.new { double = t[1], long = t[2],
					click = bind[1] ~= 0 and bind[1] or nil,
					double_click = bind[2] ~= 0 and bind[2] or nil,
					long_press = bind[3] ~= 0 and bind[3] or nil }
				cases = cases + 1
				for i = 1, n do
					local e = buttons.step(b, seq[i]) or 0
					if e ~= out[i - 1] then
						log(("timeouts %d/%d, events %d/%d/%d, seed %d: step %d: C++ %d, Lua %d"):format(
							t[1], t[2], bind[1], bind[2], bind[3], seed, i, out[i - 1], e))
						failed = failed + 1
						break
					end
					if e ~= 0 then events_total = events_total + 1 end
				end
				steps_total = steps_total + n
			end
		end
	end
	log(("%d cases, %d steps, %d events, %d differ"):format(cases, steps_total, events_total, failed))
	return failed == 0
end

return M
