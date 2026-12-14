-- curves.lua: a parameter follows a curve in the audio loop (src/audio/curves.h).
--
--   local slot = curves.play {
--       target = "cutoff", tg = 1,                -- tg: per-TG targets
--       points = { { 0, 0.2 }, { 500, 0.9 }, { 1000, 0.2 } },  -- { ms, value }
--       interp = "cubic",                         -- "step", "linear", "cubic"
--       loop = true,                              -- else it holds the last value
--   }
--   curves.stop(slot [, keep])   stop it; the setting is applied again
--                                unless keep
--   curves.state(slot)           "running", "ended" or nil; value; time (ms)
--   curves.setting(target, tg)   the setting, in the curve's range
--   curves.applied(target, tg)   the value applied now (nil if unknown)
--   curves.eval(points, interp, loop, ms)   a curve's value at a time
--   curves.release(name), curves.stop_all()
--   curves.target_id(target, tg)  C++'s ids of a target (for modmatrix.lua)
--   curves.claim(owner)           a free slot, marked as the owner's until
--                                 stopped (nil if none)
--
-- Targets and their ranges: cutoff, resonance, volume, pan, reverb_send,
-- delay_send (per TG), master_volume: 0..1; pitch_bend (per TG): -1..1;
-- detune (per TG): cents, -99..99; any effect parameter by its path,
-- "reverb.level", "eq.low_gain", "dattorro.predelay" (fx.lua): in its own
-- units. The curve runs once per audio buffer (a few ms); levels are
-- smoothed within the buffer. It sets the target, not
-- the setting: the menus show the setting, and MIDI or the menus may
-- overwrite the target until the next buffer. A cubic curve passes through
-- the points and may overshoot between them: values are clamped.
--
-- Up to 16 curves (slots 1..16) run at a time; play uses a free slot
-- unless spec.slot is given (that one is replaced). A curve belongs to the
-- script that started it (hooks.owner_now): unloading the
-- script stops it. System Reset and a full reset stop every curve.

local ffi = require "ffi"
local hooks = require "hooks"
local native = require "native"

local M = {}

M.Slots = 16
M.MaxPoints = 64

-- The targets, from C++ (CCurves::TTarget): M.Targets[name] = id, and
-- M.TargetInfo[id] = { name, min, max, per_tg } (the range in the curve's
-- units; an effect parameter's is its own: nil). M.TargetFX: an effect
-- parameter, tg effect * 256 + parameter.
M.Targets, M.TargetInfo = {}, {}
do
	local info = ffi.new("md_target_info")
	local id = 1
	while native.md_curve_target_info(id, info) ~= 0 do
		local name = ffi.string(info.name)
		local lo, hi = tonumber(info.min), tonumber(info.max)
		if name == "fx" then
			M.TargetFX = id
		else
			M.Targets[name] = id
		end
		M.TargetInfo[id] = { name = name, min = hi == hi and lo or nil,
				     max = hi == hi and hi or nil, per_tg = info.per_tg ~= 0 }
		id = id + 1
	end
end
M.Interp = { step = native.constants.CurveStep, linear = native.constants.CurveLinear,
	     cubic = native.constants.CurveCubic }

local owners = {}		-- [slot] = owner, for the slots Lua started

local function arrays(points)
	local n = #points
	if n < 1 or n > M.MaxPoints then return nil end
	local times, values = ffi.new("float[?]", n), ffi.new("float[?]", n)
	for i, p in ipairs(points) do
		times[i - 1], values[i - 1] = p[1], p[2]
	end
	return n, times, values
end

-- The target's id and the tg C++ is given (the engine's TG index; an
-- effect parameter's ids), or nil
local function target_id(target, tg)
	if type(target) == "number" then return target, (tg or 1) - 1 end
	if M.Targets[target] then return M.Targets[target], (tg or 1) - 1 end
	local e, p = tostring(target):match("^([%w_]+)%.([%w_]+)$")
	local effect, param = require("fx").find(e, p)
	if param then return M.TargetFX, effect.id * 256 + param.id end
end

M.target_id = target_id

function M.state(slot)
	local value, time = ffi.new("float[1]"), ffi.new("float[1]")
	local s = native.md_curve_state(slot - 1, value, time)	-- (C++'s from 0)
	if s == 0 then return nil end
	return s == 1 and "running" or "ended", value[0], time[0]
end

local function free_slot()
	for slot = 1, M.Slots do
		if owners[slot] == nil and not M.state(slot) then return slot end
	end
end

function M.claim(owner)
	local slot = free_slot()
	if slot then owners[slot] = owner end
	return slot
end

-- Returns the slot, or nil and the error
function M.play(spec)
	local target, tg = target_id(spec.target, spec.tg)
	if not target then return nil, "unknown target: " .. tostring(spec.target) end
	local interp = M.Interp[spec.interp or "linear"]
	if not interp then return nil, "unknown interpolation: " .. tostring(spec.interp) end
	local n, times, values = arrays(spec.points or {})
	if not n then return nil, ("1 to %d points"):format(M.MaxPoints) end
	local slot = spec.slot or free_slot()
	if not slot then return nil, "no free curve" end
	if native.md_curve_start(slot - 1, target, tg, interp, spec.loop and 1 or 0,
				 n, times, values) == 0 then
		return nil, "bad curve (times from 0, ascending; numbers)"
	end
	owners[slot] = hooks.owner_now() or false
	return slot
end

function M.stop(slot, keep)
	owners[slot] = nil
	return native.md_curve_stop(slot - 1, keep and 0 or 1) ~= 0
end

function M.release(owner)
	for slot, o in pairs(owners) do
		if o == owner then M.stop(slot) end
	end
end

function M.stop_all()
	for slot = 1, M.Slots do
		owners[slot] = nil
		native.md_curve_stop(slot - 1, 1)
	end
end

local function number(v)
	return v == v and v or nil		-- NAN: nil
end

function M.setting(target, tg)
	local id, t = target_id(target, tg)
	return number(native.md_curve_target(id or 0, t or 0, 0))
end

function M.applied(target, tg)
	local id, t = target_id(target, tg)
	return number(native.md_curve_target(id or 0, t or 0, 1))
end

function M.eval(points, interp, loop, ms)
	local n, times, values = arrays(points)
	if not n then return nil end
	return native.md_curve_eval(M.Interp[interp or "linear"] or 1, loop and 1 or 0,
				    n, times, values, ms)
end

-- A script's curves go when it is unloaded; System Reset stops every one
-- (the settings apply again)
hooks.on_release("curves", M.release, M.stop_all)

return M
