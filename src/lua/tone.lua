-- tone.lua: what a TG's notes go through together, in every synth core, after the overdrive and
-- the volume (the host's, perffile.lua): the filter and the compressor. The DX7's were first; every other has the same, under the same names, unless its
-- description says tone = false (the C++'s: audio/tgtone.h). Data only, and the menus. It needs no kernel.
--
--   tone.has(spec)         whether a core has them
--   tone.rows(spec)        its settings of a TG that they are (none: an empty list): rows as perffile.lua's,
--                          with after (the setting that they come after there) and tone = true
--   tone.Names             the names that they have in a file: { cutoff = true, filter = true, ... }
--   tone.setting(spec, path)   whether path is one of the core's
--   tone.menus(layout, spec)   its items in the menus (menu/layout.lua)
--
-- In a file the DX7's are beside the host's settings, where lua-1.6 has them; another core's are in its
-- own table: core = { pad = { cutoff = 60 } }. So neither is ever taken for the other's (synthcore.lua).
-- Everywhere else, in a menu, a CC, a route, a script, OSC, they are "cutoff" on each, and a TG that goes
-- from one synth to the other keeps them, as it keeps its volume; the compressor's switch, if nobody has
-- turned it, goes to what the new one has (on for the DX7, off for the others). (A filter of the voice's own, each
-- note's, is another thing: "voice.filter.cutoff".)

local M = {}

-- (their ranges are the engine's too: core/tgparam.h)
local Rows = {
  { after = "overdrive",
    { "cutoff", "number", 99, min = 0, max = 99 },
    { "resonance", "number", 0, min = 0, max = 99 },
    { "filter.mode", "choice", "classic", choices = { "classic", "svf", "ladder" }, doc = "the filter: \"classic\" (the OB-Xd's 4-pole lowpass, as before), \"svf\" (a state-variable filter whose resonance is held by the level) or \"ladder\" (four poles with a saturator in the resonance loop); cutoff and resonance work alike in each" },
    { "filter.drive", "number", 0, min = 0, max = 99, doc = "svf and ladder: how hard the resonance (svf) or the input (ladder) saturates; 0: linear, but for the top steps of resonance" },
    { "filter.output", "choice", "lowpass", choices = { "lowpass", "bandpass", "highpass", "notch" }, doc = "svf: its output" },
    { "filter.poles", "number", 4, min = 1, max = 4, doc = "ladder: its slope, 6 dB an octave a pole" },
  },
  { after = "delay_ms",
    { "compressor.enabled", "bool", true, doc = "the TG's compressor (Synth_Dexed's): on or off (an older file's compressor = true or false is read as this)" },
    { "compressor.pre_gain", "number", 0, min = -24, max = 24, doc = "dB before it" },
    { "compressor.threshold", "number", -20, min = -60, max = 0, doc = "dBFS: compression starts above it" },
    { "compressor.ratio", "number", 5, min = 1, max = 20, doc = "dB in for each dB out above the threshold (1: none)" },
    { "compressor.attack", "number", 5, min = 1, max = 1000, doc = "ms, its time constant down" },
    { "compressor.release", "number", 200, min = 10, max = 5000, doc = "ms, and up" },
  },
}

M.Names = {}
for _, rows in ipairs(Rows) do
  for _, row in ipairs(rows) do M.Names[row[1]:match("^[^.]+")] = true end
end

function M.has(spec) return spec.tone ~= false end

function M.rows(spec)
  local list = {}
  for _, rows in ipairs(M.has(spec) and Rows or {}) do
    for _, row in ipairs(rows) do
      local r = { after = rows.after, tone = true }
      for k, v in pairs(row) do r[k] = v end
      -- (the DX7's files that do not say have it on, since lua-1.0; those of any other core are of before
      -- it had one, or say)
      if row[1] == "compressor.enabled" then r[3] = spec.bare == true end
      list[#list + 1] = r
    end
  end
  return list
end

function M.setting(spec, path)
  for _, row in ipairs(M.rows(spec)) do if row[1] == path then return true end end
  return false
end

function M.menus(L, spec)
  if not M.has(spec) then return end
  local F, Looks, Menus = L.Format, L.Looks, L.Menus
  L.insert(Menus.tg, "overdrive", { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
           { "Filter", menu = "filter" })
  L.insert(Menus.tg, "delay_ms", { "Compressor", menu = "compressor" })
  L.insert(Menus.all_tgs, "detune", "cutoff", "resonance")
  L.insert(Menus.all_tgs, "delay_send", { "Compressor", "compressor.enabled" })
  Menus.filter = { prefix = "tg{tg}.",
    { "Mode", "filter.mode" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
    { "Drive", "filter.drive" }, { "Output", "filter.output" }, { "Poles", "filter.poles" },
  }
  Menus.compressor = { prefix = "tg{tg}.compressor.",
    { "On", "enabled" }, { "Pre-gain", "pre_gain" }, { "Threshold", "threshold" },
    { "Ratio", "ratio" }, { "Attack", "attack" }, { "Release", "release" },
  }
  Looks["compressor.pre_gain"] = { format = F.db }
  Looks["compressor.threshold"] = { format = F.db }
  Looks["compressor.ratio"] = { format = F.ratio }
  Looks["compressor.attack"] = { format = F.ms }
  Looks["compressor.release"] = { step = 10, format = F.ms }
end

return M
