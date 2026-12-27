-- What a performance file has that this version does not understand is there after a
-- save (kept.lua, perffile.lua, patch.lua). luajit kept.lua REPO
local repo = arg[1]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/src/cores/dexed/lua/?.lua;" .. package.path
package.preload.lfs = function() return {} end
-- (the engine's limits: each voice byte's, as CToneGenerator::VoiceByteMax has them)
local OpMax = { [0] = 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 3, 3, 7, 3, 7, 99, 1, 31, 99, 14 }
local VoiceMax = { [126] = 99, 99, 99, 99, 99, 99, 99, 99, 127, 7, 1, 99, 99, 99, 99, 1, 5, 7, 48 }
package.preload.native = function()
  return setmetatable({ md_voice_byte_max = function(i) return i < 126 and OpMax[i % 21] or VoiceMax[i] or 127 end },
    { __index = function() return function() return 0 end end })
end
local perf = require "perffile"
local perfjson = require "perfjson"
local util = require "util"
local log = require "util".logger
local failed, count = 0, 0
local function check(what, ok, more)
  count = count + 1
  if not ok then failed = failed + 1 print("FAILED " .. what .. ": " .. tostring(more)) end
end
local function parse(root) local p, _, w = perf.parse(root, 1) return p, w end
local function saved(p, hex) return perf.run(perf.serialize(p, 1, nil, nil, hex), "x.lua") end

-- What a file's TG is after a load and a save, as a table; change(p.tg[1]) between them
local function through(tg, change, hex)
  local p, w = parse({ tg = { util.copy(tg) } })
  if change then change(p.tg[1], p) end
  return saved(p, hex).tg[1], w, p
end
local function same(what, tg, hex)
  local out = through(tg, nil, hex)
  check(what, util.same(out, tg), perf.serialize((parse({ tg = { util.copy(tg) } })), 1))
end

same("nothing to keep", { channel = 1, pan = 20 })
same("a setting that is not known", { channel = 1, sparkle = 5 })
same("a table that is not known", { channel = 1, sparkle = { deep = { 1, 2, "a  b" }, on = true } })
same("a name in a group that is not known", { channel = 1, filter = { mode = "svf", formant = 3 } })
same("a name that needs quotes", { channel = 1, ["end"] = 5, ["a b"] = "c" })
same("a choice that is not known", { channel = 1, filter = { mode = "comb", drive = 20 } })
same("a value past the range", { channel = 1, volume = 150, pitch_bend = { range = 24 } })
same("a value of another kind", { channel = 1, mono = "legato" })
same("a value in place of a group", { channel = 1, filter = "comb" })
same("operators that are not valid", { channel = 1, ops = { [2] = { eg_shift = 30 } } })

