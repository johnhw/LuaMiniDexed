-- core.lua (the core dexed): the DX7's engine, Synth_Dexed, for the rest of the Lua.
--
-- What a synth core's core.lua has, and why, is in src/cores/README.md. The host's
-- modules require this one and none of the others here: voices, voices_rom, waves,
-- algorithms, tx81z and patch (a voice's form, its banks and tables), and
-- dx7voice, dx7sysex, dx7menus and dx7targets (what they add to the host's).
-- The host tools load it too (perffile.lua), and the boot, first: the others are
-- required where they are used.

local util = require "util"

local M = {}

M.Name = "dexed"
M.MaxBank = 16384               -- the highest voice bank (voices.lua: 14 bits of bank select, from 1)
M.PerBank = 32                  -- a bank's voices
M.NameSize = 10                 -- a voice name's letters

-- The performance's settings that are the core's (perffile.lua's rows), each group
-- after a row of the host's (none: last)
M.TGRows = {
  { after = "detune",
    { "overdrive", "number", 0, min = 0, max = 60, doc = "dB of gain into a warm saturation, on the TG's notes together, before its volume and filter; the level is made up again; 0: off" },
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
  { after = "polyphony",
    { "phase", "choice", "random", choices = { "random", "sync" }, doc = "where each note's oscillators start: \"random\", a random phase (at zero if the voice has oscillator key sync on); \"sync\", at zero, as with key sync, so TGs playing one note together (a unison) start in phase" },
  },
  {
    { "voice_data", "string", "", doc = "the voice itself: a voice table (docs/configuring.md; a save writes one) or 156 hex bytes (\"5F 1D 14 ...\"); empty: the bank's voice" },
    { "ops", "ops", {}, doc = "the operators' extension, those that have one: { [3] = { wave = \"W5\", eg_shift = 24 } } (docs/configuring.md, Operator waves: wave, tx81z, eg_shift, ...); empty: the voice's own (its bank's sidecar's)" },
    { "ops_on", "number", 63, min = 0, max = 63, doc = "the operators that play, a bit each as the DX7 has them: 32 OP1, 16 OP2, 8 OP3, 4 OP4, 2 OP5, 1 OP6 (63: all); a voice table's on fields set it (a save writes them there)" },
  },
}

-- What a CC does by default (midi.cc) that is the core's
M.CC = { [71] = "resonance", [74] = "cutoff" }

-- The kinds of value of its own in them: [kind] = fn(v) -> v, or nil if it is not one
M.check = {
  ops = function(v)             -- (the operators' extension, checked as the engine would take it)
    if type(v) ~= "table" or not require("patch").ops_to_ext(v) then return nil end
    return v
  end,
}

-- A TG's state that is the core's: [its key in synth.tgs[tg]] = the setting whose default
-- it starts at
M.StateKeys = { op_mask = "ops_on" }

-- Whether data is a voice as text (voices.from_hex; one as a save writes it is seen at
-- once: it is read again as it is loaded)
local function is_voice_text(data)
  if type(data) ~= "string" then return false end
  local voices = require "voices"
  if #data == voices.VoiceSize * 3 - 1 and not data:find("[^%x ]") and not data:find("%x%x%x")
     and not data:find("  ", 1, true) and data:find("^%x") and data:find("%x$")
     and not data:find(" %x ") then return true end
  return voices.from_hex(data) ~= nil
end

-- A TG as a performance file has it, for perffile.lua to read: a copy, if it is changed;
-- and what of its voice is not understood (perffile.parse's voice_kept)
function M.read_tg(file, where, warnings)
  local kept = {}
  local data = file.voice_data
  if data ~= nil and data ~= "" and type(data) ~= "table" and not is_voice_text(data) then
    kept.whole = { voice_data = data, ops = file.ops, ops_on = file.ops_on }
    warnings[#warnings + 1] = where .. "voice_data"
    file = util.copy(file)
    file.voice_data, file.ops, file.ops_on = nil, nil, nil
  elseif type(data) == "table" then    -- a voice table: as hex,
    -- its extension as ops, its operators on as ops_on
    local patch, voices = require "patch", require "voices"
    local v, ext = patch.from_table(data)
    local copy = {}
    for k, x in pairs(file) do copy[k] = x end
    copy.voice_data = nil
    if v then
      local names, unknown = patch.unknown_fields(data)
      for _, name in ipairs(names) do
        warnings[#warnings + 1] = ("%svoice_data.%s (not a voice's)"):format(where, name)
      end
      kept.voice = unknown
      copy.voice_data = util.hex(v, voices.VoiceSize)
      if v[voices.OpsOn] ~= voices.AllOps and file.ops_on == nil then copy.ops_on = v[voices.OpsOn] end
      if ext then
        if type(file.ops) == "table" and next(file.ops) ~= nil then
          warnings[#warnings + 1] = ("%svoice_data: its operators' extension is ignored (ops has one)"):format(where)
        else
          copy.ops = patch.ops_from_ext(ext)
        end
      end
    else
      warnings[#warnings + 1] = ("%svoice_data: %s"):format(where, ext)
      kept.whole = { voice_data = data, ops = file.ops, ops_on = file.ops_on }
      copy.ops, copy.ops_on = nil, nil
    end
    file = copy
  end
  if type(file.ops) == "table" and not kept.voice then  -- (beside a hex voice, or the bank's)
    local _, unknown = require("patch").unknown_fields({ ops = file.ops })
    kept.voice = unknown
  end
  for _, e in ipairs(kept.voice or {}) do
    if e.fields then
      warnings[#warnings + 1] = ("%svoice_data.ops[%d].wave (no wave %s: is its script loaded? A save keeps it)")
        :format(where, e.path[2], tostring(e.fields.wave))
    end
  end
  if type(file.compressor) == "boolean" then  -- an older file's: on or off
    local copy = { compressor = { enabled = file.compressor } }
    for k, x in pairs(file) do if k ~= "compressor" then copy[k] = x end end
    file = copy
  end
  if type(file.core) == "table" and file.core[M.Name] ~= nil then
    warnings[#warnings + 1] = ("%score.%s (not a setting)"):format(where, M.Name)
  end
  return file, kept
end

-- A TG's voice_data (156 hex bytes) as a voice table, its ops and ops_on
-- folded in (patch.text: only what differs from INIT VOICE), so a saved
-- voice can be read and edited by hand; as hex if it would not read back
-- the same. kept: what its file had in it that is not understood. hex: the text is
-- wanted quickly: hex, unless something is kept
function M.write_tg(list, indent, kept, hex)
  if hex and not kept then return end
  local voice, ops, on
  for _, item in ipairs(list) do
    if item[1] == "voice_data" then voice = item
    elseif item[1] == "ops" then ops = item
    elseif item[1] == "ops_on" then on = item end
  end
  if not voice or type(voice[2]) ~= "string" then return end
  local patch, voices = require "patch", require "voices"
  local ext = nil
  if ops then
    ext = patch.ops_to_ext(ops[2])
    if not ext then return end
  end
  -- (byte 155, the operators on: ops_on's, not the hex's)
  local hex = voice[2]:gsub("%s*%x%x%s*$", "") .. (" %02X"):format(on and on[2] or voices.AllOps)
  local source = patch.text(hex, ext, indent, kept)
  if not source then return end
  voice.source = source
  for i = #list, 1, -1 do
    if list[i] == ops or list[i] == on then table.remove(list, i) end
  end
end

-- The settings that are the voice: one value, voice_data, in the patch editor's JSON
-- (perfjson.lua), a voice table; nil if the TG has none (the bank's voice)
M.VoiceKeys = { voice_data = true, ops = true, ops_on = true }
function M.json_voice(tg)
  local patch, voices = require "patch", require "voices"
  local v = type(tg.voice_data) == "string" and voices.from_hex(tg.voice_data)
  if not v then return nil end
  v[voices.OpsOn] = tg.ops_on or voices.AllOps
  local ext = type(tg.ops) == "table" and next(tg.ops) ~= nil and patch.ops_to_ext(tg.ops) or nil
  return patch.to_table(v, ext)
end

-- Its parts in the host's modules
function M.voice(synth, host) return require "dx7voice"(synth, host) end
function M.sysex(midi, synth) return require "dx7sysex"(midi, synth) end
function M.menus(layout) return require "dx7menus"(layout) end
function M.voice_target(name) return require("dx7targets").voice(name) end
function M.engine_target(name, host) return require("dx7targets").engine(name, host) end

return M
