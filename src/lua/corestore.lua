-- corestore.lua: what synthcore.lua has for a core with no code of its own for it: its voices, as corespec.lua has them, and
-- its banks.
--
--   corestore.store(c, settings, ready, say, failed)   code.store's functions (c: what synthcore.lua knows of the core)
--   corestore.banks(c, banks)                  code.banks'

local util = require "util"
local spec_of = require "corespec"
-- Native, prepare and ownvoices are required where used: the host's tools load this module.

local Module = {}

---------------------------------------------------------------------------
-- What a voice is. Here corespec.lua's: a name, its values, and what of its file is not
-- understood. A core may have a store of its own (code.store): the same functions

-- settings: the TGs' (synth.heard), with the core's own (own_rows);
-- ready(tg): what the TG's voice names is ready now, and it may be sent; say: how far it is, failed: what there is no getting (prepare.lua)
function Module.store(c, settings, ready, say, failed)
  local M, name, spec, code, by_path, own_of = c.M, c.name, c.spec, c.code, c.by_path, c.own_of
  local number, number_of = c.number, c.number_of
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
  local function key_of(p, voice, tg)
    local key, group = code.lists[p.row.list].key, p.path:match("^(.*%.)") or ""
    local v = voice.values[p.path]
    return key and key(v, function(name) return voice.values[group .. name] end, tg) or v
  end
  for name, kind in pairs(code.lists or {}) do
    if kind.open then prepared[name] = require("prepare").new(kind.label or name, kind, ready, say, failed) end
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
        local got = prepared[p.row.list].want(path .. " " .. tg, tg, key_of(p, voice, tg))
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
    if waiting[tg] or prepared[row.list] or row.made or row.keyed then store.send(tg, voice)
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
function Module.banks(c, banks)
  local M, name, spec = c.M, c.name, c.spec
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

return Module
