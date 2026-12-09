-- Equivalence test for lua/display.lua against CUserInterface::DisplayWrite
-- (phase G of notes/lua-plan.md). Run with the console command
-- "test display".
--
-- Both format the same generated writes: menu, parameter and value strings
-- of lengths from empty to longer than the display (with control and high
-- bytes), both arrow settings, and widths of 1 to 40 columns. The bytes
-- must be the same (see md_test_display in luatest.cpp).

local ffi = require "ffi"
local native = require "native"
local display = require "display"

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
	local size = 1024
	local out = ffi.new("char[?]", size)
	local rnd = rng(1)
	local cases, failed = 0, 0
	for columns = 1, 40 do
		for _ = 1, 500 do
			local menu, param, value = text(rnd, columns), text(rnd, columns), text(rnd, columns)
			local down, up = rnd() < 0.5, rnd() < 0.5
			local n = native.md_test_display(columns, menu, param, value,
							 down and 1 or 0, up and 1 or 0, out, size)
			local cpp = ffi.string(out, n)
			local lua = display.format(columns, menu, param, value, down, up)
			cases = cases + 1
			if cpp ~= lua then
				failed = failed + 1
				if failed <= 5 then
					log(("%d columns, %q %q %q %s %s: C++ %q, Lua %q"):format(columns,
						menu, param, value, tostring(down), tostring(up), cpp, lua))
				end
			end
		end
	end
	log(("%d cases, %d differ"):format(cases, failed))
	return failed == 0
end

return M
