-- curves.lua: a parameter follows a curve in the audio loop (src/audio/curves.h).
--
--   local slot = curves.play {
--       target = "cutoff", tg = 1,                -- or target = "tg1.cutoff"
--       points = { { 0, 20 }, { 500, 90 }, { 1000, 20 } },  -- { ms, value }
--       interp = "cubic",                         -- "step", "linear", "cubic"
--       loop = true,                              -- else it holds the last value
--   }
--   curves.stop(slot [, keep])   stop it; the setting is applied again
--                                unless keep
--   curves.state(slot)           "running", "ended" or nil; value (a
--                                claimed slot's: the engine's units); time (ms)
--   curves.setting(target, tg)   the target's setting
--   curves.applied(target, tg)   the value applied now (nil if unknown)
--   curves.eval(points, interp, loop, ms)   a curve's value at a time
--                                (nil and why: an unknown interp, or no
--                                points)
--   curves.value(id, tg, arg, scale, applied)   a target's setting (or the
--                                value applied now) by its curve form
--                                (targets.curve's), in its own units; nil
--                                if unknown
--   curves.release(name), curves.stop_all()   those of a script; every one, but for the slots
--                                claimed (the modulation matrix's, which would not know)
--   curves.claim(owner)           a free slot, marked as the owner's until
--                                 stopped (nil if none)
--
-- A target is named as everywhere else (targets.lua), and its values are
-- in its own units, as a performance file has them: any numeric TG
-- setting the engine takes (core/tgparam.h: cutoff, resonance,
-- reverb_send, delay_send 0-99; volume, pan 0-127; detune in cents, -99
-- to 99; portamento.time, pitch_bend.range, mod_wheel.range ...; not
-- polyphony: each change would end notes), pitch_bend (-1 to 1),
-- op1.amount to op6.amount (-99 to 99) and op1.gain to op6.gain (-99 to 99, 0.75 dB steps), op1.pitch to op6.pitch (-48 to 48 semitones) per
-- TG; master_volume (0-127); any effect parameter, "reverb.level",
-- "eq.low_gain" (dB), "dattorro.predelay" (ms). A per-TG target needs its
-- TG: tg = 2, or in the name ("tg2.pan"); a curve moves one TG (a
-- modulation route can move several). A setting whose steps are whole
-- (portamento.time) moves in them. A parameter of a voice too, of a synth
-- that describes them (not the DX7's: synthcore.lua). Other targets (a DX7 voice's parameter, a
-- switch, a choice, note_shift) have no audio-rate form: a curve cannot move
-- them (a modulation route can: modmatrix.lua).
--
-- The curve runs once per audio buffer (a few ms); levels are smoothed
-- within the buffer. It sets the target, not the setting: the menus show
-- the setting, and MIDI or the menus may overwrite the target until the
-- next buffer, or for good once the curve has ended. A cubic curve passes
-- through the points and may overshoot between them: values are clamped.
--
-- Up to curves.Slots curves (256) run at a time; play uses a free slot
-- unless spec.slot is given (that one is replaced: one's own, or a free
-- one). A slot stays its curve's until curves.stop, an ended one too (its
-- target holds the last value until then). A curve belongs to the
-- script that started it (hooks.owner_now): unloading the
-- script stops it. System Reset and a full reset stop every curve.

local ffi = require "ffi"
local hooks = require "hooks"
local native = require "native"
-- Targets is required where used: it requires this module.

local M = {}

M.Slots = native.constants.CurveSlots    -- (CCurves::MaxCurves)
M.MaxPoints = native.constants.CurveMaxPoints   -- (CCurves::MaxPoints)

-- The engine's targets (CCurves::TTarget), in the engine's units (0 to
-- 1 for master_volume): M.Targets[name] = id, and M.TargetInfo[id] = {
-- name, min, max, per_tg } (a TG or effect parameter's range is its own:
-- nil). M.TargetTGParam: a TG parameter, M.TargetFX: an effect parameter,
-- M.TargetVoiceParam: a parameter of a TG's voice (targets.lua names them).
M.Targets, M.TargetInfo = {}, {}
do
  local info = ffi.new("md_target_info")
  local id = 1
  while native.md_curve_target_info(id, info) ~= 0 do
    local name = ffi.string(info.name)
    local lo, hi = tonumber(info.min), tonumber(info.max)
    if name == "fx" then
      M.TargetFX = id
    elseif name == "tg_param" then
      M.TargetTGParam = id
    elseif name == "voice_param" then
      M.TargetVoiceParam = id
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

local owners = {}               -- [slot] = owner, for the slots Lua started
local scales = {}               -- [slot] = its target's scale (M.state's values)
local moves = {}                -- [slot] = { target, tg, arg }, what its curve moves
local claimed = {}              -- [slot] = true: a module's (M.claim)

