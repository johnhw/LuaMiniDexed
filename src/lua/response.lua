-- response.lua: how each TG responds to velocity and to its controllers.
-- A response is a table of 128 values (0..127) that an incoming value is
-- mapped through: velocity in Lua (lua/midi.lua, per note), the mod wheel,
-- foot, breath and aftertouch in the engine (md_tg_response: before their
-- range and mode, as the controllers are refreshed).
--
-- A response is given as text, so a performance can keep it (its
-- "response" table) and a menu can step through the named ones:
--
--   "linear"         as it comes (also nil or "")
--   "soft"           more at the low end: power 0.6
--   "hard"           more at the high end: power 1.7
--   "s-curve"        gentle at both ends, steep in the middle
--   "power G"        (x / 127) ^ G
--   "points X Y ..." straight lines through the points (X ascending)
--
--   response.set(tg, source, text)   source: one of M.Sources; nil, err
--                                    if text is not a response
--   response.get(tg, source)         the text ("linear" if none)
--   response.table(text)             the 128 values (0-based), or nil
--                                    for linear, or nil, err

local ffi = require "ffi"
local N = require "native"

local M = {}

-- In the order of the performance file and the menu
M.Sources = { "velocity", "mod_wheel", "foot_control", "breath_control", "aftertouch" }
local Engine = { mod_wheel = 0, foot_control = 1, breath_control = 2, aftertouch = 3 }

-- The named responses, in the menu's order
M.Shapes = { "linear", "soft", "hard", "s-curve" }

local function clamp(v)
	v = math.floor(v + 0.5)
	return v < 0 and 0 or v > 127 and 127 or v
end

function M.power(g)
	local t = {}
	for i = 0, 127 do t[i] = clamp(127 * (i / 127) ^ g) end
	return t
end

-- smoothstep, blended with a straight line by amount (0..1)
function M.s_curve(amount)
	local t = {}
	for i = 0, 127 do
		local x = i / 127
		local s = x * x * (3 - 2 * x)
		t[i] = clamp(127 * (x + amount * (s - x)))
	end
	return t
end

-- Straight lines through { x1, y1, x2, y2, ... }, x ascending; flat
-- before the first point and after the last
function M.points(list)
	local n = #list
	if n < 4 or n % 2 ~= 0 then return nil, "points: pairs of X Y, two or more" end
	for k = 1, n, 2 do
		local x, y = list[k], list[k + 1]
		if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 127 or y < 0 or y > 127 then
			return nil, "points: X and Y are 0-127"
		end
		if k > 1 and x <= list[k - 2] then return nil, "points: X must go up" end
	end
	local t = {}
	for i = 0, 127 do
		local v
		if i <= list[1] then
			v = list[2]
		elseif i >= list[n - 1] then
			v = list[n]
		else
			for k = 1, n - 2, 2 do
				local x1, y1, x2, y2 = list[k], list[k + 1], list[k + 2], list[k + 3]
				if i >= x1 and i <= x2 then
					v = y1 + (y2 - y1) * (i - x1) / (x2 - x1)
					break
				end
			end
		end
		t[i] = clamp(v)
	end
	return t
end

local Named = {
	soft = function() return M.power(0.6) end,
	hard = function() return M.power(1.7) end,
	["s-curve"] = function() return M.s_curve(1) end,
}

function M.table(text)
	if text == nil or text == "" or text == "linear" then return nil end
	if type(text) ~= "string" then return nil, "not a response" end
	if Named[text] then return Named[text]() end
	local words = {}
	for w in text:gmatch("%S+") do words[#words + 1] = w end
	local kind = table.remove(words, 1)
	local nums = {}
	for i, w in ipairs(words) do
		nums[i] = tonumber(w)
		if not nums[i] then return nil, ("%s: %q is not a number"):format(kind, w) end
	end
	if kind == "power" and #nums == 1 and nums[1] > 0 and nums[1] <= 10 then
		return M.power(nums[1])
	elseif kind == "points" then
		return M.points(nums)
	end
	return nil, ("%q is not a response (linear, soft, hard, s-curve, power G, points X Y ...)"):format(text)
end

-- [tg] = the 128 velocities (lua/midi.lua), or nil: as played
M.velocity = {}

local texts = {}	-- [tg][source] = the text, if not linear
local buf = ffi.new("uint8_t[128]")

function M.set(tg, source, text)
	if source ~= "velocity" and not Engine[source] then
		return nil, ("%s: not a response source"):format(tostring(source))
	end
	local t, err = M.table(text)
	if err then return nil, err end
	if source == "velocity" then
		if t then
			for i = 1, 127 do if t[i] < 1 then t[i] = 1 end end	-- a note on stays one
		end
		M.velocity[tg] = t
	else
		if t then
			for i = 0, 127 do buf[i] = t[i] end
			N.md_tg_response(tg, Engine[source], buf)
		else
			N.md_tg_response(tg, Engine[source], nil)
		end
	end
	texts[tg] = texts[tg] or {}
	texts[tg][source] = t and text or nil
	return true
end

function M.get(tg, source)
	return texts[tg] and texts[tg][source] or "linear"
end

return M
