-- response.lua: how each TG responds to velocity and to its controllers.
-- A response is a table of 128 values (0..127) that an incoming value is
-- mapped through: velocity in Lua (lua/midi.lua, per note), the mod wheel,
-- foot, breath and aftertouch in the engine (md_tg_response: before their
-- range and mode, as the controllers are refreshed).
--
-- A response is a name or a table, so a performance can keep it (its
-- "response" table) and a menu can step through the named ones:
--
--   "linear"         as it comes (also nil)
--   "soft"           more at the low end
--   "hard"           more at the high end
--   "s-curve"        gentle at both ends, steep in the middle (another than layers.lua's of that name)
--   (any name added with response.define)
--   { { x, y }, ..., interp = "linear" }
--                    through the points (x ascending, 0-127; y 0-127):
--                    interp "linear" (the default: straight lines),
--                    "cubic" (a smooth curve) or "step" (each point's y
--                    until the next x)
--   { power = g }    (x / 127) ^ g, g above 0, at most 10
--
-- The named ones are point tables too (M.Named), interpolated as curves.lua's
-- curves are (curves.eval: the same code), and a script can change them or
-- add its own:
--
--   response.define("gentle", { { 0, 10 }, { 64, 80 }, { 127, 127 } }, "cubic")
--
--   response.set(tg, source, value)  source: one of M.Sources; nil, err
--                                    if value is not a response. The TG's setting
--                                    "response.SOURCE" (synth.set)
--   response.get(tg, source)         the value (a table is a copy)
--   response.table(value)            the 128 values (0-based), or nil
--                                    for linear, or nil, err

local ffi = require "ffi"
local native = require "native"
local curves = require "curves"
local util = require "util"
local hooks = require "hooks"
local perffile = require "perffile"
-- Synth is required where used, as it requires this module.

local M = {}

-- In the order of the performance file and the menu: velocity, then the
-- controllers (lua/perffile.lua), [name] = the engine's number of each
M.Sources = { "velocity" }
local Engine = {}
for i, c in ipairs(perffile.Controllers) do
  M.Sources[i + 1], Engine[c] = c, i - 1
end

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
  for i = 1, #points do                 -- (not ipairs: it stops at a point left out)
    local p = points[i]
    local x, y = type(p) == "table" and p[1], type(p) == "table" and p[2]
    if type(x) ~= "number" or type(y) ~= "number"
       or not (x >= 0 and x <= 127 and y >= 0 and y <= 127) then        -- (nor NaN)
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

-- The named responses: their points and interpolation. M.Shapes: the
-- order the menu steps through them.
M.Named = {
  soft = { { 0, 0 }, { 16, 36 }, { 32, 55 }, { 64, 83 }, { 96, 107 }, { 127, 127 }, interp = "cubic" },
  hard = { { 0, 0 }, { 16, 4 }, { 32, 12 }, { 64, 39 }, { 96, 79 }, { 127, 127 }, interp = "cubic" },
  ["s-curve"] = { { 0, 0 }, { 16, 6 }, { 32, 20 }, { 64, 64 }, { 95, 107 }, { 111, 121 }, { 127, 127 }, interp = "cubic" },
}
M.Shapes = { "linear", "soft", "hard", "s-curve" }

-- Adds or replaces a named response (and the menu's list); a script's
-- goes when it is unloaded
local owners = {}               -- [name] = { points =, owner =, replaced = }
function M.define(name, points, interp)
  assert(type(name) == "string" and name:match("^[%w_%-]+$") and name ~= "linear", "response name")
  local _, err = M.interpolate(points, interp or points.interp)
  if err then return nil, err end
  local copy = { interp = interp or points.interp or "linear" }
  for i, p in ipairs(points) do copy[i] = { p[1], p[2] } end
  if not M.Named[name] then M.Shapes[#M.Shapes + 1] = name end
  M.Named[name] = copy
  -- the definition it replaces (a built-in one too) comes back with
  -- the script's release
  owners[name] = { points = copy, owner = hooks.owner_now(),
       replaced = owners[name] }
  return true
end

-- The built-in definitions (their owner nil: never released)
for name, points in pairs(M.Named) do owners[name] = { points = points } end

hooks.on_release("response", function(owner)
  for name, o in pairs(owners) do
    local top = util.unstack(o, owner)
    owners[name] = top
    M.Named[name] = top and top.points
    if not top then
      for i = #M.Shapes, 1, -1 do
        if M.Shapes[i] == name then table.remove(M.Shapes, i) end
      end
    end
  end
end)

local NotOne = "not a response (linear, a name, { { x, y }, ..., interp = }, { power = g })"

function M.table(v)
  if v == nil or v == "linear" then return nil end
  if type(v) == "string" then
    local named = M.Named[v]
    if named then return M.interpolate(named, named.interp) end
    return nil, ("%q is %s"):format(v, NotOne)
  end
  if type(v) ~= "table" then return nil, NotOne end
  if v.power ~= nil then
    local g = v.power
    if type(g) ~= "number" or not (g > 0 and g <= 10) or #v > 0 then    -- (nor NaN)
      return nil, "power: a number above 0, at most 10, alone"
    end
    return M.power(g)
  end
  return M.interpolate(v, v.interp)
end

-- A copy of a response table (the caller may change theirs)
function M.copy(v)
  if type(v) ~= "table" then return v end
  local c = { interp = v.interp, power = v.power }
  for i, p in ipairs(v) do c[i] = { p[1], p[2] } end
  return c
end

-- [tg] = the 128 velocities (lua/midi.lua), or nil: as played
M.velocity = {}

local buf = ffi.new("uint8_t[128]")

-- The value given to the engine, or to midi.lua: synth.lua's, which keeps it. True, or nil and why
function M.apply(tg, source, value)
  if type(tg) ~= "number" or tg < 1 or tg > native.md_tg_max() then return nil, ("TG%s: not a TG"):format(tostring(tg)) end
  local t, err = M.table(value)
  if err then return nil, err end
  if source == "velocity" then
    if t then
      for i = 1, 127 do if t[i] < 1 then t[i] = 1 end end       -- a note on stays one
    end
    M.velocity[tg] = t
  else
    if t then
      for i = 0, 127 do buf[i] = t[i] end
      native.md_tg_response(tg, Engine[source], buf)
    else
      native.md_tg_response(tg, Engine[source], nil)
    end
  end
  return true
end

function M.set(tg, source, value)
  if source ~= "velocity" and not Engine[source] then
    return nil, ("%s: not a response source"):format(tostring(source))
  end
  local _, err = M.table(value)
  if err then return nil, err end
  return require("synth").set(tg, "response." .. source, value or "linear")
end

function M.get(tg, source) return require("synth").get(tg, "response." .. source) end

return M
