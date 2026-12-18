-- See perf-equiv.sh. Arguments: the repository, the work directory
local repo, work = arg[1], arg[2]
package.preload.lfs = function() return {} end
-- the C++ channel codes the old files held (CMIDIDevice::OmniMode, Disabled)
package.preload.native = function() return { constants = { ChannelOmni = 16, ChannelDisabled = 17 },
  md_voice_byte_max = function() return 127 end, md_op_ext_max = function() return 255 end } end

-- The old loader and its parser
package.path = work .. "/old/?.lua"
local old = require "perf"
local properties = require "properties"
package.loaded.perf, package.loaded.properties = nil, nil

-- The new one
package.path = repo .. "/src/lua/?.lua"
local new = require "perffile"
local datafile = require "datafile"
-- ini2lua.py writes a voice as hex, where MiniDexed writes a voice table
require("patch").text = function() return nil end

local TGs = 16
local bit = require "bit"

-- Each old TG setting from a TG in the new form, as the old loader had it
-- in memory; and what the old value is meant to become (numbers kept to
-- the new ranges, a target's three bits, a mode 0 or 1)
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function ranged(path, delta)
  delta = delta or 0
  local s = new.by_path[path]
  return function(tg) return new.lookup(tg, path) + delta end,
         function(v) return clamp(v, s.min + delta, s.max + delta) end
end
local function flag(path)
  return function(tg) return new.lookup(tg, path) and 1 or 0 end,
         function(v) return v ~= 0 and 1 or 0 end
end
local function target(c)
  return function(tg)
    local t = tg[c]
    return (t.pitch and 1 or 0) + (t.amplitude and 2 or 0) + (t.eg_bias and 4 or 0)
  end, function(v) return bit.band(v, 7) end
end
local function same_value(path, f)
  return function(tg) return f and f(new.lookup(tg, path)) or new.lookup(tg, path) end,
         function(v) return v end
end
local Old = {
  BankNumber = { ranged("bank", -1) }, VoiceNumber = { ranged("voice", -1) },
  MIDIChannel = { same_value("channel", function(v) return require("channels").engine(v) end) },
  Volume = { ranged "volume" }, Pan = { ranged "pan" }, Detune = { ranged "detune" },
  Cutoff = { ranged "cutoff" }, Resonance = { ranged "resonance" },
  NoteLimitLow = { ranged "note_low" }, NoteLimitHigh = { ranged "note_high" },
  NoteShift = { ranged "note_shift" }, ReverbSend = { ranged "reverb_send" },
  PitchBendRange = { ranged "pitch_bend.range" }, PitchBendStep = { ranged "pitch_bend.step" },
  PortamentoMode = { same_value("portamento.mode", function(v) return v == "full_time" and 1 or 0 end),
         function(v) return v ~= 0 and 1 or 0 end },
  PortamentoGlissando = { flag "portamento.glissando" },
  PortamentoTime = { ranged "portamento.time" },
  VoiceData = { same_value "voice_data" }, MonoMode = { same_value "mono" },
  ModulationWheelRange = { ranged "mod_wheel.range" }, ModulationWheelTarget = { target "mod_wheel" },
  FootControlRange = { ranged "foot_control.range" }, FootControlTarget = { target "foot_control" },
  BreathControlRange = { ranged "breath_control.range" }, BreathControlTarget = { target "breath_control" },
  AftertouchRange = { ranged "aftertouch.range" }, AftertouchTarget = { target "aftertouch" },
}
local kinds = {}
for _, s in ipairs(old.global_settings) do kinds[s[1]] = s end

-- The old globals from the new form: the compressor is each TG's (TG 1's
-- here), the reverb's are 0..1 in effects.reverb (left out: the old default)
local Reverb = {
  ReverbSize = { "size", 70 }, ReverbHighDamp = { "high_damp", 50 },
  ReverbLowDamp = { "low_damp", 50 }, ReverbLowPass = { "low_pass", 30 },
  ReverbDiffusion = { "diffusion", 65 }, ReverbLevel = { "level", 99 },
}
local function legacy(p, name)
  local r = p.effects and p.effects.reverb or {}
  if name == "CompressorEnable" then return p.tg[1].compressor.enabled end
  if name == "ReverbEnable" then return r.enabled ~= false end
  local g = Reverb[name]
  local v = r[g[1]]
  return v and math.floor(v * 99 + 0.5) or g[2]
end
local files, failed, same, allowed, skipped, serialized = 0, 0, 0, 0, 0, 0
for ini in io.lines(work .. "/list") do
  files = files + 1
  local lua = ini:gsub("%.[iI][nN][iI]$", ".lua")
  local po, hco = old.load(ini, TGs)
  local text = datafile.read(lua)
  if not po then
    -- the old version did not load it: no conversion either
    if text then
      failed = failed + 1
      print(("%s: not loaded before, but converted"):format(ini))
    else
      skipped = skipped + 1
    end
  elseif not text then
    failed = failed + 1
    print(("%s: loaded before, but not converted"):format(ini))
  else
    local pn, hcn = new.load(lua, TGs)
    local raw = properties.load(ini).props
    if hco ~= hcn then
      failed = failed + 1
      print(("%s: has_channels old %s, new %s"):format(ini, tostring(hco), tostring(hcn)))
    end
    local function compare(name, key, want, got, intended)
      local s = kinds[name]
      if want == got then
        same = same + 1
      elseif raw[key] == "" and not (s and s[3] == "string") and name ~= "VoiceData" then
        allowed = allowed + 1   -- empty: the default
      elseif intended and intended(want) == got then
        allowed = allowed + 1   -- kept to the new range
      else
        failed = failed + 1
        print(("%s: %s: old %s, new %s"):format(ini, key, tostring(want), tostring(got)))
      end
    end
    for t = 0, TGs - 1 do
      for name in pairs(po.tg[t]) do
        local o = assert(Old[name], name)
        compare(name, name .. (t + 1), po.tg[t][name], o[1](pn.tg[t + 1]), o[2])
      end
    end
    for _, s in ipairs(old.global_settings) do
      compare(s[1], s[1], po[s[1]], legacy(pn, s[1]))
    end

    -- The conversion is what MiniDexed would write
    local root = new.run(text, lua)
    local body = text:match("^(.-\n}\n)")
    if new.serialize(pn, #root.tg) ~= body then
      failed = failed + 1
      print(("%s: not as perf.serialize writes it"):format(lua))
    else
      serialized = serialized + 1
    end
  end
end
print(("%d files: %d settings the same, %d changed as intended (empty numbers, kept to range), %d different; %d not loaded before (nor converted); %d written as perf.serialize does")
  :format(files, same, allowed, failed, skipped, serialized))
os.exit(failed == 0 and 0 or 1)
