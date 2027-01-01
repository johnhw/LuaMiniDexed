-- synthcore.lua: a synth core, for the rest of the host's Lua, which has them from cores.lua:
--
--   synthcore.new(name, number)   the one of that name, the kernel's number-th
--
-- Its description is the module of its name (pad.lua), data only (corespec.lua says what may be
-- in it). Here it becomes what the host asks of any core: its TG settings in a performance
-- file, its voices and banks, its targets, its menu. The engine has only the
-- parameters' names (audio/tgbase.h); each TG's voice is kept here, whole, and the
-- engine is told. A copy of the description in SD:/lua/ takes the kernel's place, unless there
-- is a mistake in it, or it means something else by a parameter.
--
-- In a performance file each core has a table of its own, by its name:
--   { channel = 1, core = { sid = { chip = "8580", bank = 1, voice = 2, voice_data = { ... } } } }
-- The core's own settings of a TG (chip) are "sid.chip" everywhere else.
-- Another core's is kept as it is, and saved again. The DX7's settings have no table:
-- they are beside the host's, under the names lua-1.6 has (Core.DX7Settings, a closed list;
-- its description says bare). A TG's filter and compressor (tone.lua) are in the core's
-- table too, in a file: { core = { pad = { cutoff = 60 } } }, but "cutoff" everywhere else.
--
-- What is not data is in a module of the core's own, that its field code names: a table of
-- parts, each optional. What each is, and what an error in it does, is in cores/api.md; the
-- DX7 has most of them (cores/dexed/lua/dx7.lua):
--   start, banks, lists, looks, menus, live, sysex, file, store, api
--
-- What a voice is, only its store knows (below; the DX7's: bytes): here it is a thing to
-- copy, to ask and set a parameter of, and to give the engine.

local util = require "util"
local kinds = require "kinds"
local spec_of = require "corespec"
local notemod = require "notemod"
local tone = require "tone"
-- Fault, native, trace, prepare and library are required where used: the host's tools load this
-- module, and so does the settings' schema, before there are settings.

local Core = {}

Core.DX7Settings = { bank = true, voice = true, voice_data = true, ops = true, ops_on = true,
  cutoff = true, resonance = true, filter = true, compressor = true, phase = true }
local DX7 = "."                 -- (the place of those among the cores' tables, until they are written)

-- The core name, the kernel's number_of-th
function Core.new(name, number_of)
  local M = { number = number_of }
  local File = name .. ".lua"           -- (where a problem is said to be)

  -- The description: the card's if there is one, it is right, and it says of every parameter
  -- what the kernel's own does (corespec.unlike); else the kernel's own. (One that raises an error
  -- as it runs, or as it is looked through, is wrong like any other: the start does not end with it)
  local read, spec = pcall(require, name)
  local refused
  do
    local search = package.loaders        -- (the last: the kernel's modules)
    local on_card = false
    for i = 1, #search - 1 do
      local found = search[i](name)
      on_card = on_card or type(found) == "function"
    end
    local found = on_card and search[#search](name)
    local own = type(found) == "function" and found(name)         -- (the host's tools have none)
    local mistakes = { not read and tostring(spec) or nil }
    if read then
      local ok, found = pcall(function()
        local m = spec_of.check(spec)
        return own and #m == 0 and spec_of.unlike(spec, own) or m
      end)
      mistakes = ok and found or { tostring(found) }
    end
    if #mistakes > 0 then
      local more = #mistakes - 3
      refused = table.concat(mistakes, "; ", 1, math.min(3, #mistakes)) .. (more > 0 and ("; and %d more"):format(more) or "")
      if not own then error(File .. ": " .. refused, 0) end
      spec = own
    end
  end
  spec_of.complete(spec)
  M.spec = spec
  local code, broken = {}, nil
  if spec.code then
    local ok, found = pcall(require, spec.code)
    if ok then code = found else broken = tostring(found) end
  end

  local params, by_path = spec_of.params(spec.voice)

  M.Name, M.NameSize, M.Label = name, spec.name_size, spec.label
  do
    -- (a bank has room for as many voices as there are programs, whatever it has now: one more
    -- moves no other)
    M.MaxBank = spec_of.max_bank(spec, code.banks)
    M.PerBank = spec.per_bank or spec_of.MostVoices
  end
  M.CC = spec.cc or {}
  M.DetuneCents = spec.detune_cents or 1        -- (a step of the TG setting detune)

  -- Whether it obeys a control of the host's (corespec.Uses), or the four controllers (the
  -- mod wheel, foot, breath and pressure) at all: the menus leave out the others
  function M.uses(name)
    if name == "controllers" then return spec.controllers ~= nil end
    return spec_of.obeys(spec, name)
  end

  -- A parameter's name outside the core: "voice.osc2.width"; the DX7's operators' are bare
  local function outside(p) return (spec.bare and p.n and "" or "voice.") .. p.path end

  ---------------------------------------------------------------------------
  -- The performance file

  local tone_rows, tone_names = tone.rows(spec), tone.has(spec) and tone.Names or {}
  local function by_place(rows)           -- (each group of them after the row it names)
    local groups = {}
    for _, row in ipairs(rows) do
      if #groups == 0 or row.after and row.after ~= groups[#groups].after then groups[#groups + 1] = { after = row.after } end
      table.insert(groups[#groups], row)
    end
    return groups
  end
  M.TGRows = { {
    { "voice_data", "core_voice", {}, doc = "the voice itself, a table: its name, and what is not at its default; empty: the bank's voice" },
  } }
  local own_rows, own_of = {}, {}         -- the core's own settings of a TG: rows; [name] = row
  for _, row in ipairs(not spec.bare and spec.tg or {}) do
    local r = { M.Name .. "." .. row[1], row[2], row[3], min = row.min, max = row.max, choices = row.choices,
                doc = row.doc, name = row[1], label = row.label or row[1], move = row.move, step = row.step, unit = row.unit }
    own_rows[#own_rows + 1], own_of[row[1]] = r, r
    table.insert(M.TGRows[1], r)
  end
  for _, group in ipairs(by_place(tone_rows)) do M.TGRows[#M.TGRows + 1] = group end
  M.check = { core_voice = function(v) if type(v) == "table" then return v end end }
  M.VoiceKeys = { voice_data = true }

  -- A TG as a file has it, as the host reads it: this core's table spread out, and what is
  -- other cores' together in core, to be kept
  function M.read_tg(file, where, warnings)
    local out, others, kept = {}, {}, {}
    for k, v in pairs(file) do
      if Core.DX7Settings[k] then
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
      if k == "bank" or k == "voice" or k == "voice_data" or tone_names[k] then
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

  -- What is this core's in t (a TG's table, by name) put in its own table, and the others' back:
  -- { core = , and the DX7's settings beside the host's }
  function M.own_table(t)
    local given, cores = type(t.core) == "table" and t.core or {}, {}
    for name, x in pairs(given) do if name ~= DX7 then cores[name] = x end end
    local own = type(cores[M.Name]) == "table" and util.copy(cores[M.Name]) or {}
    for _, k in ipairs { "bank", "voice", "voice_data" } do own[k], t[k] = t[k], nil end
    for k in pairs(tone_names) do own[k], t[k] = t[k], nil end
    for k, v in pairs(type(t[M.Name]) == "table" and t[M.Name] or {}) do own[k] = v end
    t[M.Name] = nil
    cores[M.Name] = next(own) and own or nil
    if next(cores) or type(t.core) == "table" then t.core = next(cores) and cores or nil end
    for k, v in pairs(type(given[DX7]) == "table" and given[DX7] or {}) do t[k] = v end
  end

  -- The voice of a TG (perffile.parse's form), a voice table; nil: it has none (the bank's)
  function M.json_voice(tg)
    local v = tg.voice_data
    return type(v) == "table" and next(v) and v or nil
  end

  -- out, a TG as a file is to have it (perffile.tg_table), with what is the core's in its place;
  -- and which names of it are written first
  function M.write_tg(out, tg, _, form)
    if form == "json" and M.json_voice(tg) then out.bank, out.voice = nil, nil end      -- (it says all)
    M.own_table(out)
  end
  M.First = setmetatable({ core = true }, { __index = Core.DX7Settings })

  -- A core with a form of its own for its voice there (code.file, the DX7's): its rows after the
  -- TG's, which are among the host's (bare)
  if code.file then
    local form = code.file
    local rows = util.copy(tone_rows)
    for _, row in ipairs(spec.tg or {}) do rows[#rows + 1] = row end
    M.TGRows, M.VoiceKeys, M.check = by_place(rows), {}, form.check or {}
    M.TGRows[#M.TGRows + 1] = form.rows
    for _, row in ipairs(form.rows) do M.VoiceKeys[row[1]] = true end
    M.read_tg, M.write_tg, M.json_voice, M.own_table, M.First = form.read, form.write, form.json, nil, {}
  end

  -- What a TG's file had for this core while another's played it (read_tg's core), dropped from it
  function M.drop_kept(raw)
    raw[M.Name] = nil
    if code.file then raw[DX7] = nil end
  end

  ---------------------------------------------------------------------------
  -- A value as the menus, CCs and scripts have it is a number, and as the voice has it true or
  -- "lowpass" (kinds.lua)
  local to_number, from_number = kinds.to_number, kinds.from_number

  -- The texts a string may be; and the place of one among them, from 0. One that is not there
  -- (a file of another card) has a place after the last, so that it shows, and can be gone back to
  local others = {}                       -- [list] = those
  local function names_of(list)
    local entry = (code.lists or {})[list]
    local ok, names = require("fault").call(File, entry and entry.names or function() return {} end)
    return ok and names or {}
  end
  local function place(row, v)
    local names, more = names_of(row.list), others[row.list] or {}
    for i, name in ipairs(names) do if name == v then return i - 1 end end
    for i, name in ipairs(more) do if name == v then return #names + i - 1 end end
    others[row.list], more[#more + 1] = more, v
    return #names + #more - 1
  end
  for _, p in ipairs(params) do           -- (for kinds.lua)
    local row = p.row
    if row[2] == "string" then
      row.names = function() return names_of(row.list) end
      row.place = function(v) return place(row, v) end
      row.named = function(n)
        local names = names_of(row.list)
        return names[n + 1] or (others[row.list] or {})[n + 1 - #names]
      end
    end
  end
  M.OfTG = {}                             -- (the parameters that are a TG's number: performance.take)
  for _, p in ipairs(params) do if p.row.of_tg then M.OfTG[#M.OfTG + 1] = p.path end end
  M.names = names_of                      -- (what a string of this list may be)
  local function last_place(row) return #names_of(row.list) + #(others[row.list] or {}) - 1 end

  local MostText = 14                     -- (between the arrows of a 16-column display)
  local function text_of(row, v)
    v = from_number(row, v)
    if row.target and by_path[v] then     -- ("Filter Cutoff")
      local p = by_path[v]
      local of, own = p.group and (p.group.label or p.group.group) or "", p.row.label or p.row[1]
      local first = of:match("^(%S+) %S")
      if first and not p.n and #first + 1 + #own <= MostText then return first .. " " .. own end         -- ("Note Cutoff": the TG has a filter too)
      local text = (p.group and (p.group.label or p.group.group) .. (p.n and " " .. p.n or "") .. " " or "") .. (p.row.label or p.row[1])
      while #text > MostText and text:find(" ") do text = text:gsub("^%S+ ", "") end
      return text
    end
    if row.choices == notemod.Sources then return notemod.source_label(v) end
    if row[2] == "bool" then return v and "On" or "Off" end
    if row.texts then return row.texts[to_number(row, v) + 1] end
    if row[2] == "choice" and type(v) == "string" then return kinds.label(v) end   -- ("tri_saw": "Tri saw")
    if row[2] == "string" then return v == "" and "-" or tostring(v) end
    if type(v) == "number" then return kinds.number_text(row, v) end
    return kinds.with_unit(tostring(v), row.unit)
  end

  -- What the menus call a parameter, "Width"; and its group, "Osc 2" ("Filter": one that is
  -- not numbered)
  local function label_of(p) return spec_of.own(p.row, "label") or p.row[1] end
  M.label = label_of
  local function group_label(group, n)
    local label = group.label or group.group
    if n and label:find("%d", 1, true) then return (label:gsub("%%d", n)) end     -- ("Osc%d": "Osc2")
    return n and label .. " " .. n or label
  end

  ---------------------------------------------------------------------------
  -- What the other modules ask

  -- midi.lua: SysEx for the TGs
  function M.sysex(midi, S)
    local ok, own_sysex
    if code.sysex then ok, own_sysex = require("fault").call(File, code.sysex, midi, S) end
    if ok and own_sysex then return own_sysex end
    function midi.send_voice() return nil, "this synth has no voice SysEx" end
    return { take = function() end, commands = {}, entries = {} }
  end

  -- What is in files of its own has this of the core; c.banks and c.all come with its voices (M.voice),
  -- and what number holds: [path] = the engine's number for it
  local c = { M = M, name = name, spec = spec, code = code, File = File, params = params, by_path = by_path,
              own_rows = own_rows, own_of = own_of, number = {}, number_of = number_of,
              text_of = text_of, last_place = last_place, group_label = group_label, label_of = label_of, outside = outside,
              refused = refused, broken = broken }
  require("corevoice").install(c)
  require("coreasked").install(c)

  return M
end

return Core
