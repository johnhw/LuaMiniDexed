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
--   "soft"           more at the low end
--   "hard"           more at the high end
--   "s-curve"        gentle at both ends, steep in the middle
--   (any name added with response.define)
--   "points X Y ..." straight lines through the points (X ascending, 0-127)
--   "cubic X Y ..."  a smooth curve through them (clamped to 0-127)
--   "step X Y ..."   each point's Y until the next X
--   "power G"        (x / 127) ^ G
--
-- The named ones are point tables too (M.Named), interpolated as curves.lua's
-- curves are (curves.eval: the same code), and a script can change them or
-- add its own:
--
--   response.define("gentle", { { 0, 10 }, { 64, 80 }, { 127, 127 } }, "cubic")
--
--   response.set(tg, source, text)   source: one of M.Sources; nil, err
--                                    if text is not a response. text may
--                                    be a table: { {x, y}, ..., interp = }
--   response.get(tg, source)         the text ("linear" if none)
--   response.table(text)             the 128 values (0-based), or nil
--                                    for linear, or nil, err

local ffi = require "ffi"
local N = require "native"
local curves = require "curves"

local M = {}

-- In the order of the performance file and the menu
M.Sources = { "velocity", "mod_wheel", "foot_control", "breath_control", "aftertouch" }
local Engine = { mod_wheel = 0, foot_control = 1, breath_control = 2, aftertouch = 3 }

local function clamp(v)
	v = math.floor(v + 0.5)
	return v < 0 and 0 or v > 127 and 127 or v
end

-- The 128 values through points { { x, y }, ... } (x ascending, 0-127),
-- interpolated by interp ("step", "linear", "cubic"); nil, err if not valid
function M.interpolate(points, interp)
	interp = interp or "linear"
	if not curves.Interp[interp] then return nil, ("%s: not step, linear or cubic"):format(tostring(interp)) end
	if type(points) ~= "table" or #points < 2 or #points > curves.MaxPoints then
		return nil, ("2 to %d points"):format(curves.MaxPoints)
	end
	for i, p in ipairs(points) do
		local x, y = type(p) == "table" and p[1], type(p) == "table" and p[2]
		if type(x) ~= "number" or type(y) ~= "number" or x < 0 or x > 127 or y < 0 or y > 127 then
			return nil, "points: X and Y are 0-127"
		end
		if i > 1 and x <= points[i - 1][1] then return nil, "points: X must go up" end
	end
	local t = {}
	local first, last = points[1], points[#points]
	for i = 0, 127 do
		if i <= first[1] then t[i] = clamp(first[2])
		elseif i >= last[1] then t[i] = clamp(last[2])
		else t[i] = clamp(curves.eval(points, interp, false, i)) end
	end
	return t
end

function M.power(g)
	local t = {}
	for i = 0, 127 do t[i] = clamp(127 * (i / 127) ^ g) end
	return t
end

-- Straight lines through { x1, y1, x2, y2, ... }
function M.points(list, interp)
	if #list < 4 or #list % 2 ~= 0 then return nil, "points: pairs of X Y, two or more" end
	local points = {}
	for k = 1, #list, 2 do points[#points + 1] = { list[k], list[k + 1] } end
	return M.interpolate(points, interp)
end

-- The named responses: their points and interpolation. M.Shapes: the
-- order the menu steps through them.
M.Named = {
	soft = { { 0, 0 }, { 16, 36 }, { 32, 55 }, { 64, 83 }, { 96, 107 }, { 127, 127 }, interp = "cubic" },
	hard = { { 0, 0 }, { 16, 4 }, { 32, 12 }, { 64, 39 }, { 96, 79 }, { 127, 127 }, interp = "cubic" },
	["s-curve"] = { { 0, 0 }, { 16, 6 }, { 32, 20 }, { 64, 64 }, { 95, 107 }, { 111, 121 }, { 127, 127 }, interp = "cubic" },
}
M.Shapes = { "linear", "soft", "hard", "s-curve" }

-- Adds or replaces a named response (and the menu's list)
function M.define(name, points, interp)
	assert(type(name) == "string" and name:match("^[%w_%-]+$") and name ~= "linear"
	       and not ({ points = 1, cubic = 1, step = 1, power = 1 })[name], "response name")
	local _, err = M.interpolate(points, interp or points.interp)
	if err then return nil, err end
	local copy = { interp = interp or points.interp or "linear" }
	for i, p in ipairs(points) do copy[i] = { p[1], p[2] } end
	if not M.Named[name] then M.Shapes[#M.Shapes + 1] = name end
	M.Named[name] = copy
	return true
end

local Interps = { points = "linear", cubic = "cubic", step = "step" }

function M.table(text)
	if text == nil or text == "" or text == "linear" then return nil end
	if type(text) ~= "string" then return nil, "not a response" end
	local named = M.Named[text]
	if named then return M.interpolate(named, named.interp) end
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
	elseif Interps[kind] then
		return M.points(nums, Interps[kind])
	end
	return nil, ("%q is not a response (linear, a name, points/cubic/step X Y ..., power G)"):format(text)
end

-- A table { {x, y}, ..., interp = } as text
local function as_text(t)
	local words = { t.interp == "cubic" and "cubic" or t.interp == "step" and "step" or "points" }
	for _, p in ipairs(t) do
		if type(p) ~= "table" then return nil end
		words[#words + 1] = tostring(p[1])
		words[#words + 1] = tostring(p[2])
	end
	return table.concat(words, " ")
end

-- [tg] = the 128 velocities (lua/midi.lua), or nil: as played
M.velocity = {}

local texts = {}	-- [tg][source] = the text, if not linear
local buf = ffi.new("uint8_t[128]")

function M.set(tg, source, text)
	if type(text) == "table" then
		text = as_text(text)
		if not text then return nil, "a table of { x, y } points" end
	end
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
