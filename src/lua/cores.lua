-- cores.lua: the synth cores of this kernel, and which of them each TG plays (src/cores/README.md).
--
--   cores.list         those there are, in the build's order: synthcore.lua's, each with its Name, Label, ...
--   cores.by[name]     one of them
--   cores.first        what a TG plays that says nothing else
--   cores.several      true: there is a choice. Where there is none nothing here is in the way: the one
--                      core's functions are synth.lua's own, and there is no setting synth
--   cores.of(tg)       a TG's
--   cores.of_file(t)   that of a TG as a performance has it (its setting synth); cores.of_saved(t),
--                      as a file does
--   cores.put(tg, c)   the TG plays core c from now on, with no voice of its own yet (synth.play_synth
--                      is what scripts have): true, or nil and why; it has none then either
--   cores.on_change(fn)   fn(tg) after that
--   cores.params(c, user)   what the setting synth.params has for core c
--
--   cores.voice(S, host), cores.sysex(midi, S)   each core's functions, put in synth.lua's and midi.lua's
--                      tables. One that several have is that of the TG it is called for (its first argument, or
--                      At's); a core's own is as it is, and refuses a TG that plays another. host: synth.lua's
--                      state(tg), no_tg(tg), changed(), whole(v), say (display.message), synth (its table), and
--                      params, the setting synth.params

local spec_of = require "corespec"
local synthcore = require "synthcore"
-- Native and fault are required where used: the host's tools load this module, and the
-- settings' schema does, before there are settings.

local M = { list = {}, by = {}, DX7Settings = synthcore.DX7Settings }

-- (the host's tools say which: SYNTH_CORE, a global)
local function names()
  if rawget(_G, "SYNTH_CORE") then return { SYNTH_CORE } end
  local list = {}
  while true do
    local ok, name = pcall(function() return require("native").md_core_name(#list + 1) end)
    if not ok or type(name) ~= "cdata" or name == nil then break end    -- (a stub's: a number)
    list[#list + 1] = require("ffi").string(name)
  end
  return #list > 0 and list or { "dexed" }
end
for i, name in ipairs(names()) do
  local c = synthcore.new(name, i)
  M.list[i], M.by[name] = c, c
end
M.first, M.several = M.list[1], #M.list > 1

local playing = {}                      -- [tg] = its core, if it is not the first
function M.of(tg) return playing[tg] or M.first end
function M.of_file(t) return M.by[t.synth] or M.first end
-- The core of a TG as a file has it. One that names none is the DX7's, as lua-1.6's are, unless
-- all that it has of a synth is another's (a kernel with one core writes no synth)
function M.of_saved(file)
  if file.synth ~= nil then return M.by[file.synth] or M.first end
  local dx7, only = M.by.dexed or M.first, nil
  for name in pairs(M.DX7Settings) do if file[name] ~= nil then return dx7 end end
  for name in pairs(type(file.core) == "table" and file.core or {}) do
    if only or not M.by[name] then return dx7 end
    only = M.by[name]
  end
  return only or dx7
end

local listeners = {}
function M.on_change(fn) listeners[#listeners + 1] = fn end

function M.put(tg, c)
  local was = M.of(tg)
  if was == c then return true end
  was.leave(tg)
  if require("native").md_tg_core_set(tg, c.number) == 0 then
    return nil, ("TG%d: there is no memory for %s"):format(tg, c.Label)
  end
  playing[tg] = c
  for _, fn in ipairs(listeners) do fn(tg) end
  return true
end

-- Lua starts (again: the TGs may play others of before)
function M.start()
  if not M.several then return end
  local native = require "native"
  for tg = 1, native.md_tg_count() do native.md_tg_core_set(tg, 1) end
  playing = {}
end

---------------------------------------------------------------------------
-- The cores' functions together

-- Where the TG is among the arguments of a function, if it is not the first: it may be left
-- out (a script of lua-1.6's), and is then TG 1
local At = { bank_numbers = 1, bank_valid = 2, bank_name = 2, bank_next = 3, bank_voice_name = 3,
  voice_field = 2, voice_part = 2, voice_path = 2, library = 1 }

-- Into, a table of functions: what parts, { [core] = its table }, have
local function join(into, parts)
  local names = {}
  for _, c in ipairs(M.list) do
    for name, f in pairs(parts[c]) do
      names[name] = names[name] or {}
      names[name][c] = f
      if type(f) ~= "function" then into[name] = f end
    end
  end
  for name, of_core in pairs(names) do
    local count, one = 0, nil
    for _, f in pairs(of_core) do count, one = count + 1, f end
    if type(one) ~= "function" then
      -- (there already)
    elseif count == 1 then
      into[name] = one
    else
      local at = At[name] or 1
      into[name] = function(a, b, c, d, e)
        local tg = a
        if at == 2 then tg = b elseif at == 3 then tg = c end
        local core = M.of(tg)
        local f = of_core[core]
        if not f then return nil, ("TG%s plays %s, which has no %s"):format(tostring(tg), core.Label, name) end
        return f(a, b, c, d, e)
      end
    end
  end
end

function M.voice(S, host)
  local parts, tables = {}, {}
  for _, c in ipairs(M.list) do
    local into, own = S, host
    if M.several then
      into = setmetatable({}, { __index = S })
      own = setmetatable({
        state = function(tg) return M.of(tg) == c and host.state(tg) or nil end,
        no_tg = function(tg)
          if not host.state(tg) then return host.no_tg(tg) end
          return nil, ("TG%d plays %s, not %s"):format(tg, M.of(tg).Label, c.Label)
        end,
      }, { __index = host })
    end
    parts[c], tables[c], c.functions = c.voice(into, own, M.params(c, host.params or {})), into, into
  end
  if M.several then join(S, tables) end
  for _, c in ipairs(M.list) do c.settings = parts[c].settings end
  return {
    start = function(settings) for _, c in ipairs(M.list) do parts[c].start(settings) end end,
    boot = function(tg, s) parts[M.of(tg)].boot(tg, s) end,
  }
end

function M.sysex(midi, S)
  if not M.several then return M.first.sysex(midi, S) end
  local parts, tables = {}, {}
  for _, c in ipairs(M.list) do
    tables[c] = setmetatable({}, { __index = midi })
    parts[c] = c.sysex(tables[c], c.functions)
  end
  join(midi, tables)
  local out = { commands = {}, entries = {} }
  for _, c in ipairs(M.list) do
    for k, v in pairs(parts[c].commands) do out.commands[k] = v end
    for _, e in ipairs(parts[c].entries) do out.entries[#out.entries + 1] = e end
  end
  function out.take(...)
    for _, c in ipairs(M.list) do parts[c].take(...) end
  end
  return out
end

-- What the setting synth.params has for core c: what it says of a parameter is for each synth
-- that has one of the name; in a table by a synth's name, for that one. A name that none has goes
-- to the first, which says so
function M.params(c, user)
  local out = {}
  for name, t in pairs(user) do
    if not M.by[name] then
      local any = false
      for _, x in ipairs(M.list) do any = any or spec_of.configurable(x.spec)[name] ~= nil end
      if spec_of.configurable(c.spec)[name] or not any and c == M.first then out[name] = t end
    end
  end
  for name, t in pairs(type(user[c.Name]) == "table" and user[c.Name] or {}) do out[name] = t end
  return out
end

-- What a CC that is as it comes (midi.cc) moves on a TG whose core has a meaning of its own for it
M.CC = {}
for i = #M.list, 1, -1 do for cc, what in pairs(M.list[i].CC) do M.CC[cc] = what end end

return M
