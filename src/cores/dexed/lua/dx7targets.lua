-- dx7targets.lua (the core dexed): what of a DX7 voice a CC, MIDI learn, a curve or
-- the matrix can move, for targets.lua.

local curves = require "curves"
local util = require "util"
local voices = require "voices"
local waves = require "waves"
-- Synth and patch are required where used: synth requires targets.lua, and the boot does
-- not load patch.

local floor = math.floor
local M = {}

local function S() return require "synth" end
local spread = require("targets").spread

-- A parameter of a TG's voice (core.voice_target)
function M.voice(name)
  local path = name:match("^voice%.(.+)$") or (name:match("^op[1-6]%.") and name)
  if not path then return nil end
  local op, f = S().voice_field(path)
  if not op then return nil end
  -- in a voice table's numbers (patch.lua: patch.Shift); a switch or a
  -- choice may be set by its name too ("op1.mode=fixed", "op2.wave=W5")
  local patch = require "patch"
  local shift = patch.Shift[f.kind] or 0
  local lo, hi = shift, voices.field_max(f) + shift
  local function byte_of(v)
    if type(v) == "number" then return util.clamp(floor(v + 0.5), lo, hi) - shift end
    if f.ext and f[1] == "wave" then
      local w = waves.find(v)
      return w and w.id
    end
    return patch.choice_byte(v, f.kind)
  end
  return { kind = "voice", per_tg = true, min = lo, max = hi, whole = true,
     key = op > 0 and "op." .. path:sub(5) or nil,
     part = op > 0 and { n = op, label = "OP" .. op, prefix = ("op%d."):format(op) } or nil,
     fixed = f.ext and f[1] == "wave",          -- (each change would lose P1 and P2)
     from_cc = function(v) return spread(v, 0, 127, lo, hi) end,
     get = function(tg) return S().voice_get(tg, path) + shift end,
     set = function(tg, v)
      local b = byte_of(v)
      if not b then return nil, ("%s: %s is not a value of it"):format(name, tostring(v)) end
      return S().voice_set(tg, path, b)
     end }
end

-- An operator's amount or level moved from the voice's (core.engine_target): opN.amount
-- (a wave's amount, -99 to 99: synth.amount_offset) and opN.gain (-99 to 99 steps of
-- 0.75 dB: synth.op_gain). host: targets.lua's curve_of and curve_value
function M.engine(name, host)
  local op, what = name:match("^op([1-6])%.(%a+)$")
  if what ~= "amount" and what ~= "gain" then op = nil end
  if not op then return nil end
  local apply = what == "amount" and S().amount_offset or S().op_gain
  op = tonumber(op)
  local c = host.curve_of(name, 1)
  local lo, hi = curves.TargetInfo[c.id].min, curves.TargetInfo[c.id].max     -- (C++'s)
  return { kind = "engine", per_tg = true, min = lo, max = hi, whole = true, curve = c,
     key = "op." .. what,
     from_cc = function(v) return spread(v, 0, 127, lo, hi) end,
     get = function(tg) return host.curve_value(c, tg, true) end,
     set = function(tg, v)
      if type(v) ~= "number" then return nil, name .. ": a number" end
      apply(tg, op, util.clamp(floor(v + 0.5), lo, hi))
      return true
     end }
end

return M
