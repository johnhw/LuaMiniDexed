-- synthcore.lua: the synth core, for the rest of the host's Lua.
--
-- The core's core.lua is its description, data only (corespec.lua says what may be in
-- it). Here it becomes what the host asks of any core: its TG settings in a performance
-- file, its voices and banks, its targets, its menu. The engine has only the
-- parameters' names (audio/tgbase.h); each TG's voice is kept here, whole, and the
-- engine is told. A copy of core.lua in SD:/lua/ takes the kernel's place, unless there
-- is a mistake in it.
--
-- In a performance file each core has a table of its own, by its name:
--   { channel = 1, core = { sid = { chip = "8580", bank = 1, voice = 2, voice_data = { ... } } } }
-- The core's own settings of a TG (chip) are "sid.chip" everywhere else.
-- Another core's is kept as it is, and saved again. The DX7's settings have no table:
-- they are beside the host's, under the names lua-1.6 has (M.DX7Settings, a closed list).
--
-- What is not data is in a module of the core's own, that its field code names: a table of
-- parts, each optional. An error in one is reported, and the host does without it:
--   banks()    more voice banks, after the description's (files on the card): a list of
--              { name =, voices = { [n] = a voice, as a file has it } }, n 1 to 128, some
--              of them not there
--   lists      { [list] = { names = fn() -> the texts a string may be, open, step, close } }:
--              the last three, if what the text names has to be got ready (prepare.lua). The
--              engine is given its number then, 0 if it cannot be had
--   looks      { [path] = how a parameter shows and steps, as layout.Looks has it }
--   start()    as Lua starts, before any voice is loaded
--
-- The core dexed is still of the old form: its core.lua has these functions itself, and
-- is what this module returns. What each is: cores/README.md, "The old form".

local core = require "core"
if type(core) == "table" and type(core.voice) == "function" then
  function core.uses() return true end
  return core
end

local util = require "util"
local datafile = require "datafile"
local spec_of = require "corespec"
-- Fault, native, config and synth are required where used: the host's tools load this
-- module, and so does the settings' schema, before there are settings.

local M = {}

M.DX7Settings = { bank = true, voice = true, voice_data = true, ops = true, ops_on = true, overdrive = true,
  cutoff = true, resonance = true, filter = true, compressor = true, phase = true }
