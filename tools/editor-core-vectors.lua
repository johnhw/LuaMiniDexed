-- editor-core-vectors.lua: the golden vectors of a synth core that the patch editor has by its description alone
-- (notes/editor-cores.md): what the Pi's own code (corespec.lua, perffile.lua, synthcore.lua) makes of its voices and
-- of a TG that plays it, for patch_editor/site/js/core/described.js and perffile.js to make the same. Nothing here is
-- one core's: any has them. As JSON:
--
--   paths     its parameters
--   defaults  [path] = as the engine has it, of a voice that says nothing: of those that the engine has
--   voices    { file = a voice's table, out = the same as it is written again, warnings (sorted), values = as the
--             engine has them: [path] = what is not as in defaults; wants = what a text names, as it is got ready
--             (the core's code): { { key =, open = { the native, its arguments } }, ... } }: the factory voices, a new
--             one, each parameter (of the first and the last of its group) at its ends, past them and as what it
--             cannot be, voices at random, and as many damaged: fewer the more parameters there are
--   tgs       { tg = a file's TG, out = the TG as the Pi writes it (perfjson.tg), warnings (sorted), plays = the
--             factory voice that it has, if it has none of its own }
--
-- Usage: luajit tools/editor-core-vectors.lua REPO NAME

local repo, name = arg[1], arg[2]
package.path = ("%s/src/lua/?.lua;%s/src/cores/dexed/lua/?.lua;%s/src/cores/%s/lua/?.lua"):format(repo, repo, repo, name)
package.preload.lfs = function() return {} end          -- (unused here)
_G.print = function(...) io.stderr:write(table.concat({ ... }, "\t"), "\n") end
local ffi = require "ffi"
local called                            -- (the native called last, and its arguments)
-- (a kernel with the DX7 and this one)
local cores_there = { ffi.new("char[?]", 6, "dexed"), ffi.new("char[?]", #name + 1, name) }
package.preload.native = function()
  -- (what the core's code calls is noted)
  local function noted(_, native)
    return function(...)
      called = { native }
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if type(v) == "cdata" then
          local list = {}
          for k = 0, ffi.sizeof(v) / ffi.sizeof("float") - 1 do list[k + 1] = v[k] end
          v = list
        end
        called[i + 1] = v == nil and "none" or v
      end
      return 0
    end
  end
  return setmetatable({ constants = setmetatable({}, { __index = function() return 0 end }),
                        md_core_name = function(i) return cores_there[i] end }, { __index = noted })
end
local json = require "json"
local corespec = require "corespec"
local perf = require "perffile"
local perfjson = require "perfjson"
local util = require "util"

local spec = require(name)
local core = assert(require("cores").by[name], "no such core")
local list = corespec.params(spec.voice)
local number = {}
for i, path in ipairs(corespec.names(spec)) do number[path] = i - 1 end

local code = spec.code and require(spec.code) or {}
local Random = math.max(20, math.floor(600 / #list))

local out = { paths = {}, defaults = json.object {}, voices = {}, tgs = {} }
for i, p in ipairs(list) do out.paths[i] = p.path end
local function engine(p, v) return corespec.to_engine(p.row, v.values[p.path], number) end
local plain = corespec.read_voice(spec, {}, {})
for _, p in ipairs(list) do if number[p.path] then out.defaults[p.path] = engine(p, plain) end end
for _, row in ipairs(spec.tg or {}) do out.defaults[row[1]] = corespec.to_engine(row, row[3], number) end

-- What of a voice is got ready first (synthcore.lua's key_of): of names that are there without a card
local function wants(v)
  local some = {}
  for _, p in ipairs(list) do
    local of = p.row.list and code.lists[p.row.list]
    if of and of.open then
      local group, there = p.path:match("^(.*%.)") or "", false
      for _, name in ipairs(of.names()) do there = there or name == v.values[p.path] end
      local key = of.key and of.key(v.values[p.path], function(name) return v.values[group .. name] end, 1) or v.values[p.path]
      if there and key ~= "" then
        of.open(key)
        some[#some + 1] = { key = key, open = called }
      end
    end
  end
  return #some > 0 and some or nil
end

-- (each value goes through JSON first, as a file's does: a list and an empty table are what JSON makes of them)
local function through(t) return json.decode(json.encode(t)) end
local function voice(t)
  local file = through(t)
  local warnings = {}
  local v = corespec.read_voice(spec, util.copy(file), warnings)
  local values = json.object {}
  for _, p in ipairs(list) do
    local x = number[p.path] and engine(p, v)
    if x ~= false and x ~= out.defaults[p.path] then values[p.path] = x end
  end
  table.sort(warnings)
  out.voices[#out.voices + 1] = { file = json.object(file), out = json.object(corespec.write_voice(spec, v)),
    warnings = warnings, values = values, wants = wants(v) }
end

for _, bank in ipairs(spec.banks or {}) do for _, v in ipairs(bank.voices) do voice(v) end end
voice(corespec.write_voice(spec, corespec.new_voice(spec)))
voice {}

local function alone(path, v)
  local t = { name = "One" }
  util.put(t, path, v)
  voice(t)
end
for _, p in ipairs(list) do
  local row = p.row
  if p.n and p.n > 1 and p.n < p.group.count then goto continue end
  if row.min then
    for _, v in ipairs { row.min, row.max, row.min - 1, row.max + 1, 1e9, row.min + 0.5 } do alone(p.path, v) end
  end
  for _, c in ipairs(row.choices or {}) do alone(p.path, c) end
  for _, v in ipairs { true, false, "x", "", { 1, 2 }, { a = 1 } } do alone(p.path, v) end
  if row.size then alone(p.path, ("x"):rep(row.size)) alone(p.path, ("x"):rep(row.size + 1)) end
  ::continue::
end

math.randomseed(1)
local function any(row)
  if row[2] == "bool" then return math.random(2) == 1
  elseif row[2] == "choice" then return row.choices[math.random(#row.choices)]
  elseif row[2] == "number" then return math.random(row.min, row.max)
  elseif row[2] == "real" then return row.min + math.random(0, 1000) / 1000 * (row.max - row.min) end
  return ""
end
local Odd = { 5, -3, 1e6, 0.25, true, "odd", { 1, "two", { three = 3 } }, { deep = { er = false } }, "" }
local Names = { "aura", "core2", "x1", "width2", "glow" }
for n = 1, 2 * Random do
  local t = { name = "R" .. n }
  for _, p in ipairs(list) do if math.random(3) > 1 then util.put(t, p.path, any(p.row)) end end
  if n > Random then                    -- (damaged)
    for _ = 1, math.random(3) do
      local what, v = math.random(4), Odd[math.random(#Odd)]
      if what == 1 then pcall(util.put, t, list[math.random(#list)].path, v)     -- (its group may be damaged already)
      elseif what == 2 then t[Names[math.random(#Names)]] = v
      elseif what == 3 then t[(list[math.random(#list)].path:match("^[^.]+"))] = v
      else t.name = ({ 12, 1.5, true })[math.random(3)] end
    end
  end
  voice(t)
end

local function tg(t, plays)
  local file = through(t)
  local p, _, warnings = perf.parse({ tg = { util.copy(file) } }, 1)
  local said = {}
  -- (which other synths' sounds are there is said for the whole performance: the editor says it its own way)
  for _, w in ipairs(warnings) do if not w:match("^the sounds of another synth") then said[#said + 1] = w end end
  table.sort(said)
  out.tgs[#out.tgs + 1] = { tg = json.object(file), out = perfjson.tg(p.tg[1]), warnings = said, plays = plays }
end
local function mine(t) return { synth = name, channel = 2, core = { [name] = t } } end
local factory = spec.banks and spec.banks[1].voices
local first = util.copy(out.voices[1].out)    -- (as a file has it: what the description states and is the default anyway is left out there)
tg(mine { voice_data = first })
tg { core = { [name] = { voice_data = first } } }      -- (a kernel with this core alone writes no synth)
tg { synth = name, volume = 80, pan = 200, glow = 5, pitch_bend = { range = 5, shine = 1 }, response = { velocity = "soft" },
     core = { [name] = { voice_data = { name = "Odd", aura = { x = 1 }, [list[1].path:match("^[^.]+")] = "bad" }, sparkle = 3 } } }
tg { synth = name, cutoff = 50, voice_data = { name = "Not its own" }, bank = 3,        -- (the DX7's, and a third's)
     core = { [name] = { voice_data = first }, third = { voice = 2, voice_data = { name = "Third" } } } }
tg(mine { voice_data = "text" })
-- Those of the DX7's settings that it has too (tone.lua), in its own table: each at its most; what is no value of one;
-- and with the DX7's beside the host's
do
  local own, group = {}, nil
  for _, row in ipairs(require("tone").rows(spec)) do
    local choices = row.choices
    util.put(own, row[1], choices and choices[#choices] or row.max or not row[3])
    group = group or row[1]:match("^([^.]+)%.")
  end
  if next(own) then
    local all = util.copy(own)
    all.voice_data = first
    tg(mine(all))
    tg { synth = name, cutoff = 20, compressor = { ratio = 2 }, core = { [name] = all } }
    local bad = { voice_data = first }
    for _, row in ipairs(require("tone").rows(spec)) do util.put(bad, row[1], row.max and row.max + 1 or "none") end
    bad[group].shine = 1
    tg(mine(bad))
  end
end
tg { synth = name, core = "none" }
if factory then
  tg({ synth = name }, factory[1].name)
  tg(mine { bank = 1, voice = #factory }, factory[#factory].name)
  tg(mine { bank = 1, voice = 128 }, factory[#factory].name)
  tg(mine { bank = 9999, voice = 0, voice_data = {} }, (spec.banks[core.MaxBank] or spec.banks[1]).voices[1].name)
  tg(mine { voice = "two" }, factory[1].name)
end

-- Its own settings of a TG: each as it may be, and as it cannot
for _, row in ipairs(spec.tg or {}) do
  local values = { "x", false, 1e9, { a = 1 } }
  for _, v in ipairs(row.choices or { row.min, row.max, true }) do values[#values + 1] = v end
  for _, v in ipairs(values) do tg(mine { voice_data = first, [row[1]] = v }) end
end

-- One case a line, so that a change reads as one
local function lines(cases)
  local text = {}
  for i, c in ipairs(cases) do text[i] = "    " .. json.encode(c) end
  return "[\n" .. table.concat(text, ",\n") .. "\n  ]"
end
io.write("{\n", '  "paths": ', json.encode(out.paths), ",\n", '  "defaults": ', json.encode(out.defaults), ",\n", '  "voices": ', lines(out.voices), ",\n", '  "tgs": ', lines(out.tgs), "\n}\n")
