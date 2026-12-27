-- editor-core-vectors.lua: the golden vectors of a synth core that the patch editor has by its description alone
-- (notes/editor-cores.md): what the Pi's own code (corespec.lua, perffile.lua, synthcore.lua) makes of its voices and
-- of a TG that plays it, for patch_editor/site/js/core/described.js and perffile.js to make the same. Nothing here is
-- one core's: any has them. As JSON:
--
--   names     its parameters, as `values` below has them
--   voices    { file = a voice's table, out = the same as it is written again, warnings (sorted), values = as the
--             engine has them }: the factory voices, a new one, each parameter at its ends, past them and as what it
--             cannot be, Random voices, and as many damaged
--   tgs       { tg = a file's TG, out = the TG as the Pi writes it (perfjson.tg), warnings (sorted), plays = the
--             factory voice that it has, if it has none of its own }
--
-- Usage: luajit tools/editor-core-vectors.lua REPO NAME

local repo, name = arg[1], arg[2]
local Random = 200
package.path = ("%s/src/lua/?.lua;%s/src/cores/dexed/lua/?.lua;%s/src/cores/%s/lua/?.lua"):format(repo, repo, repo, name)
package.preload.lfs = function() return {} end          -- (unused here)
_G.print = function(...) io.stderr:write(table.concat({ ... }, "\t"), "\n") end
local ffi = require "ffi"
-- (a kernel with the DX7 and this one)
local cores_there = { ffi.new("char[?]", 6, "dexed"), ffi.new("char[?]", #name + 1, name) }
package.preload.native = function()
  return setmetatable({ constants = setmetatable({}, { __index = function() return 0 end }),
                        md_core_name = function(i) return cores_there[i] end },
    { __index = function() return function() return 0 end end })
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

local out = { names = {}, voices = {}, tgs = {} }
for _, p in ipairs(list) do if number[p.path] then out.names[#out.names + 1] = p.path end end

-- (each value goes through JSON first, as a file's does: a list and an empty table are what JSON makes of them)
local function through(t) return json.decode(json.encode(t)) end
local function voice(t)
  local file = through(t)
  local warnings = {}
  local v = corespec.read_voice(spec, util.copy(file), warnings)
  local values = {}
  for _, p in ipairs(list) do
    if number[p.path] then values[#values + 1] = corespec.to_engine(p.row, v.values[p.path], number) end
  end
  table.sort(warnings)
  out.voices[#out.voices + 1] = { file = json.object(file), out = json.object(corespec.write_voice(spec, v)),
    warnings = warnings, values = values }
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
  if row.min then
    for _, v in ipairs { row.min, row.max, row.min - 1, row.max + 1, 1e9, row.min + 0.5 } do alone(p.path, v) end
  end
  for _, c in ipairs(row.choices or {}) do alone(p.path, c) end
  for _, v in ipairs { true, false, "x", "", { 1, 2 }, { a = 1 } } do alone(p.path, v) end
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
local first = util.copy(out.voices[1].file)
tg(mine { voice_data = first })
tg { core = { [name] = { voice_data = first } } }      -- (a kernel with this core alone writes no synth)
tg { synth = name, volume = 80, pan = 200, glow = 5, pitch_bend = { range = 5, shine = 1 }, response = { velocity = "soft" },
     core = { [name] = { voice_data = { name = "Odd", aura = { x = 1 }, [list[1].path:match("^[^.]+")] = "bad" }, sparkle = 3 } } }
tg { synth = name, cutoff = 50, voice_data = { name = "Not its own" }, bank = 3,        -- (the DX7's, and a third's)
     core = { [name] = { voice_data = first }, third = { voice = 2, voice_data = { name = "Third" } } } }
tg(mine { voice_data = "text" })
tg { synth = name, core = "none" }
if factory then
  tg({ synth = name }, factory[1].name)
  tg(mine { bank = 1, voice = #factory }, factory[#factory].name)
  tg(mine { bank = 1, voice = 128 }, factory[#factory].name)
  tg(mine { bank = 9999, voice = 0, voice_data = {} }, spec.banks[#spec.banks].voices[1].name)
  tg(mine { voice = "two" }, factory[1].name)
end

-- One case a line, so that a change reads as one
local function lines(cases)
  local text = {}
  for i, c in ipairs(cases) do text[i] = "    " .. json.encode(c) end
  return "[\n" .. table.concat(text, ",\n") .. "\n  ]"
end
io.write("{\n", '  "names": ', json.encode(out.names), ",\n", '  "voices": ', lines(out.voices), ",\n", '  "tgs": ', lines(out.tgs), "\n}\n")