local function arrays(points, scale)
  local n = #points
  if n < 1 or n > M.MaxPoints then return nil end
  scale = scale or 1
  local times, values = ffi.new("float[?]", n), ffi.new("float[?]", n)
  for i, p in ipairs(points) do
    times[i - 1], values[i - 1] = p[1], p[2] / scale
  end
  return n, times, values
end

-- A target (targets.lua's name, and tg for a per-TG one): its curve's
-- id, its TG (0: none), the engine's argument and the scale (own units = the curve's *
-- scale); or nil and why
local found = {}                        -- [name] = targets.find's (they do not change)
local function resolve(target, tg)
  local targets = require "targets"
  local t, err = found[target], nil
  if not t then
    t, err = targets.find(target)
    if not t then return nil, err end
    found[target] = t
  end
  t, err = targets.at(t, t.tg or tg)
  if not t then return nil, err end
  if not t.curve then
    return nil, tostring(target) .. ": not moved at audio rate (a modulation route can move it)"
  end
  if t.per_tg then
    tg = t.tg or tg
    if type(tg) ~= "number" then
      return nil, ("%s: a curve moves one TG: say which (tg = 2, or \"tg2.%s\")")
        :format(tostring(target), t.name)
    end
  end
  return require("targets").curve(t, tg)
end

local value, time = ffi.new("float[1]"), ffi.new("float[1]")    -- (M.state's, once)
function M.state(slot)
  local s = native.md_curve_state(slot, value, time)
  if s == 0 then return nil end
  return s == 1 and "running" or "ended", value[0] * (scales[slot] or 1), time[0]
end

local function free_slot()
  for slot = 1, M.Slots do
    if owners[slot] == nil and not M.state(slot) then return slot end
  end
end

function M.claim(owner)
  local slot = free_slot()
  if slot then owners[slot], scales[slot], claimed[slot] = owner, nil, true end
  return slot
end

-- Returns the slot, or nil and the error
function M.play(spec)
  local target, tg, arg, scale = resolve(spec.target, spec.tg)
  if not target then return nil, tg end
  local interp = M.Interp[spec.interp or "linear"]
  if not interp then return nil, "unknown interpolation: " .. tostring(spec.interp) end
  local n, times, values = arrays(spec.points or {}, scale)
  if not n then return nil, ("1 to %d points"):format(M.MaxPoints) end
  local owner = hooks.owner_now() or false
  local slot = spec.slot or free_slot()
  if not slot then return nil, "no free curve" end
  if owners[slot] ~= nil and owners[slot] ~= owner then
    return nil, ("curve %s is %s's"):format(tostring(slot), tostring(owners[slot] or "MiniDexed"))
  end
  -- (the slot's curve before moved something else: that goes back to its setting)
  local before = moves[slot]
  if before and (before[1] ~= target or before[2] ~= tg or before[3] ~= arg) then native.md_curve_stop(slot, 1) end
  if native.md_curve_start(slot, target, tg, arg, interp, spec.loop and 1 or 0,
         n, times, values) == 0 then
    return nil, "bad curve (times from 0, ascending; numbers)"
  end
  owners[slot], scales[slot], moves[slot] = owner, scale, { target, tg, arg }
  return slot
end

function M.stop(slot, keep)
  owners[slot], claimed[slot], moves[slot] = nil, nil, nil
  return native.md_curve_stop(slot, keep and 0 or 1) ~= 0
end

function M.release(owner)
  for slot, o in pairs(owners) do
    if o == owner then M.stop(slot) end
  end
end

function M.stop_all()
  for slot = 1, M.Slots do
    if not claimed[slot] then M.stop(slot) end
  end
end

local function number(v)
  return v == v and v or nil            -- NAN: nil
end

function M.value(id, tg, arg, scale, applied)
  local v = number(native.md_curve_target(id, tg, arg, applied and 1 or 0))
  return v and v * scale
end

local function read(target, tg, applied)
  local id, ctg, arg, scale = resolve(target, tg)
  if not id then return nil end
  return M.value(id, ctg, arg, scale, applied)
end

function M.setting(target, tg) return read(target, tg, false) end
function M.applied(target, tg) return read(target, tg, true) end

function M.eval(points, interp, loop, ms)
  local i = M.Interp[interp or "linear"]
  if not i then return nil, "unknown interpolation: " .. tostring(interp) end
  local n, times, values = arrays(points)
  if not n then return nil, ("1 to %d points"):format(M.MaxPoints) end
  return native.md_curve_eval(i, loop and 1 or 0, n, times, values, ms)
end

-- A script's curves go when it is unloaded; System Reset stops every one
-- (the settings apply again; the matrix is made again after: modmatrix.lua)
hooks.on_release("curves", M.release, function()
  for slot = 1, M.Slots do M.stop(slot) end
end)

return M