local DX7 = "."                 -- (the place of those among the cores' tables, until they are written)

-- The description: the card's if there is one and it is right; else the kernel's own
local spec, refused = core, nil
do
  local mistakes = spec_of.check(spec)
  if #mistakes > 0 then
    refused = table.concat(mistakes, "; ")
    local builtin
    for _, search in ipairs(package.loaders) do         -- (the last: the kernel's modules)
      local found = search("core")
      if type(found) == "function" then builtin = found end
    end
    spec = builtin and builtin("core") or spec
    local own = spec_of.check(spec)
    if #own > 0 then error("core.lua: " .. table.concat(own, "; "), 0) end
  end
end
M.spec = spec
local code = spec.code and require(spec.code) or {}

local params, by_path = spec_of.params(spec.voice)

M.Name, M.NameSize = spec.name, spec.name_size
M.MaxBank, M.PerBank = #spec.banks, 0
for _, bank in ipairs(spec.banks) do M.PerBank = math.max(M.PerBank, #bank.voices) end
if code.banks then M.MaxBank, M.PerBank = 1024, spec_of.MostVoices end          -- (how many there are, the card says)
M.CC = spec.cc or {}

-- Whether it obeys a control of the host's (corespec.Uses), or the four controllers (the
-- mod wheel, foot, breath and pressure) at all: the menus leave out the others
local used = { controllers = spec.controllers ~= nil }
for _, name in ipairs(spec.uses or {}) do used[name] = true end
function M.uses(name) return used[name] == true end
M.StateKeys = {}

---------------------------------------------------------------------------
-- The performance file

M.TGRows = { {
  { "voice_data", "core_voice", {}, doc = "the voice itself, a table: its name, and what is not at its default; empty: the bank's voice" },
} }
local own_rows, own_of = {}, {}         -- the core's own settings of a TG: rows; [name] = row
for _, row in ipairs(spec.tg or {}) do
  local r = { M.Name .. "." .. row[1], row[2], row[3], min = row.min, max = row.max, choices = row.choices,
              doc = row.doc, name = row[1], label = row.label or row[1] }
  own_rows[#own_rows + 1], own_of[row[1]] = r, r
  table.insert(M.TGRows[1], r)
end
M.check = { core_voice = function(v) if type(v) == "table" then return v end end }
M.VoiceKeys = { voice_data = true }

-- A TG as a file has it, as the host reads it: this core's table spread out, and what is
-- other cores' together in core, to be kept
function M.read_tg(file, where, warnings)
  local out, others, kept = {}, {}, {}
  for k, v in pairs(file) do
    if M.DX7Settings[k] then
      others[DX7] = others[DX7] or {}
      others[DX7][k] = v
    elseif k ~= "core" then
      out[k] = v
    end
  end
  local own
  if type(file.core) == "table" then
    for name, t in pairs(file.core) do
      if name == M.Name and type(t) == "table" then own = t else others[name] = t end
    end
  else
    out.core = file.core                -- (not a table: said, and kept)
  end
  for k, v in pairs(own or {}) do
    if k == "bank" or k == "voice" or k == "voice_data" then
      out[k] = v
    elseif own_of[k] then
      if type(out[M.Name]) ~= "table" then out[M.Name] = {} end
      out[M.Name][k] = v
    else
      others[M.Name] = others[M.Name] or {}
      others[M.Name][k] = v
      warnings[#warnings + 1] = ("%score.%s.%s (not a setting)"):format(where, M.Name, tostring(k))
    end
  end
  if next(others) then out.core = others end

  local data = out.voice_data
  if data ~= nil then
    local said = {}
    local voice = type(data) == "table" and spec_of.read_voice(spec, data, said)
    if not voice then
      warnings[#warnings + 1] = where .. "voice_data"
      kept.whole = { voice_data = data }
      out.voice_data = nil
    end
    for _, what in ipairs(said) do
      warnings[#warnings + 1] = ("%svoice_data.%s"):format(where, what)
    end
  end
  return out, kept
end

-- What is this core's in t (a TG's table, by name) gathered in its own table, and the
-- others' put back: { core = , and the DX7's settings } to be in the file with the
-- host's. t loses them
local function gather(t)
  local given = type(t.core) == "table" and t.core or {}
  local out, cores = {}, {}
  for name, x in pairs(given) do
    if name == DX7 then for k, v in pairs(x) do out[k] = v end else cores[name] = x end
  end
  local own = util.copy(cores[M.Name] or {})
  for _, k in ipairs { "bank", "voice", "voice_data" } do own[k], t[k] = t[k], nil end
  for k, v in pairs(type(t[M.Name]) == "table" and t[M.Name] or {}) do own[k] = v end
  t[M.Name] = nil
  cores[M.Name] = next(own) and own or nil
  out.core = next(cores) and cores or type(t.core) ~= "table" and t.core or nil
  t.core = nil
  return out
end

-- perffile.lua's list of a TG's settings, { name, value } each
function M.write_tg(list, indent)
  local t = {}
  for i = #list, 1, -1 do
    local name = list[i][1]
    if name == "core" or name == M.Name or name == "bank" or name == "voice" or name == "voice_data" then
      if list[i].group then
        t[name] = {}
        for _, x in ipairs(list[i][2]) do t[name][x[1]] = x[2] end
      else
        t[name] = list[i][2]
      end
      table.remove(list, i)
    end
  end
  local out, names = gather(t), {}
  for name in pairs(out) do names[#names + 1] = name end
  table.sort(names)
  for i, name in ipairs(names) do
    table.insert(list, i, { name, out[name], source = datafile.serialize(out[name], indent) })
  end
end

-- The same of a TG as the patch editor's JSON has it (perfjson.lua)
function M.json_voice(tg)
  local v = tg.voice_data
  return type(v) == "table" and next(v) and v or nil
end
function M.json_tg(out)
  for k, v in pairs(gather(out)) do out[k] = v end
end

---------------------------------------------------------------------------
-- A value as the menus, CCs and scripts have it: a number; a switch 0 or 1, a choice its
-- place from 0. And as the voice has it: true, "lowpass"

-- The texts a string may be; and the place of one among them, from 0. One that is not there
-- (a file of another card) is put at the end, so that it shows, and can be gone back to
local list_names = {}
local function names_of(list)
  if not list_names[list] then
    local entry = (code.lists or {})[list] or {}
    local ok, names = require("fault").call("core.lua", entry.names or function() return {} end)
    list_names[list] = ok and names or {}
  end
  return list_names[list]
end
local function place(row, v)
  local names = names_of(row.list)
  for i, name in ipairs(names) do if name == v then return i - 1 end end
  names[#names + 1] = v
  return #names - 1
end

local function to_number(row, v)
  if row[2] == "bool" then return v and 1 or 0 end
  if row[2] == "string" then return place(row, v) end
  if row[2] == "choice" then
    for i, c in ipairs(row.choices) do if c == v then return i - 1 end end
    return 0
  end
  return v
end

local function from_number(row, v)
  if row[2] == "bool" then
    if type(v) == "number" then return v >= 0.5 end
  elseif row[2] == "string" then
    if type(v) == "number" then return names_of(row.list)[math.floor(v + 0.5) + 1] end
  elseif row[2] == "choice" then
    if type(v) == "number" then return row.choices[math.floor(v + 0.5) + 1] end
  elseif row[2] == "number" and type(v) == "number" then
    return math.floor(v + 0.5)
  end
  return v
end

local function text_of(row, v)
  v = from_number(row, v)
  if row[2] == "bool" then return v and "On" or "Off" end
  if row[2] == "choice" then return require("fx").label(v) end          -- ("tri_saw": "Tri saw")
  if row[2] == "string" then return v == "" and "-" or tostring(v) end
  if type(v) == "number" then v = util.number_text(math.floor(v * 1000 + 0.5) / 1000) end
  return row.unit and v .. " " .. row.unit or tostring(v)
end

-- What the menus call a parameter, "Width"; and its group, "Osc 2" ("Filter": one that is
-- not numbered)
local function label_of(p) return spec_of.own(p.row, "label") or p.row[1] end
local function group_label(group, n)
  local label = group.label or group.group
  return n and label .. " " .. n or label
end

---------------------------------------------------------------------------
-- The voices, put in synth.lua's table

local number = {}                       -- [path] = the engine's number for it

function M.voice(S, host)
  local ffi, native, fault = require "ffi", require "native", require "fault"
  local state, no_tg = host.state, host.no_tg
  local voices = {}                     -- [tg] = its voice (corespec.lua)
  local own = {}                        -- [tg] = { [name] = }: the TG's own settings (own_rows)
  for tg = 1, native.md_tg_max() do
    own[tg] = {}
    for _, row in ipairs(own_rows) do own[tg][row.name] = row[3] end
  end
  local count = 0
  while true do
    local name = native.md_voice_param_name(count)
    if name == nil then break end
    number[ffi.string(name)], count = count, count + 1
  end
  local values = ffi.new("float[?]", math.max(count, 1))
  -- (now, not at the start: the menus are made before it)
  local cfg = require("config").current
  local not_theirs = cfg and spec_of.configure(spec, cfg.synth.params) or {}

  -- What the voices' strings name, got ready (prepare.lua): [list]; and the TGs whose voice
  -- waits for it: the engine has the one before
  local prepared, waiting = {}, {}

  -- The whole voice to the engine, if what it names is ready; else that comes later
  local function send(tg)
    local voice = voices[tg]
    if not voice or not state(tg) then return end
    waiting[tg] = nil
    for path, n in pairs(number) do
      local p = by_path[path]
      if p and prepared[p.row.list] then
        local got = prepared[p.row.list].want(path .. " " .. tg, tg, voice.values[path])
        if got then values[n] = got else waiting[tg] = true end
      else
        values[n] = p and to_number(p.row, voice.values[path])
          or own_of[path] and to_number(own_of[path], own[tg][path]) or 0
      end
    end
    if not waiting[tg] then native.md_tg_voice_params(tg, values) end
  end
  for name, kind in pairs(code.lists or {}) do
    if kind.open then prepared[name] = require("prepare").new(kind.label or name, kind, send) end
  end
  if next(prepared) then
    function M.tick() for _, p in pairs(prepared) do p.tick() end end
  end
  function S.voice_waits(tg) return waiting[tg] == true end     -- (tests)

  local function play(tg, voice)
    if not state(tg) then return no_tg(tg) end
    S.settle(tg)
    voices[tg] = voice
    send(tg)
    state(tg).voice_kept = nil          -- (another's: synth.keep)
    host.changed()
    return true
  end

  -- The banks: the description's, then the card's
  if code.start then fault.call("core.lua", code.start) end
  local banks = util.copy(spec.banks)
  if code.banks then
    local ok, more = fault.call("core.lua", code.banks)
    for _, bank in ipairs(ok and more or {}) do
      if #banks < M.MaxBank then banks[#banks + 1] = bank end
    end
  end
  -- (one that is not there: the nearest before it, a like one in a General MIDI bank)
  local function bank_voice(b, n)
    local voices_of = (banks[b] or banks[1]).voices
    for i = math.min(n, M.PerBank), 1, -1 do if voices_of[i] then return voices_of[i] end end
    for i = n, M.PerBank do if voices_of[i] then return voices_of[i] end end
    return spec.banks[1].voices[1]
  end
  function S.bank_valid(b) return banks[b] ~= nil end
  function S.bank_next(b, up) return (b - 1 + (up and 1 or -1)) % #banks + 1 end
  function S.bank_name(b) return banks[b] and banks[b].name or "" end
  function S.bank_voice_name(b, n)
    local bank = banks[b]
    return bank and bank.voices[n] and bank.voices[n].name or ""
  end
  function S.load_bank_voice(tg, b, n) return play(tg, spec_of.read_voice(spec, bank_voice(b, n), {})) end
  function S.store_voice() return nil, "this synth's banks are built in: save the performance" end

  function S.voice_name(tg) return state(tg) and voices[tg] and voices[tg].name or "" end
  function S.set_voice_name(tg, name)
    if not state(tg) then return no_tg(tg) end
    voices[tg].name = tostring(name):sub(1, M.NameSize)
    return true
  end

  -- A parameter: its group's number (0: the voice's), and { path, _, label, format, step }
  local fields = {}
  function S.voice_field(path)
    local p = by_path[path]
    if not p then return nil end
    if not fields[path] then
      fields[path] = { path, nil, label_of(p), format = function(v) return text_of(p.row, v) end,
        step = spec_of.own(p.row, "step") or p.row[2] == "real" and (p.row.max - p.row.min) / 100 or nil }
    end
    return p.n or 0, fields[path]
  end
  function S.voice_get(tg, path)
    local p = by_path[path]
    return p and state(tg) and voices[tg] and to_number(p.row, voices[tg].values[path]) or 0
  end
  function S.voice_set(tg, path, v)
    local p = by_path[path]
    if not p then return nil, tostring(path) .. " is not a voice parameter" end
    if not state(tg) then return no_tg(tg) end
    S.settle(tg, path)
    v = from_number(p.row, v)
    local ok, near = spec_of.fits(p.row, v)
    if not ok then v = near end
    if v == nil then return nil, path .. ": not a value of it" end
    spec_of.set(voices[tg], path, v)
    if waiting[tg] or prepared[p.row.list] then
      send(tg)
    elseif number[path] then native.md_tg_voice_param(tg, number[path], to_number(p.row, v)) end
    return true
  end
  function S.voice_part() end           -- (each sets itself alone)
  function S.voice_path() end           -- (no SysEx changes it)

  function S.voice_copy(tg)
    S.settle(tg)
    return util.copy(voices[tg])
  end
  function S.voice_paste(tg, voice) return play(tg, util.copy(voice)) end

  function S.voice_init(tg) return play(tg, spec_of.new_voice(spec)) end

  -- Between two of its voices, each value at a place of its own: one that sounds, as they do
  function S.voice_random(tg)
    local function any()
      local b = math.random(#banks)
      return spec_of.read_voice(spec, bank_voice(b, math.random(M.PerBank)), {})
    end
    local voice, other = any(), any()
    local whole = {}                    -- (a group with a string is one thing: a file and a place in it)
    for _, p in ipairs(params) do if p.row.list then whole[p.group or p] = true end end
    for _, p in ipairs(params) do
      local a, b, x = voice.values[p.path], other.values[p.path], math.random()
      if whole[p.group or p] then b = a end
      if type(a) == "number" then voice.values[p.path] = from_number(p.row, a + (b - a) * x)
      elseif x < 0.5 then voice.values[p.path] = b end
    end
    voice.name = "Random"
    return play(tg, voice)
  end

  function S.voice_hash(tg)
    if not voices[tg] then return 0 end
    local h, text = 0, datafile.serialize(spec_of.write_voice(spec, voices[tg]))
    for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
    return h
  end

  local bindings = { { "voice_data",
    set = function(tg, v)
      local voice = type(v) == "table" and next(v) and spec_of.read_voice(spec, v, {})
      if voice then play(tg, voice) end
    end,
    get = function(tg) return state(tg) and voices[tg] and spec_of.write_voice(spec, voices[tg]) or {} end } }
  for _, row in ipairs(own_rows) do
    bindings[#bindings + 1] = { row[1],
      set = function(tg, v)
        own[tg][row.name] = v
        if number[row.name] and state(tg) and not waiting[tg] then
          native.md_tg_voice_param(tg, number[row.name], to_number(row, v))
          host.changed()
        end
      end,
      get = function(tg) return own[tg][row.name] end }
  end

  return {
    bindings = bindings,
    start = function()
      if refused then fault.warn("core.lua", refused .. ": the built-in one is used") end
      for _, why in ipairs(not_theirs) do fault.warn("synth.params", why) end
      for _, path in ipairs(spec_of.names(spec)) do
        if not number[path] then fault.warn("core.lua", path .. ": the kernel has no such parameter") end
      end
    end,
    boot = S.voice_init,
  }
end

---------------------------------------------------------------------------
-- What the other modules ask

-- midi.lua: no SysEx of its own
function M.sysex(midi)
  function midi.send_voice() return nil, "this synth has no voice SysEx" end
  return { take = function() end, commands = {}, entries = {} }
end

-- menu/layout.lua: the voice editor, a group's parameters in a menu of their own
-- ("voice.osc", one menu for every osc); the TG's own settings; and what a controller moves
function M.menus(layout)
  local after = "@device"
  for _, row in ipairs(own_rows) do
    layout.insert(layout.Menus.tg, after, { row.label, row[1] })
    layout.insert(layout.Menus.all_tgs, nil, { row.label, row[1] })
    after = row[1]
  end
  if spec.controllers then
    local moves = { prefix = layout.Menus.modulation_parameters.prefix, { "Range", "range" } }
    for _, what in ipairs(spec_of.Moved) do
      if spec.controllers[what] then moves[#moves + 1] = { spec.controllers[what], what } end
    end
    layout.Menus.modulation_parameters = moves
  end
  if code.banks then layout.EmptyVoices[""] = true end          -- (a bank's numbers with no voice)
  for path, look in pairs(code.looks or {}) do layout.Looks["voice." .. path] = look end
  for _, p in ipairs(params) do
    if p.row[2] == "string" then
      local name, row = "voice." .. p.path, p.row
      local look = layout.Looks[name] or {}
      layout.Looks[name] = look
      look.range = look.range or function(r) r.max = #names_of(row.list) - 1 return r end
    end
  end
  local items = { prefix = "tg{tg}.voice." }
  local function add(list, rows)
    for _, row in ipairs(rows) do
      if row.group then
        local name, group = "voice." .. row.group, { prefix = items.prefix .. row.group .. (row.count and "{n}." or ".") }
        if row.count then group.part = group_label(row):gsub("%%", "%%%%") .. " %d" end
        add(group, row)
        if #group > 0 then
          layout.Menus[name] = group
          for n = 1, row.count or 1 do
            list[#list + 1] = { group_label(row, row.count and n), menu = name, param = n }
          end
        end
      elseif not spec_of.own(row, "hide") then
        list[#list + 1] = row[1]
      end
    end
  end
  add(items, spec.voice)
  items[#items + 1] = { "Name", "@text", "voice_name" }
  items[#items + 1] = { "Init Voice", "@randomize", "init" }
  items[#items + 1] = { "Randomize", "@randomize", "voice" }
  layout.Menus.edit_voice = items
end

-- targets.lua: "voice.PATH". One that moves at audio rate has a curve, in its own units
function M.voice_target(name)
  local path = name:match("^voice%.(.+)$")
  local p = path and by_path[path]
  if not p then return nil end
  local S, curves = require "synth", require "curves"
  local spread = require("targets").spread
  local row = p.row
  local lo, hi = spec_of.own(row, "min") or 0, spec_of.own(row, "max") or (row.choices and #row.choices - 1 or 1)
  if row[2] == "string" then hi = #names_of(row.list) - 1 end
  local real = row[2] == "real"
  local group = p.group and p.group.group
  local prefix = group and group .. (p.n or "") .. "."
  return { kind = "voice", per_tg = true, min = lo, max = hi, whole = not real,
     key = p.n and ("voice.%s.%s"):format(group, row[1]) or nil,
     part = group and { n = p.n, label = group_label(p.group, p.n), prefix = prefix } or nil,
     fixed = row.move == "no" or not row.min,
     curve = row.move == "audio" and number[path]
       and { id = curves.TargetVoiceParam, param = number[path], scale = 1 } or nil,
     from_cc = function(v) return real and lo + v * (hi - lo) / 127 or spread(v, 0, 127, lo, hi) end,
     get = function(tg) return S.voice_get(tg, path) end,
     set = function(tg, v) return S.voice_set(tg, path, v) end }
end
function M.engine_target() end

return M
