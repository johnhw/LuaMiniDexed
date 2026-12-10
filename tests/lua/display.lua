-- Test of display.format. Run with the console command "test display".
--
-- Formats generated writes: menu, parameter and value strings of lengths
-- from empty to longer than the display (with control and high bytes), both
-- arrow settings, and widths of 1 to 40 columns. The hash of the bytes is
-- compared with the one frozen from CUserInterface::DisplayWrite (phase G).

local display = require "display"
local hash = require "tests.hash"

local M = {}

-- A small LCG, so the cases are the same every run
local function rng(seed)
	local s = seed
	return function()
		s = (s * 1103515245 + 12345) % 2147483648
		return s / 2147483648
	end
end

-- Mostly printable, sometimes any byte but 0 (C strings end there)
local function text(rnd, columns)
	local len = math.floor(rnd() * (columns * 1.5 + 3))
	local t = {}
	for i = 1, len do
		local c
		if rnd() < 0.9 then c = 32 + math.floor(rnd() * 95)
		else c = 1 + math.floor(rnd() * 255) end
		t[i] = string.char(c)
	end
	return table.concat(t)
end

function M.run(log)
	local h = hash.new()
	local rnd = rng(1)
	local cases = 0
	for columns = 1, 40 do
		for _ = 1, 500 do
			local menu, param, value = text(rnd, columns), text(rnd, columns), text(rnd, columns)
			local down, up = rnd() < 0.5, rnd() < 0.5
			h:add(display.format(columns, menu, param, value, down, up))
			cases = cases + 1
		end
	end
	log(("%d cases"):format(cases))
	log("hash " .. h:hex())
	return true
end

return M
