-- perffile.lua: performance files and performance banks.
--
-- A performance is a Lua file (datafile.lua) with settings for each tone
-- generator (TG) and the effects:
--
--   return {
--      tg = {
--              { voice = 5, channel = 1, pan = 40 },           -- TG 1
--              { voice = 5, channel = 1, pan = 88, detune = 7 },       -- TG 2
--      },
--      effects = { reverb = { size = 0.8 }, delay = { level = 0.3 } },
--   }
--
-- A TG setting left out has its default (M.tg_schema), as does a TG left
-- out; a file is saved with only what differs from the defaults. effects
-- lists only what differs from the settings (their reverb, delay, chorus,
-- eq, stereo and compressor sections, in the same units: fx.lua). scripts = { ... } holds
-- what scripts save with a performance (the performance.save hook). Banks
-- are directories on the SD card:
--
--   SD:/performance.lua                       bank 1, performance 1 ("Default")
--   SD:/performance/001_Bank Name/            bank 1
--   SD:/performance/002_Other/000002_Pad.lua  bank 2, performance 2
--
-- tools/ini2lua.py converts the .ini files of older versions. Banks and
-- performances are numbered from 1, as the files and the user number them.

local datafile = require "datafile"
local lfs = require "lfs"
local bit = require "bit"
local channels = require "channels"
local util = require "util"
local keep = require "kept"
-- Patch and perfjson are required where used: the host tools load this
-- module, the boot does not load them, and perfjson requires this module.

local M = {}

M.Banks = 128                   -- performance banks
M.PerBank = 128                 -- performances in a bank
M.Dir = "SD:/performance"
M.DefaultFile = "SD:/performance.lua"
M.DefaultName = "Default"
M.Extension = ".lua"

