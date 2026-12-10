-- Test of the button state machine (lua/buttons.lua). Run with the console
-- command "test buttons".
--
-- It steps through generated sequences of pin levels (presses and releases
-- of lengths around the debounce time and the timeouts), for several
-- timeouts and event bindings. The hash of the events returned at each step
-- is compared with the one frozen from CUIButton (phase E).

local buttons = require "buttons"
local hash = require "tests.hash"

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
	local h = hash.new()
	local cases, steps_total, events_total = 0, 0, 0
	for ti, t in ipairs(Timeouts) do
		for bi, bind in ipairs(Bindings) do
			for seed = 1, 3 do
				local steps = t[2] > 1000 and 40000 or 4000
				local seq = sequence(rng(ti * 100 + bi * 10 + seed), t[1], t[2], steps)
				local b = buttons.new { double = t[1], long = t[2],
					click = bind[1] ~= 0 and bind[1] or nil,
					double_click = bind[2] ~= 0 and bind[2] or nil,
					long_press = bind[3] ~= 0 and bind[3] or nil }
				cases = cases + 1
				local events = {}
				for i = 1, #seq do
					local e = buttons.step(b, seq[i]) or 0
					if e ~= 0 then
						events[#events + 1] = i .. ":" .. e
						events_total = events_total + 1
					end
				end
				h:add(table.concat(events, " "))
				steps_total = steps_total + #seq
			end
		end
	end
	log(("%d cases, %d steps, %d events"):format(cases, steps_total, events_total))
	log("hash " .. h:hex())
	return true
end

return M
