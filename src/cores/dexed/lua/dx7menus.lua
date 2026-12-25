-- dx7menus.lua (the core dexed): the menus of the DX7's voice, and of the TG's
-- filter, overdrive and compressor, in menu/layout.lua.

local voices = require "voices"
local waves = require "waves"
local util = require "util"

-- M: layout.lua's table (its Format, Looks and Menus, to add to)
return function(M)
  local F = M.Format
  local names, choice = M.names, M.choice
  local to_note = util.note_name

  -- the voice parameters' formats (voices.lua's fields name them)
  F.algorithm = function(v)               -- (33-128: a script's, with its name)
    local name = v > 32 and package.loaded.algorithms and package.loaded.algorithms.name(v)
    return name and ("%d %s"):format(v, name) or tostring(v)
  end
  F.lfo_wave = choice(voices.Waves, 1)     -- (Waves[0]: triangle)
  F.breakpoint = function(v) return to_note(v + 21) end        -- (0: A-1)
  F.curve = choice(voices.Curves, 1)
  F.osc_mode = names { "Ratio", "Fixed" }
  F.op_wave = function(i)                 -- (by its place in the list)
    local w = waves.List[i]
    return w and (w.label or tostring(w.id)) or tostring(i)
  end
  F.freq_system = names { "DX7", "TX81Z Ratio", "TX81Z Fixed" }
  F.eg_shift = names { "Off", "48dB", "24dB", "12dB" }
  F.peg_range = names { "8 Oct", "2 Oct", "1 Oct", "1/2 Oct" }
  F.key_curve = function(v) return v == 0 and "DX7" or "Curve " .. v end   -- (synth.key_curve)

  -- An operator's frequency (a format of coarse and fine: get(name) gives
  -- the operator's other parameters): its ratio, or its fixed frequency
  local FixedMultiplier = { [0] = 1, 10, 100, 1000 }
  function F.op_coarse(v, get)
    if get("mode") == 0 then return v == 0 and "0.50" or v .. ".00" end
    return tostring(FixedMultiplier[v % 4])
  end
  function F.op_fine(v, get)                      -- (a half rounds up: 0.605 is 0.61)
    local coarse = get("coarse")
    if get("mode") == 0 then
      return ("%.2f"):format((coarse == 0 and 0.5 or coarse) * (1 + v / 100) + 1e-9)
    end
    return ("%.3fHz"):format(FixedMultiplier[coarse % 4] * 1.023293 ^ v + 1e-9)
  end
  -- The TX81Z's (tx81z.lua), as its system is set: a ratio unless fixed
  local function tx81z_text(get)
    local tx81z = require "tx81z"
    local fixed = get("tx81z.mode") == tx81z.System.fixed
    local x = tx81z.frequency(fixed and tx81z.System.fixed or tx81z.System.ratio,
            get("tx81z.coarse"), get("tx81z.fine"), get("tx81z.range"))
    return fixed and ("%dHz"):format(x) or ("%.2f"):format(x)
  end
  function F.tx81z_freq(_, get) return tx81z_text(get) end
  function F.tx81z_range(v, get) return v .. " " .. tx81z_text(get) end

  -- An operator's wave parameter (slot 1 or 2): the range and the name its
  -- wave gives it
  local wave_params = setmetatable({}, { __mode = "k" })  -- [a wave's parameter] = its p
  local function wave_param(slot)
    return function(p, _, _, get)
      local prm = waves.param(waves.find(get "wave"), slot)
      if not prm then return p end
      local wp = wave_params[prm]
      if not wp then
        wp = { min = prm.min or 0, max = prm.max, step = 1, label = prm.label }
        wave_params[prm] = wp
      end
      return wp
    end
  end

  local Looks = M.Looks
  Looks.overdrive = { format = F.db }
  Looks["compressor.pre_gain"] = { format = F.db }
  Looks["compressor.threshold"] = { format = F.db }
  Looks["compressor.ratio"] = { format = F.ratio }
  Looks["compressor.attack"] = { format = F.ms }
  Looks["compressor.release"] = { step = 10, format = F.ms }
  Looks["op.wave"] = {                       -- (stepped through waves.List: scripts may add some)
    range = function(p)
      p.min, p.max = 1, #waves.List
      return p
    end,
    to_number = function(id) return waves.index_of(id) or 1 end,
    from_number = function(i) return waves.List[i] and waves.List[i].name end,
  }
  Looks["op.p1"] = { range = wave_param(1) }
  Looks["op.p2"] = { range = wave_param(2) }

  -- Voice names that mean an empty slot (the program steps pass over them)
  M.EmptyVoices = {
    ["EMPTY     "] = true, ["          "] = true,
    ["----------"] = true, ["~~~~~~~~~~"] = true,
  }

  local Menus = M.Menus
  M.insert(Menus.tg, "detune", { "Overdrive", "overdrive" }, { "Cutoff", "cutoff" },
           { "Resonance", "resonance" }, { "Filter", menu = "filter" })
  M.insert(Menus.tg, "polyphony", { "Phase", "phase" })
  M.insert(Menus.tg, "delay_ms", { "Compressor", menu = "compressor" })
  M.insert(Menus.all_tgs, "detune", "cutoff", "resonance")
  M.insert(Menus.all_tgs, "delay_send", { "Compressor", "compressor.enabled" })
  M.insert(Menus.all_tgs, nil, "phase")
  Menus.filter = { prefix = "tg{tg}.",
    { "Mode", "filter.mode" }, { "Cutoff", "cutoff" }, { "Resonance", "resonance" },
    { "Drive", "filter.drive" }, { "Output", "filter.output" }, { "Poles", "filter.poles" },
  }
  Menus.compressor = { prefix = "tg{tg}.compressor.",
    { "On", "enabled" }, { "Pre-gain", "pre_gain" }, { "Threshold", "threshold" },
    { "Ratio", "ratio" }, { "Attack", "attack" }, { "Release", "release" },
  }
  -- (the voice editor's names are voices.lua's fields')
  Menus.edit_voice = { prefix = "tg{tg}.voice.",
    { "OP1", menu = "operator", param = 1 }, { "OP2", menu = "operator", param = 2 },
    { "OP3", menu = "operator", param = 3 }, { "OP4", menu = "operator", param = 4 },
    { "OP5", menu = "operator", param = 5 }, { "OP6", menu = "operator", param = 6 },
    "algorithm", "feedback", "pitch_eg.rate1", "pitch_eg.rate2", "pitch_eg.rate3", "pitch_eg.rate4",
    "pitch_eg.level1", "pitch_eg.level2", "pitch_eg.level3", "pitch_eg.level4", "osc_sync",
    "lfo.speed", "lfo.delay", "lfo.pitch_depth", "lfo.amp_depth", "lfo.sync", "lfo.wave",
    "pitch_mod_sens", "transpose", "random_pitch", "pitch_eg_range", "pitch_eg_velocity",
    { "Name", "@text", "voice_name" }, { "Store", "@store" }, { "Randomize", "@randomize", "voice" },
  }
  Menus.operator = { part = "OP%d", prefix = "tg{tg}.op{op}.",
    "level", "wave", "p1", "p2", "amount_velocity", "coarse", "fine", "detune", "mode",
    "tx81z.mode", "tx81z.coarse", "tx81z.fine", "tx81z.range", "eg_shift", "key_curve",
    "rate1", "rate2", "rate3", "rate4", "level1", "level2", "level3", "level4", "breakpoint",
    "left_depth", "right_depth", "left_curve", "right_curve", "rate_scaling", "amp_mod_sens",
    "velocity_sens", "on",
  }
end
