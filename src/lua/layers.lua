-- layers.lua: soft layers: the edges of a range of notes or of velocities, faded, so
-- that TGs that share the keys go over into each other.
--
-- A TG's settings (perffile.lua: note_fade, velocity_fade) and scripts use the same:
--
--   layers.fade(x, curve)      the gain, 0 to 1, x of the way in: 0 at 0 and below, 1 at 1
--                              and above. curve: a name of M.Curves (nil: M.Curve), or
--                              fn(x) -> gain
--   layers.range(v, low, high, width, curve [, first, last])
--                              the gain of v (a note or a velocity) for the range from low
--                              to high whose edges fade over width; an edge at first or
--                              last (0 and 127), the end of all there is, does not
--   layers.gains(fn)           fn(v) for v 0 to 127, each held to 0 to 1, as a table from
--                              0; nil if all are 1; nil and why if fn fails or gives no
--                              number. Below M.Least it is 0: no note at all
--
-- The edge is the middle of its fade: with a width of 12 a range up to note 59
-- goes from full at 53.5 to nothing at 65.5, and a range from note 60 the other
-- way. So two TGs split at a key cross over there, and with equal_power are
-- together as loud as either alone. Width 0: all or nothing. (The curve "s-curve" is not
-- response.lua's shape of that name: files have both.)
--
-- What a TG makes of them is synth.lua's (synth.layer_gain has a script's own).

local ffi = require "ffi"

local M = {}

M.Least = 0.001                 -- -60 dB: a note at less than this is not played

-- [name] = fn(x), x above 0 and below 1. A TG's settings take those of M.Names, in the
-- menus' order; a script may add others for its own use.
M.Curves = {
  -- the powers add up to 1: two different sounds stay as loud across the fade
  equal_power = function(x) return math.sin(x * math.pi / 2) end,
  -- the gains add up to 1: two alike (one voice, in phase) do
  linear = function(x) return x end,
  -- as linear, but it leaves and arrives gently
  ["s-curve"] = function(x) return x * x * (3 - 2 * x) end,
  -- even steps in dB, from -48: a layer that comes in late, not a crossfade
  exponential = function(x) return 10 ^ (-48 * (1 - x) / 20) end,
}
M.Names = { "equal_power", "linear", "s-curve", "exponential" }
M.Curve = "equal_power"         -- the default

function M.fade(x, curve)
  if not (x > 0) then return 0 end      -- (nor NaN)
  if x >= 1 then return 1 end
  local fn = type(curve) == "function" and curve or M.Curves[curve or M.Curve]
  return (fn or M.Curves[M.Curve])(x)
end

function M.range(v, low, high, width, curve, first, last)
  if width <= 0 then return v >= low and v <= high and 1 or 0 end
  local gain = 1
  if low > (first or 0) then gain = M.fade((v - low + 0.5) / width + 0.5, curve) end
  if high < (last or 127) then gain = gain * M.fade((high + 0.5 - v) / width + 0.5, curve) end
  return gain
end

function M.gains(fn)
  local t, all = ffi.new("float[128]"), true
  for v = 0, 127 do
    local ok, gain = pcall(fn, v)
    if not ok then return nil, tostring(gain) end
    if type(gain) ~= "number" or gain ~= gain then
      return nil, ("the gain of %d: %s: not a number"):format(v, tostring(gain))
    end
    gain = gain < M.Least and 0 or gain > 1 and 1 or gain
    t[v] = gain
    all = all and gain == 1
  end
  if all then return nil end
  return t
end

return M
