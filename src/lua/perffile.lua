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
-- lists what differs from the settings (each effect's section, in the same units: fx.lua) or from
-- their built-in defaults; what it leaves out is as the settings have it. scripts = { ... } holds
-- what scripts save with a performance (the performance.save hook). Banks
-- are directories on the SD card (from 129 on: on the USB drives):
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
local kinds = require "kinds"
local util = require "util"
local keep = require "kept"
local cores = require "cores"
local layers = require "layers"
local signature = require "signature"
-- Perfjson is required where used: the boot does not load it, and it requires this
-- module.

local M = {}

M.Banks = 128                   -- performance banks
M.MostBanks = 256               -- ... with those of USB drives, after them (stick.lua)
M.PerBank = 128                 -- performances in a bank
M.MaxTGs = 64                   -- the most TGs read of a file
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
--            lua/response.lua takes it), or one of a core's (its check)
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

-- (a synth core may not have the name of one: tools/corecheck.lua)
local HostRows = {
  { "channel", "channel", "off", doc = "1-16, \"omni\" or \"off\"" },
  { "device", "string", "", doc = "the MIDI inputs the TG plays from, e.g. \"umidi1\" or \"umidi1,ttyS1\"; empty: any" },
  { "volume", "number", 100, min = 0, max = 127 },
  { "pan", "number", 64, min = 0, max = 127, doc = "0 left, 64 centre, 127 right" },
  { "detune", "number", 0, min = -99, max = 99, doc = "cents; of a DX7, 2 a step" },
  { "overdrive", "number", 0, min = 0, max = 60, doc = "dB of gain into a warm saturation, on the TG's notes together, before its volume and filter; the level is made up again; 0: off" },
  { "tuning", "string", "", doc = "a Scala scale in SD:/tuning, \"harry7.scl\", and a keyboard mapping after a comma, \"harry7.scl, keys.kbm\"; \"equal\": equal temperament; empty: the setting tuning.scale" },
  { "note_low", "number", 0, min = 0, max = 127, doc = "the lowest note played (0: C-2)" },
  { "note_high", "number", 127, min = 0, max = 127, doc = "the highest (127: G8)" },
  { "note_shift", "number", 0, min = -24, max = 24, doc = "semitones" },
  { "note_filter.every", "number", 1, min = 1, max = 12, doc = "the TG plays every Nth note number (1: all)" },
  { "note_filter.offset", "number", 0, min = 0, max = 11, doc = "those whose number mod every is this" },
  { "velocity_low", "number", 1, min = 1, max = 127, doc = "the softest note played (its velocity as played): a TG per layer, soft and hard" },
  { "velocity_high", "number", 127, min = 1, max = 127, doc = "the hardest" },
  { "note_fade.width", "number", 0, min = 0, max = 64,
    doc = "the TG fades over this many notes at each of its limits, the limit in the middle; 0: all or nothing" },
  { "note_fade.curve", "choice", layers.Curve, choices = layers.Names,
    doc = "equal_power: two layers that cross over stay as loud (different sounds); linear, s-curve: as loud with two alike; exponential: a layer that comes in late" },
  { "velocity_fade.width", "number", 0, min = 0, max = 127,
    doc = "the same, over this many velocities at each end of the velocity range" },
  { "velocity_fade.curve", "choice", layers.Curve, choices = layers.Names },
  { "reverb_send", "number", 50, min = 0, max = 99 },
  { "delay_send", "number", 50, min = 0, max = 99, doc = "the TG's level into the delay" },
  { "delay_ms", "real", 0, min = 0, max = 200, doc = "the TG sounds this many ms late (to layer it behind another, or as a slapback)" },
  { "mono", "bool", false },
  { "mono_priority", "choice", "synth", choices = { "synth", "last", "highest", "lowest" },
    doc = "in mono, which of several keys held sounds; synth: as the synth has it, the DX7 the highest, the others the last struck" },
  { "drone", "bool", false, doc = "the notes played go on, the keys up, until they are played again, or this is off; a panic ends them, an All Notes Off does not" },
  { "polyphony", "number", 0, min = 0, max = 64, doc = "the most notes the TG plays at once; 0: engine.polyphony" },
  { "pitch_bend.range", "number", 2, min = 0, max = 12, doc = "semitones" },
  { "pitch_bend.step", "number", 0, min = 0, max = 12, doc = "0: smooth; else in steps of this many semitones, up to the range" },
  { "portamento.mode", "choice", "fingered", choices = { "fingered", "full_time" },
    doc = "in mono, fingered glides only from a key still held (legato); full_time always (poly: always)" },
  { "portamento.glissando", "bool", false },
  { "portamento.time", "number", 0, min = 0, max = 99 },
}

