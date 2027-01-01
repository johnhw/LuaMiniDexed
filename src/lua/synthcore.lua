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
local datafile = require "datafile"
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
    local own = util.copy(cores[M.Name] or {})
    for _, k in ipairs { "bank", "voice", "voice_data" } do own[k], t[k] = t[k], nil end
    for k in pairs(tone_names) do own[k], t[k] = t[k], nil end
    for k, v in pairs(type(t[M.Name]) == "table" and t[M.Name] or {}) do own[k] = v end
    t[M.Name] = nil
    cores[M.Name] = next(own) and own or nil
    if next(cores) or type(t.core) == "table" then t.core = next(cores) and cores or nil end
    for k, v in pairs(given[DX7] or {}) do t[k] = v end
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
  M.names = names_of                      -- (what a string of this list may be)
  local function last_place(row) return #names_of(row.list) + #(others[row.list] or {}) - 1 end

  local MostText = 14                     -- (between the arrows of a 16-column display)
  local function text_of(row, v)
    v = from_number(row, v)
    if row.target and by_path[v] then     -- ("Filter Cutoff")
      local p = by_path[v]
      local text = (p.group and (p.group.label or p.group.group) .. (p.n and " " .. p.n or "") .. " " or "") .. (p.row.label or p.row[1])
      while #text > MostText and text:find(" ") do text = text:gsub("^%S+ ", "") end     -- ("Note Filter Cutoff": "Filter Cutoff")
      return text
    end
    if row.choices == notemod.Sources then return notemod.source_label(v) end
    if row[2] == "bool" then return v and "On" or "Off" end
    if row[2] == "choice" and type(v) == "string" then return kinds.label(v) end   -- ("tri_saw": "Tri saw")
    if row[2] == "string" then return v == "" and "-" or tostring(v) end
    if type(v) == "number" then v = util.number_text(math.floor(v * 1000 + 0.5) / 1000) end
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
  -- What a voice is. Here corespec.lua's: a name, its values, and what of its file is not
  -- understood. A core may have a store of its own (code.store): the same functions

  local number = {}                       -- [path] = the engine's number for it

  -- settings: the TGs' (synth.heard), with the core's own (own_rows);
  -- ready(tg): what the TG's voice names is ready now, and it may be sent; say: how far it is (prepare.lua)
  local function plain_store(settings, ready, say)
    local ffi, native = require "ffi", require "native"
    local count = 0
    while true do
      local name = native.md_voice_param_name(number_of, count)
      if name == nil then break end
      number[ffi.string(name)], count = count, count + 1
    end
    local values = ffi.new("float[?]", math.max(count, 1))
    -- What the voices' strings name, got ready (prepare.lua): [list]; and the TGs whose voice
    -- waits for it: the engine has the one before, or, if that is not to be heard any more
    -- (dropped), the new one with what the kernel has in place of what is not ready
    local prepared, waiting, dropped = {}, {}, {}
    local function held(tg) return waiting[tg] and not dropped[tg] end
    -- What a string's group says of it beside its text: what is made of both (cores/api.md, key)
    local function key_of(p, voice)
      local key, group = code.lists[p.row.list].key, p.path:match("^(.*%.)") or ""
      local v = voice.values[p.path]
      return key and key(v, function(name) return voice.values[group .. name] end) or v
    end
    for name, kind in pairs(code.lists or {}) do
      if kind.open then prepared[name] = require("prepare").new(kind.label or name, kind, ready, say) end
    end

    local store = {}
    function store.fresh() return spec_of.new_voice(spec) end
    store.copy = util.copy
    function store.get(voice, path) return voice.values[path] end
    function store.set(voice, path, v) spec_of.set(voice, path, v) return true end
    function store.part(to, from, part)
      for path, p in pairs(by_path) do
        if p.group and p.group.group .. (p.n or "") == part then spec_of.set(to, path, from.values[path]) end
      end
    end
    function store.name(voice) return voice.name end
    function store.rename(_, voice, name) voice.name = name end

    -- The whole voice, if what it names is ready; else that comes later
    function store.send(tg, voice)
      waiting[tg] = nil
      for path, n in pairs(number) do
        local p = by_path[path]
        if p and prepared[p.row.list] then
          local got = prepared[p.row.list].want(path .. " " .. tg, tg, key_of(p, voice))
          if not got then waiting[tg] = true end
          values[n] = got or 0
        else
          values[n] = p and spec_of.to_engine(p.row, voice.values[path], number)
            or own_of[path] and spec_of.to_engine(own_of[path], settings[tg][own_of[path][1]], number) or 0
        end
      end
      if not held(tg) then native.md_tg_voice_params(tg, values) end
      if not waiting[tg] then dropped[tg] = nil end
    end
    function store.drop(tg) dropped[tg] = true end
    function store.send_one(tg, voice, path)
      local row = by_path[path].row
      if waiting[tg] or prepared[row.list] or row.made then store.send(tg, voice)
      elseif number[path] then native.md_tg_voice_param(tg, number[path], spec_of.to_engine(row, voice.values[path], number)) end
    end
    function store.update(tg, _, voice) store.send(tg, voice) end         -- (the notes play on)

    -- The TG's own setting, beside the voice's in the engine
    function store.send_own(tg, name)
      if number[name] and not held(tg) then
        native.md_tg_voice_param(tg, number[name], spec_of.to_engine(own_of[name], settings[tg][own_of[name][1]], number))
      end
    end
    function store.waits(tg) return waiting[tg] == true end
    -- The TG goes to another synth, and still plays this one: what its voice names is not its any more
    function store.leave(tg)
      for path, n in pairs(number) do
        local p = by_path[path]
        if p and prepared[p.row.list] then
          prepared[p.row.list].want(path .. " " .. tg, tg, "")
          native.md_tg_voice_param(tg, n, 0)
        end
      end
      waiting[tg], dropped[tg] = nil, nil
    end
    if next(prepared) then
      function M.tick()
        for _, p in pairs(prepared) do p.tick() end
      end
    end
    return store
  end

  -- The voice banks: [number] = { name =, voices = }, some of whose voices are not there; the user's
  -- own (ownvoices.lua) is stepped to once it has one. A core may have its own (code.banks gives these functions)
  local function plain_banks(banks)
    local ownvoices, Own = require "ownvoices", spec_of.OwnBank
    banks[Own] = ownvoices.open(name)
    local function valid(b) return banks[b] ~= nil and next(banks[b].voices) ~= nil end
    local function numbers()
      local list = {}
      for b in pairs(banks) do if valid(b) then list[#list + 1] = b end end
      table.sort(list)
      return list
    end
    -- (one that is not there: the nearest before it, a like one in a General MIDI bank)
    local function voice_at(b, n)
      local voices = (valid(b) and banks[b] or banks[1]).voices
      for i = math.min(n, M.PerBank), 1, -1 do if voices[i] then return voices[i] end end
      for i = n, M.PerBank do if voices[i] then return voices[i] end end
      return banks[1].voices[1]
    end
    return {
      valid = valid,
      numbers = numbers,
      next = function(b, up)
        local list = numbers()
        for i = 1, #list do
          local n = list[up and i or #list + 1 - i]
          if up and n > b or not up and n < b then return n end
        end
        return list[up and 1 or #list]
      end,
      name = function(b) return banks[b] and banks[b].name or "" end,
      voice_name = function(b, n)
        local bank = banks[b]
        return bank and bank.voices[n] and bank.voices[n].name or ""
      end,
      load = function(b, n) return spec_of.read_voice(spec, voice_at(b, n), {}) end,
      any = function()                    -- (one of those there are, as likely each)
        local there = {}
        for _, b in ipairs(numbers()) do
          for n = 1, M.PerBank do there[#there + 1] = banks[b].voices[n] end
        end
        return spec_of.read_voice(spec, there[math.random(#there)], {})
      end,
      store = function(b, n, voice)
        if b ~= Own then return nil, ("bank %d is not to be written: bank %d is, %s"):format(b, Own, banks[Own].name) end
        return ownvoices.store(name, banks[Own], n, spec_of.write_voice(spec, voice))
      end,
      keep = function(voice)
        local n, there = ownvoices.keep(name, banks[Own], spec_of.write_voice(spec, voice))
        if not n then return nil, there end
        return Own, n, there
      end,
    }
  end

  ---------------------------------------------------------------------------
  -- The voices, put in synth.lua's table

  local banks                             -- (M.menus asks whether they are stored to)
  local all                               -- (synth.lua's table, with each core's functions as the TG has them)

  -- user: what the setting synth.params has for this core (cores.params)
  function M.voice(S, host, user)
    local native, fault, trace = require "native", require "fault", require "trace"
    all = host.synth
    local state, no_tg = host.state, host.no_tg
    local voices = {}                     -- [tg] = its voice, as it is set
    -- What the matrix has moved of it for now (S.voice_move): [tg] = { values = { [path] = a number },
    -- voice = its voice with those, as the engine has it }
    local moved = {}
    local heard                           -- (below)
    -- (now, not at the start: the menus are made before it)
    local not_theirs = spec_of.configure(spec, user)

    local store
    if code.store then store = code.store(by_path)
    else
      store = plain_store(S.heard, function(tg) if state(tg) and voices[tg] then store.send(tg, heard(tg)) end end, host.say)
    end
    -- Another performance: what the TG plays belongs to the one before, and is not heard once it has a voice
    -- of this one
    function S.voice_drop(tg) if store.drop then store.drop(tg) end end
    -- Whether a TG plays this synth; and it is about to play another: it has no voice of this one any
    -- more (a soundfont that no TG has may go)
    function M.plays(tg) return state(tg) ~= nil end
    function M.leave(tg)
      if store.leave then store.leave(tg) end
      voices[tg], moved[tg] = nil, nil
      for _, row in ipairs(own_rows) do S.heard[tg][row[1]] = nil end
    end
    function S.voice_waits(tg) return store.waits ~= nil and store.waits(tg) end  -- (tests)

    -- A TG's voice; a new one for a TG that has none yet, or does not play
    local function voice_of(tg)
      if not state(tg) then return store.fresh() end
      voices[tg] = voices[tg] or store.fresh()
      return voices[tg]
    end
    -- The voice as the engine is to have it: who changes a TG's (voice_of) asks after it, and sends from
    -- this. path: the parameter set, which is no more moved
    function heard(tg, path)
      local m = moved[tg]
      if m and path then m.values[path] = nil end
      if not m or next(m.values) == nil then
        moved[tg] = nil
        return voice_of(tg)
      end
      m.voice = store.copy(voice_of(tg))
      for p, v in pairs(m.values) do store.set(m.voice, p, from_number(by_path[p].row, v)) end
      return m.voice
    end
    -- Another voice in the place of a TG's, all of it, once the engine is told
    local function put(tg, voice) voices[tg], moved[tg] = voice, nil end

    local library
    -- Another voice for a TG; kept: what its file had that is not understood (synth.keep)
    local function play(tg, voice, kept)
      if not state(tg) then return no_tg(tg) end
      put(tg, voice)
      store.send(tg, voice)
      state(tg).voice_kept = kept
      if library then library.forget(tg) end
      host.changed()
      return true
    end
    -- The library (library.lua), made when it is first asked for: the boot does not wait for it
    if code.library then
      function S.library()
        library = library or require("library").new(code.library(), play)
        return library
      end
    end

    -- The banks: the description's, then the card's
    if code.start then fault.call(File, code.start) end
    do
      local list = util.copy(spec.banks or {})
      local ok, more
      if code.banks then ok, more = fault.call(File, code.banks) end
      if ok and more.load then banks = more
      else
        local b = #list
        for _, bank in ipairs(ok and more or {}) do
          b = b + 1
          if b == spec_of.OwnBank then b = b + 1 end
          if b <= M.MaxBank then list[b] = bank end
        end
        banks = plain_banks(list)
        M.OwnBank = spec_of.OwnBank     -- (the only one that Store writes to)
      end
    end
    S.bank_valid, S.bank_next, S.bank_name, S.bank_voice_name = banks.valid, banks.next, banks.name, banks.voice_name
    S.bank_numbers = banks.numbers
    function S.load_bank_voice(tg, b, n)
      if not state(tg) then return no_tg(tg) end
      return play(tg, banks.load(b, n))
    end
    -- What writes a bank: now, or with done by a job, beside the main loop (a card may pause for seconds in a write, and
    -- the notes with it): then done(what write gave), and true now. The TG then has the voice of the bank and number
    -- that write gives, unless another was chosen for it meanwhile
    local function write_voice(tg, done, write)
      local s = state(tg)
      if not s then return no_tg(tg) end
      local voice, kept = store.copy(voice_of(tg)), s.voice_kept
      local bank, number = s.bank, s.voice
      local function written(b, n, there)
        if not b then return nil, n end
        if state(tg) == s and s.bank == bank and s.voice == number then
          s.bank, s.voice = b, n
          host.changed()
        end
        return b, n, there
      end
      local files, jobs = require "files", require "jobs"       -- (here: a tool that reads the synths has no card)
      if not done then
        jobs.finish("voice")            -- (one being written, maybe to the same file)
        return written(write(voice, kept))
      end
      return jobs.add { kind = "voice", where = "TG" .. tg .. "'s voice", fn = function()
        local b, n, there = written(files.beside(write, voice, kept))
        if not b then return nil, n end
        return true, nil, { b, n, there }
      end, done = function(ok, why, got)
        if ok then done(got[1], got[2], got[3]) else done(nil, why) end
      end }
    end

    -- A TG's voice as it is now (edits and all) stored as voice n of bank b, which the TG then has: true, or nil and
    -- why. With done by a job: done(ok, why)
    function S.store_voice(tg, b, n, done)
      if not banks.store then return nil, "this synth's banks are not to be written: save the performance" end
      local ok, why = write_voice(tg, done and function(bank, err) done(bank and true, not bank and err or nil) end,
        function(voice, kept)
          local stored, err = banks.store(b, n, voice, kept, tg)
          if not stored then return nil, err end
          return b, n
        end)
      if not ok then return nil, why end
      return true
    end

    -- A TG's voice as it is now kept in the favourites, in their first free place, which the TG
    -- then has: its bank and number (and true: it was there already); or nil and why. With done by a job:
    -- done(those)
    function S.keep_voice(tg, done)
      if not banks.keep then return nil, "this synth's banks are not to be written: save the performance" end
      return write_voice(tg, done, banks.keep)
    end

    function S.voice_name(tg) return state(tg) and store.name(voice_of(tg)) or "" end
    function S.set_voice_name(tg, name)
      if not state(tg) then return no_tg(tg) end
      name = tostring(name)
      trace.write("synth", "voice_name tg=%d name=%s", tg, name)
      store.rename(tg, voice_of(tg), name:sub(1, M.NameSize))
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
    -- Its value as the menus have it, a number; and set as one, or by its name (true, "saw").
    -- (synth.voice_get and voice_set, for scripts: the same, but for the DX7's: dx7voice.lua)
    function S.voice_number(tg, path)
      local p = by_path[path]
      return p and state(tg) and to_number(p.row, store.get(voice_of(tg), path)) or 0
    end
    function S.voice_put(tg, path, v)
      local p = by_path[path]
      if not p then return nil, tostring(path) .. " is not a voice parameter" end
      if not state(tg) then return no_tg(tg) end
      local x = from_number(p.row, v)
      local ok, near = spec_of.fits(p.row, x)
      if not ok then x = near end
      if x == nil or not store.set(voice_of(tg), path, x) then
        return nil, ("%s: %s is not a value of it"):format(outside(p), tostring(v))
      end
      store.send_one(tg, heard(tg, path), path)
      return true
    end
    -- One moved for now (a number; nil: as it is set again): heard, and in no getter, menu or file. A set
    -- ends it: what goes on moving it moves it again. And its value as it is heard. (targets.lua's)
    function S.voice_move(tg, path, v)
      if not state(tg) then return end
      if v == nil then return store.send_one(tg, heard(tg, path), path) end
      local m = moved[tg] or { values = {}, voice = store.copy(voice_of(tg)) }
      moved[tg] = m
      m.values[path] = v
      store.set(m.voice, path, from_number(by_path[path].row, v))
      store.send_one(tg, m.voice, path)
    end
    function S.voice_now(tg) return state(tg) and voices[tg] end        -- (the voice itself, to know it again: not to be changed)
    function S.voice_applied(tg, path)
      local m = moved[tg]
      return m and m.values[path] or S.voice_number(tg, path)
    end
    S.voice_get, S.voice_set = S.voice_number, S.voice_put

    -- The group ("op3") that setting a parameter changes more of (its row says affects), for undo
    function S.voice_part(path)
      local p = by_path[path]
      return p and p.row.affects and p.group.group .. p.n or nil
    end
    function S.voice_path() end           -- (no SysEx changes it)

    -- The whole voice, with what its file had that is not understood: put back whole (its
    -- notes may end), or a part of it, the notes playing on
    function S.voice_copy(tg)
      return { synth = name, voice = store.copy(voice_of(tg)), kept = state(tg) and state(tg).voice_kept,
               from = library and library.current(tg), generation = library and library.generation }
    end
    function S.voice_paste(tg, copy, part)
      if copy.synth ~= name then return nil, ("a voice of the synth %s"):format(tostring(copy.synth)) end
      if not part then
        local ok, why = play(tg, store.copy(copy.voice), copy.kept)
        if ok and copy.from then library.has(tg, copy.from, copy.generation) end
        return ok, why
      end
      if not state(tg) then return no_tg(tg) end
      local was, voice = heard(tg), store.copy(voice_of(tg))
      store.part(voice, copy.voice, part)
      put(tg, voice)
      store.update(tg, was, voice)
      S.display_changed()
      return true
    end

    -- A new voice, with the user's init for each parameter that has one (synth.params)
    function S.voice_init(tg)
      local voice = store.fresh()
      for _, p in ipairs(params) do
        local init = spec_of.own(p.row, "init")
        if init ~= nil then store.set(voice, p.path, init) end
      end
      return play(tg, voice)
    end

    -- Between two of its voices, each value at a place of its own: one that sounds, as they do
    local function between()
      local voice, other = banks.any(), banks.any()
      local whole = {}                    -- (a group with a string is one thing: a file and a place in it; so are the routes)
      for _, p in ipairs(params) do if p.row.list or p.row.target then whole[p.group or p] = true end end
      for _, p in ipairs(params) do
        local a, b, x = voice.values[p.path], other.values[p.path], math.random()
        if whole[p.group or p] then b = a end
        if type(a) == "number" and not p.row.choices then voice.values[p.path] = from_number(p.row, a + (b - a) * x)
        elseif x < 0.5 then voice.values[p.path] = b end
      end
      voice.name = "Random"
      return voice
    end
    function S.voice_random(tg) return play(tg, (store.random or between)()) end

    function S.voice_hash(tg)
      if not voices[tg] then return 0 end
      local h, text = 0, datafile.serialize(spec_of.write_voice(spec, voices[tg]))
      for i = 1, #text do h = (h * 31 + text:byte(i)) % 4294967296 end
      return h
    end

    -- What setting one of the TG's settings that are the core's does, and how it is got if not
    -- from the state (synth.lua's Set): [path] = { set = fn(tg, v), get = fn(tg) }; or if it is
    -- in the state, { apply = fn(tg) }
    local settings = {}
    if not code.file then
      settings.voice_data = {
        set = function(tg, v)
          local voice = type(v) == "table" and next(v) and spec_of.read_voice(spec, v, {})
          if not voice then return end
          S.voice_drop(tg)                -- (what is there may be a bank's, which the file is not)
          play(tg, voice)
        end,
        get = function(tg) return state(tg) and voices[tg] and spec_of.write_voice(spec, voices[tg]) or {} end }
    end
    for _, row in ipairs(own_rows) do
      settings[row[1]] = { apply = function(tg) if state(tg) then store.send_own(tg, row.name) end end }
    end

    -- The core's own functions, some in place of these
    local more = {}
    if code.api then
      -- (one that fails is said, and the rest of it goes on without)
      local ok, own_api = fault.call(File, code.api, S, { state = state, no_tg = no_tg, changed = host.changed,
        whole = host.whole, voice = voice_of, heard = heard, play = play, put = put })
      more = ok and own_api or more
      for path, x in pairs(more.settings or {}) do settings[path] = x end
    end

    return {
      settings = settings,
      start = function(cfg)
        if refused then fault.warn(File, refused .. ": the built-in one is used") end
        if broken then fault.warn(File, broken) end
        if (native.md_core_tone(number_of) ~= 0) ~= tone.has(spec) then
          fault.warn(File, "tone: the kernel's class says otherwise")
        end
        for _, why in ipairs(not_theirs) do fault.warn("synth.params", why) end
        for _, path in ipairs(code.store and {} or spec_of.names(spec)) do
          if not number[path] then fault.warn(File, path .. ": the kernel has no such parameter") end
        end
        if more.start then fault.call(File, more.start, cfg) end
      end,
      boot = more.boot or function() end,
    }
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

  -- menu/layout.lua: the voice editor, a group's parameters in a menu of their own
  -- ("voice.osc", one menu for every osc); the TG's own settings; what a controller moves; and
  -- what else the core does there (code.menus)
  function M.menus(layout)
    tone.menus(layout, spec)
    local after = "@device"
    for _, row in ipairs(own_rows) do
      layout.insert(layout.Menus.tg, after, { row.label, row[1] })
      layout.insert(layout.Menus.all_tgs, nil, { row.label, row[1] })
      after = row[1]
      if row.min and (row.step or row.unit) then
        layout.Looks[row[1]] = { step = row.step, format = function(v) return text_of(row, v) end }
      end
    end
    if spec.controllers then
      local moves = { prefix = layout.Menus.modulation_parameters.prefix, { "Range", "range" } }
      for _, what in ipairs(spec_of.Moved) do
        if spec.controllers[what] then moves[#moves + 1] = { spec.controllers[what], what } end
      end
      layout.Menus.modulation_parameters = moves
    end
    if code.library then layout.insert(layout.Menus.tg, "@voice_bank", { "Library", menu = "library" }) end
    layout.EmptyVoices[""] = true                -- (a bank's numbers with no voice)
    for path, look in pairs(code.looks or {}) do layout.Looks["voice." .. path] = look end
    for _, p in ipairs(params) do
      if p.row[2] == "string" then
        local name, row = "voice." .. p.path, p.row
        local look = layout.Looks[name] or {}
        layout.Looks[name] = look
        look.range = look.range or function(r) r.max = last_place(row) return r end
      end
    end
    -- (a route's depth is in its target's units, and goes as far as that does)
    if by_path["route1.target"] then
      layout.Looks["voice.route.depth"] = { range = function(p, _, _, get)
        local at = by_path[from_number(by_path["route1.target"].row, get and get("target") or 0)]
        local row = at and at.row or { min = -1, max = 1 }
        local span = row.max - row.min
        p.min, p.max, p.step = -span, span, span > 20 and 1 or span / 100
        p.format = function(v) return text_of({ nil, "real", unit = row.unit }, v) end
        return p
      end }
    end
    local items = { prefix = "tg{tg}.voice." }
    local function add(list, rows)
      for _, row in ipairs(rows) do
        if row.group then
          local name = row.menu or "voice." .. row.group
          local before = spec.bare and row.count and "tg{tg}." or items.prefix
          local group = { prefix = before .. row.group .. (row.count and "{" .. row.group .. "}." or ".") }
          if row.count then
            local label = group_label(row)
            group.part = label:find("%d", 1, true) and label or label:gsub("%%", "%%%%") .. " %d"
            group.short = row.short and row.short .. "%d"
          elseif row.titled then group.part, group.short = group_label(row):gsub("%%", "%%%%"), row.short
          end
          add(group, row)
          if #group > 0 then
            layout.Menus[name] = group
            for n = 1, row.count or 1 do
              list[#list + 1] = { group_label(row, row.count and n), menu = name, param = n }
            end
          end
        elseif not spec_of.own(row, "hide") then
          list[#list + 1] = row.was and { false, row[1], was = row.was } or row[1]
        end
      end
    end
    add(items, spec.voice)
    items[#items + 1] = { "Name", "@text", "voice_name" }
    if banks.store then items[#items + 1] = { "Store", "@store", writes = true } end
    if banks.keep then items[#items + 1] = { "Keep", "@keep", writes = true } end
    items[#items + 1] = { "Init Voice", "@randomize", "init" }
    items[#items + 1] = { "Randomize", "@randomize", "voice" }
    layout.Menus.edit_voice = items
    if code.menus then require("fault").call(File, code.menus, layout) end
  end

  -- targets.lua: "voice.PATH" (a bare core's "op3.level" too). One that moves at audio rate has
  -- a curve, in its own units: curve_of(the engine's number for it)
  function M.voice_target(name, curve_of)
    local p = by_path[name:match("^voice%.(.+)$")]
    if not p and spec.bare and by_path[name] and by_path[name].n then p = by_path[name] end
    if not p then return nil end
    local S, path, row = all, p.path, p.row
    local lo, hi = spec_of.own(row, "min") or 0, spec_of.own(row, "max") or (row.choices and #row.choices - 1 or 1)
    if row[2] == "string" then hi = last_place(row) end
    local group = p.group and p.group.group
    return { kind = "voice", per_tg = true, min = lo, max = hi, numbers = true,
       -- (its range as the user has it: synth.params)
       row = setmetatable({ min = row.min and lo, max = row.min and hi }, { __index = row }),
       key = p.n and ("%s%s.%s"):format(spec.bare and "" or "voice.", group, row[1]) or nil,
       part = group and { n = p.n, label = group_label(p.group, p.n), short = p.group.short and p.group.short .. (p.n or ""), prefix = group .. (p.n or "") .. "." } or nil,
       fixed = row.move == "no" or not row.min and row.move ~= "step",
       curve = (row.move == "audio" or row.move == "note") and curve_of(number[path]) or nil,
       get = function(tg) return S.voice_number(tg, path) end,
       set = function(tg, v) return S.voice_put(tg, path, v) end,
       move = function(tg, v) S.voice_move(tg, path, v) end,
       applied = function(tg) return S.voice_applied(tg, path) end }
  end

  -- targets.lua: "brighter" and "longer", 0 to 99: what every synth has under one name, whichever of its parameters
  -- it takes (the description's feel = { brighter = { ["filter.cutoff"] = 60 } }: how far each goes at 99; or
  -- code.feel(voice, name), such a table for that voice). Only moved, never saved: 0 is the voice as it is
  local feel = {}                       -- [name] = { [tg] = { v =, voice =, moves = } }
  function M.feel_target(name)
    if name ~= "brighter" and name ~= "longer" or not (code.feel or spec.feel and spec.feel[name]) then return nil end
    local S, now = all, feel[name] or {}
    feel[name] = now
    local function set(tg, v)
      local is, voice = now[tg], S.voice_now(tg)
      -- (another voice: the moves of the one before have gone with it)
      if is and is.voice == voice then
        for path in pairs(is.moves) do S.voice_move(tg, path, nil) end
      end
      now[tg] = nil
      if not voice or not v or v <= 0 then return end
      local moves = code.feel and code.feel(voice, name) or spec.feel[name]
      for path, by in pairs(moves) do
        local row = by_path[path].row
        local lo, hi = spec_of.own(row, "min"), spec_of.own(row, "max")
        local to = S.voice_number(tg, path) + by * v / 99
        S.voice_move(tg, path, util.clamp(row[2] == "number" and math.floor(to + 0.5) or to, lo, hi))
      end
      now[tg] = { v = v, voice = voice, moves = moves }
    end
    return { kind = "engine", per_tg = true, row = { name, "number", 0, min = 0, max = 99 }, min = 0, max = 99, numbers = true,
       get = function() return 0 end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        set(tg, util.clamp(v, 0, 99))
        return true
       end,
       move = set,
       applied = function(tg)
        local is = now[tg]
        return is and is.voice == S.voice_now(tg) and is.v or 0
       end }
  end

  -- targets.lua: how a core's own TG setting may be moved: its curve (nil: none, it is in steps), and true
  -- if it may not be. The engine has it beside the voice's parameters
  function M.setting_moves(name, curve_of)
    local row = own_of[name:match("^" .. M.Name .. "%.(.+)$")]
    if not row then return nil end
    return row.move == "audio" and curve_of(number[row.name]) or nil, row.move == "no"
  end

  -- targets.lua: what is only moved, never saved (live), the C++'s curve targets of these names;
  -- a value set goes through code.live
  M.Live = spec.live or {}                -- (its rows and groups, as the description has them)
  local live = select(2, spec_of.params(M.Live))
  function M.engine_target(name, host)
    local p = live[name]
    if not p then return nil end
    local row, c = p.row, host.curve_of(name, 1)
    local whole = row[2] == "number"
    return { kind = "engine", per_tg = true, row = row, min = row.min, max = row.max, numbers = true, curve = c,
       key = p.n and p.group.group .. "." .. row[1] or nil,
       get = function(tg) return host.curve_value(c, tg, true) end,
       set = function(tg, v)
        if type(v) ~= "number" then return nil, name .. ": a number" end
        v = util.clamp(whole and math.floor(v + 0.5) or v, row.min, row.max)
        if tg <= require("native").md_tg_count() then code.live(tg, name, v) end
        return true
       end }
  end

  return M
end

return Core
