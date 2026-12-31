-- dx7.lua (the core dexed): what of the DX7 is not data (dexed.lua), for synthcore.lua: its
-- parts, each in a module of its own, required as it is asked for: the boot does not need
-- them all, and the host tools load this one with no kernel.
--
--   dx7store    a voice, kept as the DX7's bytes
--   dx7voice    the voice banks (.syx), and what scripts have: synth.voice_load, set_wave, ...
--   dx7sysex    Yamaha's SysEx
--   dx7library  what library.lua asks of the DX7's files
--   dx7menus    how its values show, in the menus
--
-- And here a TG's voice as a performance has it: a voice table or hex (voice_data), with
-- its operators' extension and the operators on beside it (ops, ops_on).

local keep = require "kept"
local util = require "util"

local M = {}

function M.store(params) return require("dx7store").new(params) end
function M.banks() return require("dx7voice").banks end
function M.api(synth, host) return require("dx7voice").api(synth, host) end
function M.live(tg, path, v) return require("dx7voice").live(tg, path, v) end
function M.feel(voice, name) return require("dx7voice").feel(voice, name) end
function M.sysex(midi, synth) return require "dx7sysex"(midi, synth) end
function M.menus(layout) return require "dx7menus"(layout) end
function M.library() return require "dx7library" end

-- The waves by name; scripts may add some
do
  local names, generation
  M.lists = { waves = { names = function()
    local waves = require "waves"
    if generation ~= waves.generation then
      names, generation = {}, waves.generation
      for i, w in ipairs(waves.List) do names[i] = w.name end
    end
    return names
  end } }
end

---------------------------------------------------------------------------
-- The voice in a performance file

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
local function read_tg(file, where, warnings)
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
  if type(file.core) == "table" and file.core.dexed ~= nil then
    warnings[#warnings + 1] = ("%score.%s (not a setting)"):format(where, "dexed")
  end
  return file, kept
end

-- The voice in the patch editor's JSON (perfjson.lua), a voice table; nil if the TG has
-- none (the bank's voice)
local function json_voice(tg)
  local patch, voices = require "patch", require "voices"
  local v = type(tg.voice_data) == "string" and voices.from_hex(tg.voice_data)
  if not v then return nil end
  v[voices.OpsOn] = tg.ops_on or voices.AllOps
  local ext = type(tg.ops) == "table" and next(tg.ops) ~= nil and patch.ops_to_ext(tg.ops) or nil
  return patch.to_table(v, ext)
end

-- out, a TG as a file is to have it (perffile.tg_table: its form), with its voice_data (156 hex bytes)
-- as a voice table, its ops and ops_on folded in (patch.short: only what differs from INIT VOICE),
-- so a saved voice can be read and edited by hand; as hex if it would not read back
-- the same, or if that is asked for and nothing is kept in it. kept: what its file had in it that is not understood
local function write_tg(out, tg, kept, form)
  if form == "json" then
    local voice = json_voice(tg)
    if voice then
      keep.merge(kept, voice)
      out.bank, out.voice, out.ops, out.ops_on, out.voice_data = nil, nil, nil, nil, voice
    end
    return
  end
  local on, ext = out.ops_on, nil
  if form == "hex" and not kept or type(out.voice_data) ~= "string" then return end
  if on and type(on) ~= "number" then return end     -- (a kept one: beside the voice, as it was)
  local patch, voices = require "patch", require "voices"
  if out.ops then
    ext = patch.ops_to_ext(out.ops)
    if not ext then return end
  end
  -- (byte 155, the operators on: ops_on's, not the hex's)
  local hex = out.voice_data:gsub("%s*%x%x%s*$", "") .. (" %02X"):format(on or voices.AllOps)
  local voice = patch.short(hex, ext, "      ", kept)
  if voice then out.voice_data, out.ops, out.ops_on = voice, nil, nil end
end

M.file = {
  rows = {
    { "voice_data", "string", "", doc = "the voice itself: a voice table (docs/configuring.md; a save writes one) or 156 hex bytes (\"5F 1D 14 ...\"); empty: the bank's voice" },
    { "ops", "ops", {}, doc = "the operators' extension, those that have one: { [3] = { wave = \"W5\", eg_shift = 24 } } (docs/configuring.md, Operator waves: wave, tx81z, eg_shift, ...); empty: the voice's own (its bank's sidecar's)" },
    { "ops_on", "number", 63, min = 0, max = 63, doc = "the operators that play, a bit each as the DX7 has them: 32 OP1, 16 OP2, 8 OP3, 4 OP4, 2 OP5, 1 OP6 (63: all); a voice table's on fields set it (a save writes them there)" },
  },
  check = {
    ops = function(v)           -- (the operators' extension, checked as the engine would take it)
      if type(v) ~= "table" or not require("patch").ops_to_ext(v) then return nil end
      return v
    end,
  },
  read = read_tg, write = write_tg, json = json_voice,
}

return M