-- Then each controller's rows: its range and what it moves
-- (the mod wheel moves the pitch, the others nothing), and the responses; and the
-- synth core's, each group after the row it names, or last (its TGRows): M.schemas[core], a
-- TG's that plays it. Its fields: by_path; mine[path], a row that is the core's own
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
  for _, row in ipairs(rows) do HostRows[#HostRows + 1] = row end
end

-- (which synth the TG plays: one, in most kernels, and then M.tg_schema has it not: there is nothing to
-- choose. The default is the one that no file of lua-1.6's names)
do
  local names = {}
  for i, c in ipairs(cores.list) do names[i] = c.Name end
  table.insert(HostRows, 1, { "synth", "choice", "dexed", choices = names, doc = "which synth the TG plays" })
end

M.HostRows = HostRows
M.schemas = {}
for _, core in ipairs(cores.list) do
  local rows = {
    { "bank", "number", 1, min = 1, max = core.MaxBank, doc = "voice bank (the number its file name starts with)" },
    { "voice", "voice", 1, min = 1, max = core.PerBank },
  }
  for _, row in ipairs(HostRows) do table.insert(rows, row[1] == "synth" and 1 or #rows + 1, row) end
  local by_path, mine = {}, { bank = true, voice = true }
  for _, group in ipairs(core.TGRows) do
    local at = #rows
    for i, row in ipairs(rows) do if row[1] == group.after then at = i end end
    for i, row in ipairs(group) do
      table.insert(rows, at + i, row)
      mine[row[1]] = true
    end
  end
  for _, row in ipairs(rows) do by_path[row[1]] = row end
  rows.by_path, rows.mine = by_path, mine
  M.schemas[core] = rows
end
-- That of a TG as a performance has it (perf.tg[n]); and of the one that plays
function M.schema_of(tg) return M.schemas[cores.of_file(tg)] end
function M.row(tg, path) return M.schemas[cores.of(tg)].by_path[path] or M.by_path[path] end

-- All there are, whichever synth has them: the first core's, then what the others have besides
M.tg_schema = {}
do
  local seen = {}
  for _, core in ipairs(cores.list) do
    for _, row in ipairs(M.schemas[core]) do
      if not seen[row[1]] and (row[1] ~= "synth" or cores.several) then
        seen[row[1]] = true
        M.tg_schema[#M.tg_schema + 1] = row
      end
    end
  end
end

-- The performance's sections that are tables kept as the file has them,
-- for the modules that read them (performance.Sections): effects
-- (fx.lua), mod (modmatrix.lua), gamepad (gamepad.lua: its bindings)
M.Tables = { "effects", "mod", "gamepad" }

-- The performance's own settings, apart from its TGs
M.extra_schema = {
  { "name", "string", "", max_length = 160, doc = "what it is called, where its file's name does not say it: the start-up performance (performance.lua), or one with characters no file name can have. A file renamed since is called as its file is" },
  { "midi_thru.from", "string", "", doc = "MIDI thru route 1 for this performance, e.g. \"umidi1\"; empty: as the settings have it; \"off\": none, whatever they have" },
  { "midi_thru.to", "string", "", doc = "e.g. \"ttyS1\"" },
  { "tempo", "real", 0, min = 0, max = 300, doc = "beats a minute for this performance (tempo.lua); 0: as the settings have it" },
  { "time_signature", "choice", "settings", doc = "how long a bar is for this performance (tempo.lua); settings: as tempo.time_signature has it",
    choices = { "settings", unpack(signature.Names) } },
  { "load_scripts", "string", "", doc = "the scripts this performance needs, by name, apart by spaces (\"arpeggio autochord\"): each is loaded with it, from SD:/lua/library/ (else SD:/lua/scripts/), and unloaded when the next performance does not need it" },
}

-- The settings by path, a TG's and the performance's
M.by_path = {}
for _, s in ipairs(M.tg_schema) do M.by_path[s[1]] = s end
for _, s in ipairs(M.extra_schema) do M.by_path[s[1]] = s end

-- A file value, checked: the value (kept to the range), and whether it was
-- changed; nil if it is not one. The kinds the settings have too are
-- kinds.lua's.
local check = setmetatable({
  response = function(v) if type(v) == "string" or type(v) == "table" then return v end end,
}, { __index = kinds.check })
check.voice = check.number
for _, core in ipairs(cores.list) do for kind, fn in pairs(core.check) do check[kind] = fn end end

-- A file value of a setting (its row or path), checked: the value (kept to
-- the range) and whether it was changed; nil if it is not one
function M.check(s, v)
  if type(s) == "string" then s = M.by_path[s] end
  return check[s[2]](v, s)
end

-- A setting's value as a number and back (kinds.lua). s: its row, or its path
function M.to_number(s, v) return kinds.to_number(type(s) == "string" and M.by_path[s] or s, v) end
function M.from_number(s, n) return kinds.from_number(type(s) == "string" and M.by_path[s] or s, n) end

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
M.keys_of = util.keys_of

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
    elseif k == "core" and type(v) == "table" and where ~= "" then      -- (M.parse says whose)
      kept = keep.add(kept, { k }, v)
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
M.VoicePaths = { bank = true, voice = true }
for _, core in ipairs(cores.list) do for name in pairs(core.VoiceKeys) do M.VoicePaths[name] = true end end

-- What the file had of a setting that is not used as given, kept
local function keep_given(kept, file, s)
  return keep.add(kept, M.keys_of(s[1]), lookup(file, s[1]))
end

-- How many TGs the TGs of a file go up to (one that has nothing in it is none), up to
-- M.MaxTGs; at least least
function M.tg_count(tgs, least)
  for t = M.MaxTGs, least + 1, -1 do
    if type(tgs) == "table" and type(tgs[t]) == "table" and next(tgs[t]) ~= nil then return t end
  end
  return least
end

-- Reads the settings from a performance file's table. Returns perf,
-- has_channels, warnings. perf has the file's form, every setting there
-- and valid: { tg = { { bank = 1, voice = 1, channel = 1, ...,
-- pitch_bend = { range = 2, step = 0 }, ... }, ... }, effects = the
-- effects table or nil, mod = the modulation (modmatrix.lua) or nil,
-- midi_thru = { from, to }, scripts = the file's scripts table or nil }.
-- core = { [name] = its settings }, in a TG, is a synth core's own (synthcore.lua); the
-- DX7's are beside the host's.
-- What was not understood is kept beside it (kept.lua): perf.kept, the performance's
-- own; each TG's kept; and its voice_kept: { tg = its voice's settings, voice = what is
-- in its voice table, whole = the settings that are the voice (core.VoiceKeys) if no
-- voice could be made of them }. M.serialize puts them back.
-- TGs 1..tg_count are read, and those past them that the file has (M.tg_count). has_channels is true if any TG has a MIDI
-- channel. step, if given, is called after each TG (to yield).
function M.parse(root, tg_count, step)
  tg_count = M.tg_count(root.tg, tg_count)
  local perf = { tg = {} }
  local has_channels = false
  local warnings = {}
  local others = {}             -- the other synths whose sounds the file has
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
    local voice_kept
    local core = cores.of_saved(file)
    local schema = M.schemas[core]
    file, voice_kept = core.read_tg(file, where, warnings)
    voice_kept = voice_kept or {}
    for name in pairs(type(file.core) == "table" and file.core or {}) do
      if name ~= core.Name then others[name == "." and "dexed" or tostring(name)] = true end
    end
    for _, s in ipairs(schema) do
      local count = #warnings
      put(tg, s[1], get(file, s, warnings, where))
      if #warnings == count then
        -- as given, or not there
      elseif M.VoicePaths[s[1]] then voice_kept.tg = keep_given(voice_kept.tg, file, s)
      else tg.kept = keep_given(tg.kept, file, s) end
    end
    tg.synth = core.Name                -- (one that is not in this kernel: the first's, and the name is kept)
    tg.kept = unknown(file, schema.by_path, warnings, where, tg.kept)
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
  if next(others) then
    local names = {}
    for name in pairs(others) do names[#names + 1] = name end
    table.sort(names)
    warnings[#warnings + 1] = ("the sounds of another synth, %s: kept, not played"):format(table.concat(names, ", "))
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
  for _, name in ipairs(M.Tables) do top[name] = type(root[name]) == "table" or nil end        -- (else said, and kept)
  if root.scripts ~= nil and type(root.scripts) ~= "table" then top.scripts = nil end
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

---------------------------------------------------------------------------
-- A performance as a file has it: a table, made here alone. The Lua file, the patch editor's
-- JSON (perfjson.lua) and performance.capture are made of it

-- What is kept of the file the values came from (kept.lua: a list) into out: a setting at its
-- default is not in out, but in values
local function put_kept(out, values, list)
  if not list then return end
  local all = util.copy(values)
  keep.merge(list, all)
  for _, e in ipairs(list) do
    local k, k2 = e.path[1], e.path[2]
    local v = all[k]
    if k2 ~= nil and type(v) == "table" then v = v[k2] end
    if same(v, e.raw) then
      if k2 == nil then out[k] = e.raw
      else
        if type(out[k]) ~= "table" then out[k] = {} end
        out[k][k2] = e.raw
      end
    end
  end
end

-- values' settings that are not at their default, and what is kept (lists)
local function settings_table(schema, values, ...)
  local out = {}
  for _, s in ipairs(schema) do
    local v = lookup(values, s[1])
    if v ~= nil and not same(v, s[3]) then put(out, s[1], v) end
  end
  for i = 1, select("#", ...) do put_kept(out, values, (select(i, ...))) end
  return out
end

-- A TG whose file had a voice that could not be used, as that file had it, while what
-- plays in its place (whole.was: synth.keep) is as it was; else the TG as it is
function M.whole_voice(tg)
  local whole = tg.voice_kept and tg.voice_kept.whole
  if not whole then return tg end
  local out
  local core = cores.of_file(tg)
  for name in pairs(core.VoiceKeys) do
    local default = M.schemas[core].by_path[name][3]
    local was = whole.was and whole.was[name]
    if was == nil then was = default end        -- (as M.parse leaves it)
    if not same(tg[name], was) then return tg end
    out = out or util.copy(tg)
    if whole[name] ~= nil then out[name] = whole[name] else out[name] = default end
  end
  out.voice_kept = { tg = tg.voice_kept.tg }
  return out
end

-- A TG (M.parse's form) as a file has it. form: how its voice is there (core.write_tg):
--   "hex"    as the synthesizer keeps it, which is quickest (the DX7's: hex; but for one that has
--            something kept in it)
--   "text"   a voice table, what differs from INIT VOICE, that knows its text (value_text)
--   "json"   a voice table, whole
function M.tg_table(tg, form)
  tg = M.whole_voice(tg)
  local kept = tg.voice_kept or {}
  local out = settings_table(M.schema_of(tg), tg, tg.kept, kept.tg)
  cores.of_file(tg).write_tg(out, tg, kept.voice, form)
  return out
end

-- A performance's TGs 1 to tg_count, sections and settings; extra: the scripts' data. step, if
-- given, is called after each TG (to yield). (Its values are p's own, not copies)
function M.table(p, tg_count, extra, form, step)
  local tgs = {}
  for t = 1, tg_count do
    tgs[t] = M.tg_table(p.tg[t] or {}, form)
    if step then step() end
  end
  local out = settings_table(M.extra_schema, p, p.kept)
  out.tg = tgs
  for _, name in ipairs(M.Tables) do
    if type(p[name]) == "table" and next(p[name]) ~= nil then out[name] = p[name] end
  end
  if extra and next(extra) ~= nil then out.scripts = extra end
  return out
end

-- The names in t (a table of settings) in the order of a file: the schema's, then those that are kept, as
-- they came (lists). And of each group: groups[name]
local function in_order(t, schema, ...)
  local list, seen, groups = {}, {}, {}
  local function add(k, k2)
    local v = t[k]
    local group = k2 ~= nil and type(v) == "table"
    if v == nil or group and v[k2] == nil then return end
    if not seen[k] then seen[k], list[#list + 1] = true, k end
    if not group then return end
    local g = groups[k] or { seen = {} }
    groups[k] = g
    if not g.seen[k2] then g.seen[k2], g[#g + 1] = true, k2 end
  end
  for _, s in ipairs(schema) do
    local group, key = s[1]:match("^([%w_]+)%.([%w_]+)$")
    add(group or s[1], key)
  end
  for i = 1, select("#", ...) do
    for _, e in ipairs((select(i, ...)) or {}) do add(e.path[1], e.path[2]) end
  end
  return list, groups
end

local function value_text(v)
  local known = getmetatable(v)
  if type(v) == "table" and known and known.source then return known.source end         -- (a voice's: patch.short)
  if type(v) == "table" then return (datafile.serialize(v):gsub("\n%s*", " ")) end
  return datafile.value_text(v)
end

-- Lines for t's settings but for those that has says are written: "pitch_bend = { range = 4 },"
local function settings_text(out, indent, has, t, schema, ...)
  local list, groups = in_order(t, schema, ...)
  for _, name in ipairs(list) do
    local v, group = t[name], groups[name]
    local text = not group and not has[name] and value_text(v)
    if group then
      local fields = {}
      for i, k in ipairs(group) do fields[i] = datafile.key_text(k) .. " = " .. value_text(v[k]) end
      text = "{ " .. table.concat(fields, ", ") .. " }"
    end
    if text then out[#out + 1] = indent .. datafile.key_text(name) .. " = " .. text .. "," end
  end
end

-- The text of a performance file for TGs 1..tg_count (tools/ini2lua.py
-- writes the same, its voices as hex), with scripts = extra if extra has
-- anything in it. step, if given, is called after each TG, twice (to yield).
-- hex: the voices as hex, not voice tables (quicker: a voice table takes
-- a few ms on a Pi), but for one that has something kept in it
function M.serialize(p, tg_count, extra, step, hex)
  local root = M.table(p, tg_count, extra, hex and "hex" or "text", step)
  local out = { "-- MiniDexed performance", "return {", "  tg = {" }
  for t, settings in ipairs(root.tg) do
    local tg = p.tg[t] or {}
    if next(settings) == nil then
      out[#out + 1] = ("    {},  -- TG %d"):format(t)
    else
      out[#out + 1] = ("    {  -- TG %d"):format(t)
      -- (the synths' own tables, and what the DX7's has beside the host's, first)
      local first, has = {}, {}
      for name in pairs(settings) do if cores.of_file(tg).First[name] then first[#first + 1], has[name] = name, true end end
      table.sort(first)
      for _, name in ipairs(first) do
        out[#out + 1] = "      " .. name .. " = " .. datafile.serialize(settings[name], "      ") .. ","
      end
      settings_text(out, "      ", has, settings, M.schema_of(tg), tg.kept, tg.voice_kept and tg.voice_kept.tg)
      out[#out + 1] = "    },"
    end
    if step then step() end
  end
  out[#out + 1] = "  },"
  local has = { scripts = extra and next(extra) ~= nil }
  for _, name in ipairs(M.Tables) do
    if type(root[name]) == "table" then
      has[name] = true
      out[#out + 1] = "  " .. name .. " = " .. datafile.serialize(root[name], "  ") .. ","
    end
  end
  settings_text(out, "  ", has, root, M.extra_schema, p.kept)
  if has.scripts then out[#out + 1] = "  scripts = " .. datafile.serialize(extra, "  ") .. "," end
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
-- more: folders of a drive's banks, { { path = "USB:/performance" }, ... }: numbered from M.Banks + 1 on, in the order of their names
function M.list_banks(log, more)
  log = log or warn
  local none, why = lfs.absent(M.Dir)
  if none then
    return nil
  end
  local banks = { names = {}, dirs = {}, last = 0, count = 0, unread = why }
  if why then return banks end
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
  local n = M.Banks
  for _, dir in ipairs(more or {}) do
    local list = {}
    local read, bad = lfs.each(dir.path, function(name, attrs)
      if attrs.mode == "directory" and bit.band(attrs.attrib, 6) == 0 and name:find("^%d+_.") then list[#list + 1] = name end
    end)
    if not read then log(bad) end
    table.sort(list)
    for _, name in ipairs(list) do
      if n >= M.MostBanks then break end
      n = n + 1
      banks.names[n], banks.dirs[n] = name:match("^%d+_(.+)$"), dir.path .. "/" .. name
      banks.count, banks.last = banks.count + 1, n
    end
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
  if bank > M.Banks then return banks.dirs[bank] end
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
  local none, why = lfs.absent(dir)
  if none or why then
    perfs.unread = why
    return perfs
  end
  local inis, unnumbered, first = {}, 0, nil
  local olds, seen = {}, {}     -- files a reset left as their .md-old only (datafile.recover)
  local tmps = {}               -- and never put in place
  local function entry(name, attrs)
    -- hidden (0x02) and system (0x04) entries and directories are
    -- skipped
    local hidden = bit.band(attrs.attrib, 6) ~= 0
    if attrs.mode ~= "directory" and name:sub(-4):lower() == ".ini" then
      inis[#inis + 1] = name:sub(1, -5):lower()
    end
    local number, title = name:match("^(%d+)_(.*)%.[lL][uU][aA]$")
    if not number then number, title = name:match("^(%d+)_(.*)%.[jJ][sS][oO][nN]$") end
    -- (a name with letters that the card's code page has not comes as its short one: 000007~1.LUA)
    if not number then number, title = name:match("^(%d%d%d%d%d%d)~%d+(%.)[lL][uU][aA]$") end
    if title == "." then title = "" end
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
    elseif attrs.mode ~= "directory" and name:sub(-#datafile.Tmp) == datafile.Tmp then
      tmps[#tmps + 1] = name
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
  for _, name in ipairs(tmps) do os.remove(dir .. "/" .. name) end      -- (one being written is open: it stays)
  local ini = 0                         -- (one that was converted stays beside its .lua)
  for _, name in ipairs(inis) do if not seen[name .. M.Extension] then ini = ini + 1 end end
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