-- A TG's settings, one row each, in the order of the file (and the order
-- performance.lua applies them in):
--
--   { path, kind, default, min = , max = , choices = , doc = }
--
--   path     where it is in a TG's table ("pitch_bend.range")
--   kind     "number" (whole, min to max), "real" (min to max), "bool",
--            "string", "channel" (1-16, "omni" or "off"), "choice" (one of
--            choices), "voice" (1-32), "response" (a name or a table, as
--            lua/response.lua takes it), "ops" (the operators' extension:
--            lua/patch.lua's ops_to_ext)
--   default  as the file has it. A save leaves out what is at its default, so what a
--            release has may not be changed: files would sound different
--   doc      what it is, for the documentation
--   draft    true: on trial, and not yet promised to files (nil: it is, from
--            the release it is in: tools/released.lua, which checks it)
--
-- A setting that is one of the engine's TG parameters has its name there
-- (core/tgparam.h): lua/synth.lua binds it so, and binds the others by
-- hand. Its range here is within the engine's.
--
-- A value out of range is kept to the range, and a value of the wrong
-- kind gives the default; both are warnings.

-- The modulation sources, in the engine's order: each has a range and
-- what it moves (pitch, amplitude, EG bias), and a response
local Controllers = { "mod_wheel", "foot_control", "breath_control", "aftertouch" }
M.Controllers = Controllers

M.tg_schema = {
  { "bank", "number", 1, min = 1, max = 16384, doc = "voice bank (the number its file name starts with)" },
  { "voice", "voice", 1, min = 1, max = 32 },
  { "channel", "channel", "off", doc = "1-16, \"omni\" or \"off\"" },
  { "device", "string", "", doc = "the MIDI inputs the TG plays from, e.g. \"umidi1\" or \"umidi1,ttyS1\"; empty: any" },
  { "volume", "number", 100, min = 0, max = 127 },
  { "pan", "number", 64, min = 0, max = 127, doc = "0 left, 64 centre, 127 right" },
  { "detune", "number", 0, min = -99, max = 99, doc = "cents" },
  { "overdrive", "number", 0, min = 0, max = 60, doc = "dB of gain into a warm saturation, on the TG's notes together, before its volume and filter; the level is made up again; 0: off" },
  { "cutoff", "number", 99, min = 0, max = 99 },
  { "resonance", "number", 0, min = 0, max = 99 },
  { "filter.mode", "choice", "classic", choices = { "classic", "svf", "ladder" }, doc = "the filter: \"classic\" (the OB-Xd's 4-pole lowpass, as before), \"svf\" (a state-variable filter whose resonance is held by the level) or \"ladder\" (four poles with a saturator in the resonance loop); cutoff and resonance work alike in each" },
  { "filter.drive", "number", 0, min = 0, max = 99, doc = "svf and ladder: how hard the resonance (svf) or the input (ladder) saturates; 0: linear, but for the top steps of resonance" },
  { "filter.output", "choice", "lowpass", choices = { "lowpass", "bandpass", "highpass", "notch" }, doc = "svf: its output" },
  { "filter.poles", "number", 4, min = 1, max = 4, doc = "ladder: its slope, 6 dB an octave a pole" },
  { "note_low", "number", 0, min = 0, max = 127, doc = "the lowest note played (0: C-2)" },
  { "note_high", "number", 127, min = 0, max = 127, doc = "the highest (127: G8)" },
  { "note_shift", "number", 0, min = -24, max = 24, doc = "semitones" },
  { "note_filter.every", "number", 1, min = 1, max = 12, doc = "the TG plays every Nth note number (1: all)" },
  { "note_filter.offset", "number", 0, min = 0, max = 11, doc = "those whose number mod every is this" },
  { "velocity_low", "number", 1, min = 1, max = 127, doc = "the softest note played (its velocity as played): a TG per layer, soft and hard" },
  { "velocity_high", "number", 127, min = 1, max = 127, doc = "the hardest" },
  { "reverb_send", "number", 50, min = 0, max = 99 },
  { "delay_send", "number", 50, min = 0, max = 99, doc = "the TG's level into the delay" },
  { "delay_ms", "real", 0, min = 0, max = 200, doc = "the TG sounds this many ms late (to layer it behind another, or as a slapback)" },
  { "compressor.enabled", "bool", true, doc = "the TG's compressor (Synth_Dexed's): on or off (an older file's compressor = true or false is read as this)" },
  { "compressor.pre_gain", "number", 0, min = -24, max = 24, doc = "dB before it" },
  { "compressor.threshold", "number", -20, min = -60, max = 0, doc = "dBFS: compression starts above it" },
  { "compressor.ratio", "number", 5, min = 1, max = 20, doc = "dB in for each dB out above the threshold (1: none)" },
  { "compressor.attack", "number", 5, min = 1, max = 1000, doc = "ms, its time constant down" },
  { "compressor.release", "number", 200, min = 10, max = 5000, doc = "ms, and up" },
  { "mono", "bool", false },
  { "polyphony", "number", 0, min = 0, max = 64, doc = "the most notes the TG plays at once; 0: engine.polyphony" },
  { "phase", "choice", "random", choices = { "random", "sync" }, doc = "where each note's oscillators start: \"random\", a random phase (at zero if the voice has oscillator key sync on); \"sync\", at zero, as with key sync, so TGs playing one note together (a unison) start in phase" },
  { "pitch_bend.range", "number", 2, min = 0, max = 12, doc = "semitones" },
  { "pitch_bend.step", "number", 0, min = 0, max = 12, doc = "0: smooth; else in steps of this many semitones, up to the range" },
  { "portamento.mode", "choice", "fingered", choices = { "fingered", "full_time" },
    doc = "in mono, fingered glides only from a key still held (legato); full_time always (poly: always)" },
  { "portamento.glissando", "bool", false },
  { "portamento.time", "number", 0, min = 0, max = 99 },
  { "voice_data", "string", "", doc = "the voice itself: a voice table (docs/configuring.md; a save writes one) or 156 hex bytes (\"5F 1D 14 ...\"); empty: the bank's voice" },
  { "ops", "ops", {}, doc = "the operators' extension, those that have one: { [3] = { wave = \"W5\", eg_shift = 24 } } (docs/configuring.md, Operator waves: wave, tx81z, eg_shift, ...); empty: the voice's own (its bank's sidecar's)" },
  { "ops_on", "number", 63, min = 0, max = 63, doc = "the operators that play, a bit each as the DX7 has them: 32 OP1, 16 OP2, 8 OP3, 4 OP4, 2 OP5, 1 OP6 (63: all); a voice table's on fields set it (a save writes them there)" },
}

-- Each controller's rows, before voice_data: its range and what it moves
-- (the mod wheel moves the pitch, the others nothing), then the responses
do
  local rows = {}
  for _, c in ipairs(Controllers) do
    local moves = c == "mod_wheel"
    rows[#rows + 1] = { c .. ".range", "number", 99, min = 0, max = 99 }
    rows[#rows + 1] = { c .. ".pitch", "bool", moves }
    rows[#rows + 1] = { c .. ".amplitude", "bool", false }
    rows[#rows + 1] = { c .. ".eg_bias", "bool", false }
  end
  rows[1].doc = "each controller: its range, and what it moves (pitch, amplitude, EG bias)"
  rows[#rows + 1] = { "response.velocity", "response", "linear", doc = "linear, soft, hard, s-curve, a name a script defined, or a table (docs/configuring.md, Response curves)" }
  for _, c in ipairs(Controllers) do
    rows[#rows + 1] = { "response." .. c, "response", "linear" }
  end
  local last = {}                               -- voice_data, ops and ops_on, last
  for i = 3, 1, -1 do last[i] = table.remove(M.tg_schema) end
  for _, row in ipairs(rows) do M.tg_schema[#M.tg_schema + 1] = row end
  for _, row in ipairs(last) do M.tg_schema[#M.tg_schema + 1] = row end
end

-- The performance's sections that are tables kept as the file has them,
-- for the modules that read them (performance.Sections): effects
-- (fx.lua), mod (modmatrix.lua), gamepad (gamepad.lua: its bindings)
M.Tables = { "effects", "mod", "gamepad" }

-- The performance's own settings, apart from its TGs
M.extra_schema = {
  { "midi_thru.from", "string", "", doc = "MIDI thru route 1 for this performance, e.g. \"umidi1\"; empty: as the settings have it; \"off\": none, whatever they have" },
  { "midi_thru.to", "string", "", doc = "e.g. \"ttyS1\"" },
  { "tempo", "real", 0, min = 0, max = 300, doc = "beats a minute for this performance (tempo.lua); 0: as the settings have it" },
  { "load_scripts", "string", "", doc = "the scripts this performance needs, by name, apart by spaces (\"arpeggio autochord\"): each is loaded with it, from SD:/lua/library/ (else SD:/lua/scripts/), and unloaded when the next performance does not need it" },
}

-- The settings by path, a TG's (tg_path: which are) and the performance's
M.by_path = {}
local tg_path = {}
for _, s in ipairs(M.tg_schema) do M.by_path[s[1]], tg_path[s[1]] = s, true end
for _, s in ipairs(M.extra_schema) do M.by_path[s[1]] = s end

-- A file value, checked: the value (kept to the range), and whether it was
-- changed; nil if it is not one. The kinds the settings have too are
-- kinds.lua's.
local check = setmetatable({
  response = function(v) if type(v) == "string" or type(v) == "table" then return v end end,
  ops = function(v)             -- (checked as the engine would take it)
    if type(v) ~= "table" or not require("patch").ops_to_ext(v) then return nil end
    return v
  end,
}, { __index = require("kinds").check })
check.voice = check.number

-- A file value of a setting (its row or path), checked: the value (kept to
-- the range) and whether it was changed; nil if it is not one
function M.check(s, v)
  if type(s) == "string" then s = M.by_path[s] end
  return check[s[2]](v, s)
end

-- A setting's value as a number and back: a choice's index from 0 and a
-- switch 0 or 1 (as C++'s parameters take them), a channel its place in
-- channels.All (1-18); anything else as it is. The menus step these
-- numbers, and MIDI learn scales a CC to them. s: the row (or its path).
local channel_number = {}
for i, ch in ipairs(channels.All) do channel_number[ch] = i end

function M.to_number(s, v)
  if type(s) == "string" then s = M.by_path[s] end
  local kind = s[2]
  if kind == "choice" then
    for i, c in ipairs(s.choices) do if v == c then return i - 1 end end
    return 0
  elseif kind == "bool" then
    return v and 1 or 0
  elseif kind == "channel" then
    return channel_number[v] or #channels.All
  end
  return v
end

function M.from_number(s, n)
  if type(s) == "string" then s = M.by_path[s] end
  local kind = s[2]
  if kind == "choice" then
    return s.choices[n + 1] or s.choices[1]
  elseif kind == "bool" then
    return n ~= 0 and n ~= false
  elseif kind == "channel" then
    return channels.All[n] or channels.Disabled
  end
  return n
end

-- The value at path ("pitch_bend.range") in t, or nil; and setting it,
-- making the groups it needs (util.lua)
M.lookup, M.put = util.lookup, util.put
local lookup, put, same = util.lookup, util.put, util.same

-- One setting from a file's table, checked, or the default; a warning
-- ("tg[2].pan") for one that was not used as given
local function get(t, s, warnings, where)
  local v = lookup(t, s[1])
  if v == nil then return s[3] end
  local value, changed = check[s[2]](v, s)
  if value == nil then
    warnings[#warnings + 1] = where .. s[1]
    return s[3]
  end
  if changed then warnings[#warnings + 1] = where .. s[1] .. " (kept to its range)" end
  return value
end

-- A path as a list of its keys: { "pitch_bend", "range" }
function M.keys_of(path)
  local keys = {}
  for k in path:gmatch("[^.]+") do keys[#keys + 1] = k end
  return keys
end

-- The settings a table has that are not settings (known: those that are, by
-- path); kept: the list they are kept in (kept.lua), or nil. Returns that list
local function is_group(known, k)
  for path in pairs(known) do
    if path:find(tostring(k) .. ".", 1, true) == 1 then return true end
  end
  return false
end
local function unknown(file, known, warnings, where, kept)
  for k, v in pairs(file) do
    if known[k] then
      -- a setting, whatever its value (voice_data, ops: tables)
    elseif type(v) == "table" and (next(v) ~= nil or is_group(known, k)) then
      local group = is_group(known, k)
      if not group then kept = keep.add(kept, { k }, v) end
      for k2, v2 in pairs(v) do
        if not known[tostring(k) .. "." .. tostring(k2)] then
          warnings[#warnings + 1] = ("%s%s.%s (not a setting)"):format(where, tostring(k), tostring(k2))
          if group then kept = keep.add(kept, { k, k2 }, v2) end
        end
      end
    else
      warnings[#warnings + 1] = ("%s%s (not a setting)"):format(where, tostring(k))
      kept = keep.add(kept, { k }, v)
    end
  end
  return kept
end

-- The settings that are the TG's voice: what is kept of them is the voice's, and goes
-- when another voice is loaded (synth.keep)
M.VoicePaths = { bank = true, voice = true, voice_data = true, ops = true, ops_on = true }

-- What the file had of a setting that is not used as given, kept
local function keep_given(kept, file, s)
  return keep.add(kept, M.keys_of(s[1]), lookup(file, s[1]))
end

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

-- Reads the settings from a performance file's table. Returns perf,
-- has_channels, warnings. perf has the file's form, every setting there
-- and valid: { tg = { { bank = 1, voice = 1, channel = 1, ...,
-- pitch_bend = { range = 2, step = 0 }, ... }, ... }, effects = the
-- effects table or nil, mod = the modulation (modmatrix.lua) or nil,
-- midi_thru = { from, to }, scripts = the file's scripts table or nil }.
-- What was not understood is kept beside it (kept.lua): perf.kept, the performance's
-- own; each TG's kept; and its voice_kept: { tg = its voice's settings, voice = what is
-- in its voice table, whole = { voice_data =, ops =, ops_on = } if no voice could be
-- made of them }. M.serialize puts them back.
-- TGs 1..tg_count are read. has_channels is true if any TG has a MIDI
-- channel. step, if given, is called after each TG (to yield).
function M.parse(root, tg_count, step)
  local perf = { tg = {} }
  local has_channels = false
  local warnings = {}
  local tgs = type(root.tg) == "table" and root.tg or {}
  local absent                  -- a TG the file does not have: every default
  for t = 1, tg_count do
    if tgs[t] == nil and absent then
      perf.tg[t] = util.copy(absent)
      goto continue
    end
    local tg = {}
    local where = ("tg[%d]."):format(t)
    local file = type(tgs[t]) == "table" and tgs[t] or {}
    local voice_kept = {}
    local data = file.voice_data
    if data ~= nil and data ~= "" and type(data) ~= "table" and not is_voice_text(data) then
      voice_kept.whole = { voice_data = data, ops = file.ops, ops_on = file.ops_on }
      warnings[#warnings + 1] = where .. "voice_data"
      file = util.copy(file)
      file.voice_data, file.ops, file.ops_on = nil, nil, nil
    elseif type(file.voice_data) == "table" then    -- a voice table: as hex,
      -- its extension as ops, its operators on as ops_on
      local patch, voices = require "patch", require "voices"
      local v, ext = patch.from_table(file.voice_data)
      local copy = {}
      for k, x in pairs(file) do copy[k] = x end
      copy.voice_data = nil
      if v then
        local names, kept = patch.unknown_fields(file.voice_data)
        for _, name in ipairs(names) do
          warnings[#warnings + 1] = ("%svoice_data.%s (not a voice's)"):format(where, name)
        end
        voice_kept.voice = kept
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
        voice_kept.whole = { voice_data = file.voice_data, ops = file.ops, ops_on = file.ops_on }
        copy.ops, copy.ops_on = nil, nil
      end
      file = copy
    end
    if type(file.ops) == "table" and not voice_kept.voice then  -- (beside a hex voice, or the bank's)
      local _, kept = require("patch").unknown_fields({ ops = file.ops })
      voice_kept.voice = kept
    end
    for _, e in ipairs(voice_kept.voice or {}) do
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
    for _, s in ipairs(M.tg_schema) do
      local count = #warnings
      put(tg, s[1], get(file, s, warnings, where))
      if #warnings == count then
        -- as given, or not there
      elseif M.VoicePaths[s[1]] then voice_kept.tg = keep_given(voice_kept.tg, file, s)
      else tg.kept = keep_given(tg.kept, file, s) end
    end
    tg.kept = unknown(file, tg_path, warnings, where, tg.kept)
    keep.settle(tg.kept, tg)
    keep.settle(voice_kept.tg, tg)
    if next(voice_kept) then tg.voice_kept = voice_kept end
    if tg.channel ~= "off" then
      has_channels = true
    end
    perf.tg[t] = tg
    if tgs[t] == nil then absent = tg end
    if step then step() end
    ::continue::
  end
  for _, name in ipairs(M.Tables) do
    perf[name] = type(root[name]) == "table" and root[name] or nil
  end
  for _, s in ipairs(M.extra_schema) do
    local count = #warnings
    put(perf, s[1], get(root, s, warnings, ""))
    if #warnings > count then perf.kept = keep_given(perf.kept, root, s) end
  end
  if type(root.scripts) == "table" then perf.scripts = root.scripts end
  local top = { tg = true, scripts = true, name = true }        -- (name: the editor's)
  for _, s in ipairs(M.extra_schema) do top[s[1]] = true end
  for _, name in ipairs(M.Tables) do top[name] = true end
  perf.kept = unknown(root, top, warnings, "", perf.kept)
  keep.settle(perf.kept, perf)
  return perf, has_channels, warnings
end

-- Runs a performance file's text. Returns its table, or nil and an error.
-- A file whose name ends in .json is read as the patch editor's JSON
-- (perfjson.lua).
function M.run(text, name)
  if text == "" then
    -- (what a save cut short leaves: loaded, it was every default, silently)
    return nil, ("%s: it is empty (0 bytes)"):format(tostring(name or "performance"))
  end
  if type(name) == "string" and name:lower():match("%.json$") then
    return require("perfjson").read(text, "performance")
  end
  return datafile.run(text, name or "performance", {})  -- (stopped if it loops)
end

-- Loads a performance file: perf, has_channels, warnings (as M.parse);
-- or nil and an error.
function M.load(path, tg_count)
  local text, err = datafile.read(path)
  if not text then return nil, err end
  local root
  root, err = M.run(text, path)
  if not root then return nil, err end
  return M.parse(root, tg_count)
end

-- values with what is kept of their file put back (kept.lua: lists), and the rows of
-- schema with one for each name it does not have
local function with_kept(schema, values, ...)
  local rows, all = schema, values
  local known = {}
  for _, s in ipairs(schema) do known[s[1]] = true end
  for i = 1, select("#", ...) do
    for _, e in ipairs(select(i, ...) or {}) do
      if rows == schema then
        rows, all = {}, util.copy(values)
        for j, s in ipairs(schema) do rows[j] = s end
      end
      local path = e.path
      local name = tostring(path[1]) .. (path[2] ~= nil and "." .. tostring(path[2]) or "")
      if not known[name] then rows[#rows + 1] = { name, "kept", keys = path, raw = e.raw } end
    end
    if all ~= values then keep.merge((select(i, ...)), all) end
  end
  return rows, all
end

-- [(key, value or { (key, value) })] in schema order, a group's settings
-- joined (pitch_bend = { range = 4 }); settings at their default left out
local function items(schema, values, ...)
  local out, groups = {}, {}
  if select("#", ...) > 0 then schema, values = with_kept(schema, values, ...) end
  for _, s in ipairs(schema) do
    local group, key = s[1]:match("^([%w_]+)%.([%w_]+)$")
    local v
    if s.keys then                      -- (a kept one: any keys)
      group, key = nil, nil
      if s.keys[2] ~= nil then group, key = s.keys[1], s.keys[2] end
      v = values[s.keys[1]]
      if key ~= nil and type(v) == "table" then v = v[key] end
      if v ~= s.raw then v = nil end    -- (not put back: another value is there)
    elseif group and type(values[group]) ~= "table" then        -- (a kept one, in place of the group)
      if values[group] ~= nil and not groups[group] then
        groups[group] = {}
        out[#out + 1] = { group, values[group] }
      end
    else
      v = lookup(values, s[1])
    end
    if v == nil or same(v, s[3]) then
      -- the default: left out
    elseif not group then
      if s.keys and groups[s.keys[1]] then v = nil end  -- (written above)
      if v ~= nil then out[#out + 1] = { s.keys and s.keys[1] or s[1], v } end
    else
      if not groups[group] then
        groups[group] = {}
        out[#out + 1] = { group, groups[group], group = true }
      end
      local g = groups[group]
      g[#g + 1] = { key, v }
    end
  end
  return out
end

local function value_text(v)
  if type(v) == "table" then return (datafile.serialize(v):gsub("\n%s*", " ")) end
  return datafile.value_text(v)
end

local function item_text(item)
  local v, key = item[2], datafile.key_text(item[1])
  if item.source then return key .. " = " .. item.source .. "," end
  if item.group then
    local fields = {}
    for i, f in ipairs(v) do fields[i] = datafile.key_text(f[1]) .. " = " .. value_text(f[2]) end
    return key .. " = { " .. table.concat(fields, ", ") .. " },"
  end
  return key .. " = " .. value_text(v) .. ","
end

-- A TG's voice_data (156 hex bytes) as a voice table, its ops and ops_on
-- folded in (patch.text: only what differs from INIT VOICE), so a saved
-- voice can be read and edited by hand; as hex if it would not read back
-- the same. kept: what its file had in it that is not understood
local function voice_table(list, indent, kept)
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

-- A TG whose file had a voice that could not be used, as that file had it, while what
-- plays in its place (whole.was: synth.keep) is as it was; else the TG as it is
function M.whole_voice(tg)
  local whole = tg.voice_kept and tg.voice_kept.whole
  if not whole then return tg end
  local was = whole.was or { voice_data = "", ops = {}, ops_on = 63 }  -- (as M.parse leaves it)
  for name, v in pairs(was) do
    if not same(tg[name], v) then return tg end
  end
  local out = util.copy(tg)
  out.voice_data, out.ops, out.ops_on = whole.voice_data or "", whole.ops or {}, whole.ops_on or 63
  out.voice_kept = { tg = tg.voice_kept.tg }
  return out
end

-- The text of a performance file for TGs 1..tg_count (tools/ini2lua.py
-- writes the same, its voices as hex), with scripts = extra if extra has
-- anything in it. step, if given, is called after each TG (to yield).
-- hex: the voices as hex, not voice tables (quicker: a voice table takes
-- a few ms on a Pi), but for one that has something kept in it
function M.serialize(perf, tg_count, extra, step, hex)
  local out = { "-- MiniDexed performance", "return {", "  tg = {" }
  for t = 1, tg_count do
    local tg = M.whole_voice(perf.tg[t] or {})
    local voice_kept = tg.voice_kept or {}
    local list
    if tg.kept or voice_kept.tg then list = items(M.tg_schema, tg, tg.kept, voice_kept.tg)
    else list = items(M.tg_schema, tg) end
    if not hex or voice_kept.voice then voice_table(list, "      ", voice_kept.voice) end
    if #list == 0 then
      out[#out + 1] = ("    {},  -- TG %d"):format(t)
    else
      out[#out + 1] = ("    {  -- TG %d"):format(t)
      for _, item in ipairs(list) do
        out[#out + 1] = "      " .. item_text(item)
      end
      out[#out + 1] = "    },"
    end
    if step then step() end
  end
  out[#out + 1] = "  },"
  for _, name in ipairs(M.Tables) do
    local t = perf[name]
    if t and next(t) ~= nil then
      out[#out + 1] = "  " .. name .. " = " .. datafile.serialize(t, "  ") .. ","
    end
  end
  for _, item in ipairs(perf.kept and items(M.extra_schema, perf, perf.kept) or items(M.extra_schema, perf)) do
    out[#out + 1] = "  " .. item_text(item)
  end
  if extra and next(extra) ~= nil then
    out[#out + 1] = "  scripts = " .. datafile.serialize(extra, "  ") .. ","
  end
  out[#out + 1] = "}"
  return table.concat(out, "\n") .. "\n"
end

-- A problem with the banks or their files: the menu's Problems (fault.lua),
-- or printed where it is not loaded (the host's checks); each once (a bank
-- is listed again each time it is chosen)
local warned = {}
local function warn(text)
  if warned[text] then return end
  warned[text] = true
  local fault = package.loaded.fault
  if fault then fault.warn("performance", text) else print("performance: " .. text) end
end

-- Lists the bank directories in SD:/performance: "001_Bank Name", the
-- number (1 to M.Banks), "_", the name. Returns { names = { [bank] =
-- name }, dirs = { [bank] = directory name }, last = highest bank, count =
-- n }, or nil if there is no performance directory. (unread: why the
-- directory could not be read to its end, if so: there may be more.)
function M.list_banks(log)
  log = log or warn
  if not lfs.attributes(M.Dir) then
    return nil
  end
  local banks = { names = {}, dirs = {}, last = 0, count = 0 }
  local ok, err = lfs.each(M.Dir, function(name, attrs)
    -- hidden and system directories are skipped, as performance files are
    local number, title = name:match("^(%d+)_(.+)$")
    if attrs.mode == "directory" and bit.band(attrs.attrib, 6) == 0 and number then
      local n = tonumber(number)
      if n > 0 and n <= M.Banks then
        if not banks.names[n] then
          banks.names[n], banks.dirs[n] = title, name
          banks.count = banks.count + 1
          if n > banks.last then banks.last = n end
        else
          log("a second performance bank " .. tostring(n) .. ": " .. name .. " (ignored)")
        end
      else
        log(("%s: not a performance bank number (1-%d)"):format(name, M.Banks))
      end
    end
  end)
  if not ok then
    banks.unread = err
    log(err)
  end
  return banks
end

-- The directory of a bank: SD:/performance/001_Name, or SD:/performance if
-- the bank does not exist
function M.bank_dir(banks, bank)
  local name = banks and banks.names[bank]
  if not name then
    return M.Dir
  end
  return M.Dir .. "/" .. (banks.dirs and banks.dirs[bank] or ("%03d_%s"):format(bank, name))
end

-- Files in a bank's directory that are not read, said once: those of older
-- versions (*.ini), and performances whose names have no number (unnumbered:
-- the first one's name)
local told = {}
local function tell_unread(dir, ini, n, unnumbered)
  if ini + n == 0 or told[dir] then return end
  told[dir] = true
  if ini > 0 then
    warn(("%s: %d .ini performance files are not read any more: convert them with tools/ini2lua.py")
      :format(dir, ini))
  end
  if n > 0 then
    warn(("%s: %s%s not listed: a performance's file name starts with a number: 000005_%s")
      :format(dir, unnumbered, n > 1 and (" and %d more are"):format(n - 1) or " is", unnumbered))
  end
end
-- Lists the performances of a bank: files "000002_Name.lua", the number
-- (1 to M.PerBank), "_", the name; or .json, the patch editor's
-- (perfjson.lua). Returns { names = { [n] = name },
-- files = { [n] = file name }, last = the highest n (0: none) }; a name may
-- be "" ("000003_.lua"). unread: why the folder could not be read to its end,
-- if so (there may be more: performance.save_new refuses). Bank 1 always has "Default" (SD:/performance.lua)
-- as performance 1.
function M.list_performances(banks, bank, log)
  log = log or warn
  local perfs = { names = {}, files = {}, last = 0 }
  if bank == 1 then
    perfs.names[1], perfs.last = M.DefaultName, 1
  end
  if not banks then
    return perfs
  end
  local dir = M.bank_dir(banks, bank)
  if not lfs.attributes(dir) then
    return perfs
  end
  local ini, unnumbered, first = 0, 0, nil
  local olds, seen = {}, {}     -- files a reset left as their .md-old only (datafile.recover)
  local function entry(name, attrs)
    -- hidden (0x02) and system (0x04) entries and directories are
    -- skipped
    local hidden = bit.band(attrs.attrib, 6) ~= 0
    if attrs.mode ~= "directory" and name:sub(-4):lower() == ".ini" then
      ini = ini + 1
    end
    local number, title = name:match("^(%d+)_(.*)%.[lL][uU][aA]$")
    if not number then number, title = name:match("^(%d+)_(.*)%.[jJ][sS][oO][nN]$") end
    if not hidden and attrs.mode ~= "directory" and number then
      local n = tonumber(number)
      if n < 1 or n > M.PerBank then
        log(("%s: not a performance number (1-%d)"):format(name, M.PerBank))
      else
        if not perfs.names[n] then
          if n > perfs.last then perfs.last = n end
          perfs.names[n], perfs.files[n] = title, name
        else
          log("a second performance " .. tostring(n) .. ": " .. name .. " (ignored)")
        end
      end
    elseif not hidden and attrs.mode ~= "directory" and name:sub(1, 1) ~= "."  -- (a Mac's "._x.lua")
           and (name:lower():find("%.lua$") or name:lower():find("%.json$")) then
      unnumbered, first = unnumbered + 1, first or name
    end
  end
  local ok, err = lfs.each(dir, function(name, attrs)
    if attrs.mode ~= "directory" and name:sub(-#datafile.Old) == datafile.Old then
      olds[#olds + 1] = { name:sub(1, -#datafile.Old - 1), attrs }
    else
      seen[name:lower()] = true
      entry(name, attrs)
    end
  end)
  if not ok then
    perfs.unread, olds = err, {}
    log(err)
  end
  for _, o in ipairs(olds) do           -- put back, and listed; or left over: removed
    if seen[o[1]:lower()] then
      os.remove(dir .. "/" .. o[1] .. datafile.Old)
    elseif datafile.recover(dir .. "/" .. o[1], true) then
      log(o[1] .. ": put back (a save was cut short)")
      entry(o[1], o[2])
    end
  end
  tell_unread(dir, ini, unnumbered, first)
  return perfs
end

-- The file of performance n of a bank
function M.performance_path(banks, perfs, bank, n)
  if bank == 1 and n == 1 then
    return M.DefaultFile
  end
  if not banks then
    return "SD:/"               -- no performance directory
  end
  local file = perfs.files and perfs.files[n]
    or ("%06d_%s%s"):format(n, perfs.names[n] or "", M.Extension)
  return M.bank_dir(banks, bank) .. "/" .. file
end

return M
