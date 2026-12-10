-- Test of display.format. Run with the console command "test display".
--
-- Formats generated writes: menu, parameter and value strings of lengths
-- from empty to longer than the display (with control and high bytes), both
-- arrow settings, and widths of 1 to 40 columns. Each write is checked: the
-- first line exactly as wide as the display, the second placed by a cursor
-- move and no wider, the arrows at the ends. The hash covers the bytes.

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

local ESC = "\27"
local Head, Line2 = ESC .. "[H" .. ESC .. "[?25l", ESC .. "[2;1H"

-- What is wrong with a write, or nil
local function problem(out, columns, menu, value, down, up)
	if out:sub(1, #Head) ~= Head then return "no home" end
	local line1 = out:sub(#Head + 1, #Head + columns)
	if #line1 ~= columns then return "line 1 short" end
	if #menu <= columns and line1:sub(columns - #menu + 1) ~= menu then
		return "menu not at the right"
	end
	local rest = out:sub(#Head + columns + 1)
	if rest:sub(1, #Line2) ~= Line2 then return "no line 2 move" end
	rest = rest:sub(#Line2 + 1)
	local line2 = rest:match("^[^\27]*")
	if #line2 > columns then return "line 2 too long" end
	-- (one column has room for one arrow: ">")
	if down and not (up and columns < 2) and line2:sub(1, 1) ~= "<" then return "no <" end
	if up then
		if #line2 ~= columns or line2:sub(-1) ~= ">" then return "no >" end
	end
	return nil
end

function M.run(log)
	local h = hash.new()
	local rnd = rng(1)
	local cases, failed = 0, 0
	for columns = 1, 40 do
		for _ = 1, 500 do
			local menu, param, value = text(rnd, columns), text(rnd, columns), text(rnd, columns)
			local down, up = rnd() < 0.5, rnd() < 0.5
			local out = display.format(columns, menu, param, value, down, up)
			local p = problem(out, columns, menu, value, down, up)
			if p then
				failed = failed + 1
				if failed <= 10 then
					log(("FAILED %d columns: %s"):format(columns, p))
				end
			end
			h:add(out)
			cases = cases + 1
		end
	end
	log(("%d cases, %d failed"):format(cases, failed))
	log("hash " .. h:hex())
	return failed == 0
end

return M