local out = through({ channel = 1, volume = 150, sparkle = 5, filter = { mode = "comb" } }, function(tg) tg.volume = 90 end)
check("a value set since is the user's; the rest is kept", out.volume == 90 and out.sparkle == 5 and out.filter.mode == "comb", out.volume)
out = through({ channel = 1, filter = "comb" }, function(tg) tg.filter.drive = 5 end)
check("a group in the place of a value, once one is set", type(out.filter) == "table" and out.filter.drive == 5, out.filter)
local _, w = through({ channel = 1, volume = 150, sparkle = 5 })
check("each is said", #w == 2, table.concat(w, ", "))

-- voices
local Voice = { name = "TEST", algorithm = 5, ops = { { level = 90 }, {}, {}, {}, {}, {} } }
local function voice(change) local v = util.copy(Voice) change(v) return { channel = 1, voice_data = v } end
for _, hex in ipairs { false, true } do
  local how = hex and " (a copy to put back)" or ""
  same("a voice's name that is not known" .. how, voice(function(v) v.sub = { level = 3 } v.glow = 2 end), hex)
  same("an operator's" .. how, voice(function(v) v.ops[1].fold = 3 end), hex)
  same("a group's" .. how, voice(function(v) v.lfo = { speed = 20, shape = "x" } end), hex)
  same("a wave no script has defined, and its parameters" .. how,
    voice(function(v) v.ops[1].wave, v.ops[1].amount, v.ops[1].teeth = "my_wave", 20, 7 end), hex)
  same("a wave by a number no wave has" .. how, voice(function(v) v.ops[3].wave = 120 end), hex)
  same("a voice that is refused" .. how, voice(function(v) v.lfo = { wave = "wobble" } end), hex)
  same("operators past the sixth" .. how, voice(function(v) v.ops[7] = { level = 9 } end), hex)
  same("a voice that is no voice" .. how, { channel = 1, voice_data = "not a voice", ops = { { wave = "W5" } }, ops_on = 3 }, hex)
  same("a voice of another kind" .. how, { channel = 1, voice_data = 12 }, hex)
end
same("operators on, of another kind", voice(function() end))
for _, on in ipairs { true, "all", { 1 } } do
  local tg = voice(function() end)
  tg.ops_on = on
  out = through(tg)
  check("operators on, " .. type(on), util.same(out.ops_on, on) and out.voice_data ~= nil, out.ops_on)
end
-- a wave whose script comes after the performance, and one whose script goes
do
  local waves, hooks = require "waves", require "hooks"
  local function define()
    hooks.as("saws", function()
      waves.define("saw", function(n) return { 1, 1 / n } end, { { name = "count", slot = 1, min = 1, max = 16, default = 16 } })
    end)
  end
  local tg = voice(function(v) v.ops[1].wave, v.ops[1].count = "saw", 8 end)
  out = through(tg, define)
  check("a wave defined since is still the voice's", type(out.voice_data) == "table" and out.voice_data.ops[1].wave == "saw"
        and out.voice_data.ops[1].count == 8, type(out.voice_data))
  local loaded = parse({ tg = { util.copy(tg) } })
  waves.release("saws")
  out = saved(loaded).tg[1]
  check("a wave whose script went", type(out.voice_data) == "table" and out.voice_data.ops[1].wave == "saw"
        and out.voice_data.ops[1].count == 8, type(out.voice_data) == "table" and out.voice_data.ops[1].wave)
  hooks.as("zigs", function() waves.define("zig", function() return { 1 } end) end)
  define()
  check("the same script again: its number", waves.find("saw").id == 64 and waves.find("zig").id == 65, waves.find("saw").id)
  waves.release("saws")
  waves.release("zigs")
end
local my = voice(function(v) v.ops[1].wave, v.ops[1].amount, v.glow = "my_wave", 20, 2 end)
local _, w2, p = through(my)
check("a wave no script has defined is said", #w2 == 2 and table.concat(w2):find("my_wave", 1, true), table.concat(w2, ", "))
out = through(my, function(tg) tg.ops = { [1] = { wave = "W5" } } end)
check("another wave set: that one, without the first's parameters",
  out.voice_data.ops[1].wave == "W5" and out.voice_data.ops[1].amount == nil and out.voice_data.glow == 2, out.voice_data.ops[1].wave)
out = through(my, function(tg) tg.voice_kept = nil end)
check("another voice loaded: nothing of the first", out.voice_data.glow == nil and out.voice_data.ops[1].wave == nil)
local refused = voice(function(v) v.lfo = { wave = "wobble" } end)
out = through(refused, function(tg) tg.voice_data = p.tg[1].voice_data end)
check("a voice edited in place of a refused one is saved", out.voice_data.name == "TEST" and out.voice_data.lfo == nil)

-- the performance's own
local root = { tg = { { channel = 1 } }, tempo = 900, glitter = { 1, 2 }, effects = { reverb = { size = 0.5 } } }
p = parse(util.copy(root))
check("the performance's: a tempo past the range, a name that is not known", util.same(saved(p), root), perf.serialize(p, 1))
p.tempo = 100
check("  the tempo set", saved(p).tempo == 100 and saved(p).glitter ~= nil)

for name, value in pairs { effects = 5, mod = true, gamepad = "x", scripts = "y" } do
  root = { tg = { { channel = 1 } }, [name] = value }
  local w
  p, w = parse(util.copy(root))
  check("the performance's: " .. name .. " of another kind, kept and said", util.same(saved(p), root) and #w == 1, perf.serialize(p, 1))
end

-- the JSON
p = parse({ tg = { util.copy(my) } })
p.tg[1].kept = require("kept").add(nil, { "sparkle" }, 5)
local back = perfjson.read(perfjson.text("tg", perfjson.tg(p.tg[1])), "tg")
check("the JSON has them too", back.sparkle == 5 and back.voice_data.glow == 2 and back.voice_data.ops[1].wave == "my_wave", back.voice_data.ops[1].wave)

local keys = perfjson.read('{"format":"minidexed","kind":"tg","version":1,"x":{"0":1,"-1":2,"7":3,"1.5":4,"-0":5,"07":6}}', "tg").x
check("whole numbers as JSON's keys", keys[0] == 1 and keys[-1] == 2 and keys[7] == 3 and keys["1.5"] == 4 and keys["-0"] == 5
      and keys["07"] == 6)

print(("kept: %d checks, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
