-- corespec-test.lua (corespec-test.sh): descriptions, right and wrong; voices of a newer
-- version; the user's own ways; and the files of the core square: its own, the DX7's,
-- another core's, as they come back from a save.
-- lualint: globals SYNTH_CORE (as the kernel sets it)
local src = arg[1]
package.path = src .. "/lua/?.lua;" .. src .. "/cores/square/lua/?.lua;" .. package.path
package.preload.lfs = function() return {} end
local corespec = require "corespec"
local util = require "util"
local datafile = require "datafile"

local count, failed = 0, 0
local function check(ok, what, more)
  count = count + 1
  if not ok then
    failed = failed + 1
    print(("FAILED %s: %s"):format(what, type(more) == "table" and datafile.serialize(more) or tostring(more)))
  end
end

-- A description with each thing in it
local function sid()
  return { name = "sid", label = "Quad SID", name_size = 16, uses = { "pitch_bend", "mono" },
    voice = {
      { "cutoff", "number", 1024, min = 0, max = 2047, move = "audio" },
      { "filter.mode", "choice", "lowpass", choices = { "lowpass", "bandpass", "highpass" } },
      { "tone", "real", 0.5, min = 0, max = 1, init = 0.7 },
      { group = "osc", count = 3, label = "Osc",
        { "width", "number", 2048, min = 0, max = 4095, move = "audio" },
        { "level", "number", 15, min = 0, max = 15, each = { 15, 0, 0 } },
        { "sync", "bool", false } } },
    cc = { [74] = "voice.cutoff" },
    banks = { { name = "Factory", voices = { { name = "Lead", osc1 = { width = 1000 } }, { name = "Two", osc2 = { level = 9 } } } } } }
end
local errors = corespec.check(sid())
check(#errors == 0, "a right one", errors)

-- What dx7voice.lua has for synthcore.lua, dx7.lua passes on: a new one left out there did nothing, and nobody was told
do
  local function text(name) local f = assert(io.open(src .. "/cores/dexed/lua/" .. name .. ".lua")) local s = f:read("*a") f:close() return s end
  local list, n = text("dx7"):match("ipairs (%b{}) do\n  M%[name%]") or "", 0
  for name in text("dx7voice"):gmatch("\nfunction D%.([%w_]+)") do
    n = n + 1
    check(list:find('"' .. name .. '"', 1, true), "dx7.lua passes on dx7voice's " .. name)
  end
  check(n >= 3, "dx7voice's functions found", n)
end

-- Each mistake is found, and named
local Mistakes = {
  { "a misspelt field", "lable", function(s) s.voice[1].lable = "Cut" end },
  { "a field of its own", "colour", function(s) s.colour = "red" end },
  { "one the host has not yet", "settings", function(s) s.settings = {} end },
  { "live, and no code to set it", "code", function(s) s.live = { { "gain", "number", 0, min = 0, max = 9 } } end },
  { "live, a voice's name", "cutoff", function(s) s.code = "x" s.live = { { "cutoff", "number", 0, min = 0, max = 9 } } end },
  { "live, a switch", "mute", function(s) s.code = "x" s.live = { { "mute", "bool", false } } end },
  { "bare names of a new core's", "bare", function(s) s.bare = true end },
  { "a bank of too many", "per_bank", function(s) s.code = "x" s.per_bank = 129 end },
  { "banks nowhere", "code", function(s) s.banks = nil end },
  { "affects, in no group", "cutoff", function(s) s.voice[1].affects = true end },
  { "after, in a voice", "cutoff", function(s) s.voice[1].after = "pan" end },
  { "after, of a TG's that is not bare", "chip", function(s) s.tg = { { "chip", "bool", false, after = "pan" } } end },
  { "code that is no module's name", "code", function(s) s.code = "a.b" end },
  { "a string with no size", "file", function(s) s.code = "x" s.voice[5] = { "file", "string", "", list = "files" } end },
  { "a string with no list", "file", function(s) s.code = "x" s.voice[5] = { "file", "string", "", size = 9 } end },
  { "a string too long", "file", function(s) s.code = "x" s.voice[5] = { "file", "string", "abc", size = 2, list = "files" } end },
  { "a list, and no code", "file", function(s) s.voice[5] = { "file", "string", "", size = 9, list = "files" } end },
  { "a list of a number", "cutoff", function(s) s.voice[1].list = "files" end },
  { "a TG's string", "file", function(s) s.code = "x" s.tg = { { "file", "string", "", size = 9, list = "files" } } end },
  { "no name", "name", function(s) s.name = nil end },
  { "no banks", "banks", function(s) s.banks = {} end },
  { "no such kind", "cutoff", function(s) s.voice[1][2] = "integer" end },
  { "a default past the range", "cutoff", function(s) s.voice[1][3] = 4000 end },
  { "no range", "cutoff", function(s) s.voice[1].max = nil end },
  { "a choice that is not there", "filter.mode", function(s) s.voice[2][3] = "comb" end },
  { "init", "tone", function(s) s.voice[3].init = 2 end },
  { "each: too few", "osc.level", function(s) s.voice[4][2].each = { 15, 0 } end },
  { "a path twice", "cutoff", function(s) s.voice[5] = { "cutoff", "bool", false } end },
  { "a value and a group", "filter", function(s) s.voice[5] = { "filter", "bool", false } end },
  { "a TG's setting that is a voice's", "cutoff", function(s) s.tg = { { "cutoff", "bool", false } } end },
  { "one in a group", "a.b", function(s) s.tg = { { "a.b", "bool", false } } end },
  { "a TG's wrong default", "chip", function(s) s.tg = { { "chip", "choice", "6580", choices = { "6581", "8580" } } } end },
  { "a TG's that is only made", "chip", function(s) s.tg = { { "chip", "bool", false, move = "no", made = true } } end },
  { "a label that is no text", "width", function(s) s.voice[#s.voice + 1] = { "width", "bool", false, label = {} } end },
  { "a TG's reserved name", "bank", function(s) s.tg = { { "bank", "bool", false } } end },
  { "a controller's switch that is not one", "controllers", function(s) s.controllers = { cutoff = "Cutoff" } end },
  { "a group there twice", "osc", function(s) s.voice[5] = { group = "osc", { "x", "bool", false } } end },
  { "a group with nothing in it", "env", function(s) s.voice[5] = { group = "env" } end },
  { "a group in a group", "env", function(s) s.voice[5] = { group = "env", { group = "x", { "y", "bool", false } } } end },
  { "each, with no count", "env.rate", function(s)
    s.voice[5] = { group = "env", { "rate", "number", 1, min = 0, max = 9, each = { 1 } } } end },
  { "a row in a group's place", "osc2", function(s) s.voice[5] = { "osc2", "bool", false } end },
  { "a reserved name", "bank", function(s) s.voice[5] = { "bank", "bool", false } end },
  { "a path with capitals", "Tone", function(s) s.voice[3][1] = "Tone" end },
  { "a switch at audio rate", "osc.sync", function(s) s.voice[4][3].move = "audio" end },
  { "a CC to nothing", "cc 74", function(s) s.cc[74] = "voice.cutof" end },
  { "a CC turned round, to nothing", "cc 74", function(s) s.cc[74] = "-voice.cutof" end },
  { "envelopes that there are not", "envelopes", function(s) s.voice[1].move, s.envelopes = "note", "dx9" end },
  { "envelopes, and nothing that moves for each note", "envelopes", function(s) s.envelopes = "dx7" end },
  { "a tone setting that there is not", "tone", function(s) s.tone = { ["compressor.enbled"] = true } end },
  { "a tone setting's value", "tone", function(s) s.tone = { cutoff = 200 } end },
  { "a control the host has not", "uses", function(s) s.uses[1] = "bend" end },
  { "a factory voice's misspelling", "osc1.wdith", function(s) s.banks[1].voices[1].osc1.wdith = 3 end },
  { "a bank that is no table", "bank 2", function(s) s.banks[2] = 5 end },
  { "a voice that is no table", "bank 1, voice 2", function(s) s.banks[1].voices[2] = 5 end },
  { "a factory voice past the range", "osc1.width", function(s) s.banks[1].voices[1].osc1.width = 5000 end },
}
for _, m in ipairs(Mistakes) do
  local s = sid()
  m[3](s)
  local e = corespec.check(s)
  check(#e > 0 and table.concat(e, "; "):find(m[2], 1, true), m[1], e)
end
check(#corespec.check("x") == 1, "not a table")

-- A voice of a newer version: played as near as it can be, and written back as it was
local spec, said = sid(), {}
local newer = { name = "New", cutoff = 3000, filter = { mode = "comb", drive = 4 }, tone = 0.25,
  osc1 = { width = 7, shape = "sine" }, osc4 = { width = 9 }, lfo = { rate = 3 } }
local before = util.copy(newer)
local v = corespec.read_voice(spec, newer, said)
check(util.same(newer, before), "the file's table is left alone")
check(v.values.cutoff == 2047 and v.values["filter.mode"] == "lowpass" and v.values.tone == 0.25
      and v.values["osc1.width"] == 7 and v.values["osc2.level"] == 0, "what plays", v.values)
check(#said == 6, "each thing said", said)
check(util.same(corespec.write_voice(spec, v), newer), "saved as it was", corespec.write_voice(spec, v))
corespec.set(v, "cutoff", 500)
corespec.set(v, "filter.mode", "bandpass")
local w = corespec.write_voice(spec, v)
check(w.cutoff == 500 and w.filter.mode == "bandpass" and w.filter.drive == 4, "what was set since is the user's", w)
corespec.set(v, "filter.mode", "lowpass")
w = corespec.write_voice(spec, v)
check(w.filter.mode == nil and w.filter.drive == 4, "at its default: not in the file", w)
-- (a value in a group's place: kept, but it is not to stand in the way of what is set in the group)
local bad = corespec.read_voice(spec, { name = "Bad", osc1 = "x" }, {})
check(corespec.write_voice(spec, bad).osc1 == "x", "kept", corespec.write_voice(spec, bad))
corespec.set(bad, "osc1.width", 7)
w = corespec.write_voice(spec, bad)
check(type(w.osc1) == "table" and w.osc1.width == 7, "what is set in the group is saved", w)
check(corespec.read_voice(spec, { core = "square", name = "X" }, {}) == nil, "another synth's voice")

-- A new voice: init, where there is one
v = corespec.new_voice(spec)
check(v.values.tone == 0.7 and v.values["osc1.level"] == 15 and v.values["osc3.level"] == 0, "a new voice", v.values)

-- A TG's own settings, and what the controllers move
do
  local s = sid()
  s.tg, s.controllers = { { "chip", "choice", "6581", choices = { "6581", "8580" } } }, { pitch = "Vibrato" }
  local names = corespec.names(s)
  check(#corespec.check(s) == 0 and #names == 13 and names[13] == "chip", "a TG's setting", corespec.check(s))
end

-- A DX7's envelopes for each note (envelopes = "dx7"), and a voice with the others'
do
  local s = sid()
  s.voice[1].move, s.envelopes, s.cc[74] = "note", "dx7", "-voice.cutoff"
  check(#corespec.check(s) == 0, "a DX7's envelopes, and a CC turned round", corespec.check(s))
  local _, by = corespec.params(s.voice)
  check(by["env.rate4"] and by["env.left_curve"] and by["pitch_eg.level4"] and by["eg2.level3"] and by["lfo1.speed"]
        and by["lfo2.rate"] and by["route8.depth"] and not by["eg1.attack"] and not by["lfo1.rate"], "their parameters")
  local old = { name = "Old", cutoff = 7, env = { attack = 30, sustain = 80 }, eg1 = { decay = 5 }, lfo1 = { rate = 2 } }
  local told = {}
  local o = corespec.read_voice(s, old, told)
  check(o and o.values.cutoff == 7 and o.values["env.rate1"] == by["env.rate1"].row[3], "a voice of the other kind loads", told)
  check(#told == 4 and table.concat(told, "; "):find("attack", 1, true), "and says each field that it drops", told)
end

-- A group with no count: its name has no number
do
  local s = sid()
  s.voice[5] = { group = "env", label = "Env", { "rate", "number", 5, min = 0, max = 9 } }
  check(#corespec.check(s) == 0, "a group with no count", corespec.check(s))
  local list, by = corespec.params(s.voice)
  check(#list == 13 and by["env.rate"] and by["env.rate"].n == nil and by["osc2.sync"].n == 2, "its path", #list)
  local e = corespec.read_voice(s, { name = "E", env = { rate = 7 } }, {})
  check(e.values["env.rate"] == 7 and corespec.write_voice(s, e).env.rate == 7, "read and written")
  check(#corespec.configure(s, { ["env.rate"] = { max = 6 } }) == 0, "and the user's way with it")
end

-- The user's own ways: what is wrong is left out, and said
local refused = corespec.configure(spec, {
  cutoff = { label = "Brightness", init = 99999, max = 1500, colour = 1 },
  ["osc.width"] = { init = 300, hide = true }, tone = { min = 0.8, max = 0.2 }, wdith = { init = 1 }, ["filter.mode"] = 3 })
check(#refused == 5, "each wrong one said", refused)
v = corespec.new_voice(spec)
check(v.values["osc3.width"] == 300 and v.values.cutoff == 1024, "init: a group's is each one's", v.values)
local row = spec.voice[1]
check(corespec.own(row, "label") == "Brightness" and corespec.own(row, "max") == 1500 and corespec.own(row, "min") == 0, "theirs, else ours")
check(corespec.read_voice(spec, { name = "Loud", cutoff = 2000 }, {}).values.cutoff == 2000, "a voice past the user's max is as it is")

---------------------------------------------------------------------------
-- A card's description against the kernel's own: what a value means is the kernel's to say
do
  local function chip(s) s.tg = { { "chip", "choice", "6581", choices = { "6581", "8580" } } } return s end
  local function unlike(change)
    local s = chip(sid())
    change(s)
    return corespec.unlike(s, chip(sid()))
  end
  local free = unlike(function(s)
    s.voice[1].label, s.voice[1].max, s.voice[1].init, s.voice[4].label = "Cut", 1000, 5, "Voice"
    s.cc, s.uses, s.banks[1].name = { [71] = "voice.cutoff" }, {}, "Mine"
    s.voice[1], s.voice[2] = s.voice[2], s.voice[1]
  end)
  check(#free == 0, "a card's labels, ranges, order, CCs and banks", free)
  for _, t in ipairs {
    { "choices in another order", "filter.mode: other choices", function(s) s.voice[2].choices = { "bandpass", "lowpass", "highpass" } end },
    { "a choice more", "filter.mode: other choices", function(s) s.voice[2].choices[4] = "comb" end },
    { "a parameter missing", "tone: missing", function(s) table.remove(s.voice, 3) end },
    { "one that the kernel has not", "drive: the kernel has no", function(s) s.voice[5] = { "drive", "bool", false } end },
    { "another default", "cutoff: another default", function(s) s.voice[1][3] = 200 end },
    { "one of a group's", "osc2.level: another default", function(s) s.voice[4][2].each[2] = 3 end },
    { "another kind", "tone: another kind", function(s) s.voice[3][2], s.voice[3][3] = "number", 0 end },
    { "a TG's setting", "chip: other choices", function(s) s.tg[1].choices = { "8580", "6581" } end },
    { "a TG's filter that begins otherwise", "cutoff: another default", function(s) s.tone = { cutoff = 50 } end },
    { "another synth's", "it is the synth square's", function(s) s.name = "square" end },
  } do
    local found = unlike(t[3])
    check(#found == 1 and found[1]:find(t[2], 1, true), "a card's: " .. t[1], found)
  end
end

-- The core square's files

SYNTH_CORE = "square"                   -- (cores.lua)
local perf = require "perffile"
local perfjson = require "perfjson"
local core = require("cores").first
check(core.Name == "square", "the core square")

-- A copy on the card that is wrong in any way: the kernel's own is used, and Lua starts
do
  local synthcore, loaders, card = require "synthcore", package.loaders, nil
  local kernels = assert(loadfile(src .. "/cores/square/lua/square.lua"))
  table.insert(loaders, 2, function(name) return name == "square" and card or nil end)
  loaders[#loaders + 1] = function(name) return name == "square" and kernels or nil end    -- (the last: the kernel's)
  local function with(change)
    card = function() local s = kernels() change(s) return s end
    package.loaded.square = nil
    local ok, c = pcall(synthcore.new, "square", 1)
    return ok and c.spec.banks[1].name or tostring(c)
  end
  local ours = kernels().banks[1].name
  check(with(function(s) s.banks[1].name = "Mine" end) == "Mine", "a right one on the card")
  check(with(function() error("a slip") end) == ours, "one that fails as it runs", with(function() error("a slip") end))
  for what, change in pairs {
    ["a bank that is a number"] = function(s) s.banks = { 5 } end,
    ["a voice that is one"] = function(s) s.banks[1].voices = { 5 } end,
    ["choices that are tables"] = function(s) s.voice[#s.voice + 1] = { "q", "choice", "a", choices = { "a", {} } } end,
    ["a count that is a text"] = function(s) s.voice[#s.voice + 1] = { group = "x", count = "3", { "y", "bool", false } } end,
    ["a row of texts"] = function(s) s.voice[#s.voice + 1] = { group = "x", "abc" } end,
  } do
    local got = with(change)
    check(got == ours, what, got)
  end
  table.remove(loaders, 2)
  loaders[#loaders] = nil
end

-- text saved, and read back as a table; what was said
local function through(tg, change)
  local p, _, warnings = perf.parse({ tg = { tg } }, 1)
  if change then change(p.tg[1]) end
  local text = perf.serialize(p, 1)
  local root, err = perf.run(text, "test.lua")
  check(root, "it reads", err)
  local json = perfjson.read(perfjson.text("tg", perfjson.tg(p.tg[1])), "tg")
  local out = root and root.tg[1] or {}
  if tg.synth == nil then               -- (a save says whose it is, as it is not the DX7's)
    check(out.synth == "square" and json.synth == "square", "its synth named", out.synth)
    out.synth, json.synth = nil, nil
  end
  return out, table.concat(warnings, "; "), p.tg[1], json, text
end

local own = { channel = 1, core = { square = { voice = 3, voice_data = { name = "Mine", width = 12 } } } }
local out, warnings, tg, json = through(own)
check(util.same(out, own) and warnings == "", "its own", out)
check(tg.voice == 3 and tg.voice_data.width == 12, "read into its places", tg)
check(util.same(json, { channel = 1, core = { square = { voice_data = own.core.square.voice_data } } }), "and in JSON (its voice, not its number)", json)

local newest = { core = { square = { voice_data = { name = "N", sub = 7, attack = 400, width = 12 }, glow = 3 } } }
out, warnings, tg, json = through(newest)
check(util.same(out, newest), "a newer version's", out)
check(util.same(json, newest), "and in JSON", json)
check(warnings:find("sub", 1, true) and warnings:find("attack", 1, true) and warnings:find("glow", 1, true), "said", warnings)

local dx7 = { channel = 2, volume = 90, bank = 3, voice = 20, voice_data = "5F 1D 14", cutoff = 50, filter = { mode = "ladder" },
  ops = { [3] = { wave = "W5" } }, compressor = { enabled = false }, pan = 10 }
out, warnings, tg, json = through(dx7)
check(util.same(out, dx7), "a DX7's TG is kept whole", out)
check(util.same(json, dx7), "and in JSON", json)
check(tg.bank == 1 and tg.voice == 1 and tg.volume == 90, "its first voice plays, with the host's settings", tg)
check(warnings:find("another synth, dexed", 1, true), "said once", warnings)
out = through(dx7, function(t) t.voice, t.volume, t.voice_data = 2, 80, { name = "P", width = 9 } end)
check(out.voice == 20 and out.volume == 80 and out.voice_data == "5F 1D 14" and out.core.square.voice == 2
      and out.core.square.voice_data.width == 9, "both together", out)

local sids = { core = { sid = { chip = "8580", voice_data = { cutoff = 9 } }, square = { voice = 2 } } }
out, warnings, tg, json = through(sids)
check(util.same(out, sids) and tg.voice == 2, "another core's, and its own", out)
check(util.same(json, sids), "and in JSON", json)
check(warnings:find("another synth, sid", 1, true), "said", warnings)

local not_mine = { core = { square = { voice_data = { core = "sid", name = "S", cutoff = 5 } } } }
out, warnings, tg = through(not_mine)
check(util.same(out, not_mine) and next(tg.voice_data) == nil, "a voice of another core in its place", out)
out = through({ core = 5 })
check(out.core == 5, "core is no table", out)

-- What a voice names, got ready in steps (prepare.lua)
local clock, said_of, closed, ready = 0, {}, {}, {}
package.loaded.fault = { clock = function() return clock * 1000 end,
  warn = function(_, text) said_of[#said_of + 1] = text end,
  call = function(_, fn, ...) return pcall(fn, ...) end }
package.loaded.prepare = nil
local prepare = require "prepare"
local room, busy = 2, {}
local steps = {}
local p = prepare.new("File", {
  open = function(name)
    if name == "gone" then return nil, "not there" end
    if room == 0 then return nil, "no memory", true end
    room = room - 1
    local n = #steps + 1
    steps[n] = { name = name, done = 0 }
    return n
  end,
  step = function(n)
    if steps[n].name == "bad" then error("x") end
    if steps[n].name == "large" and steps[n].done == 0 then return nil, "no memory", true end
    if steps[n].name == "card" and steps[n].done >= 0.5 then return nil, "a card error" end
    steps[n].done = steps[n].done + 0.25
    return steps[n].done
  end,
  close = function(n)
    if busy[n] then return false end
    room, closed[#closed + 1] = room + 1, steps[n].name
    return true
  end,
}, function(tg) ready[#ready + 1] = tg end, function() end)
local function run(ms)
  ready = {}
  for _ = 1, ms / 10 do clock = clock + 10 p.tick() end
  return table.concat(ready, ",")
end
check(p.want("a", 1, "") == 0, "no name: at once")
check(p.want("a", 1, "one") == nil and p.want("b", 2, "one") == nil, "a name: later")
check(run(200) == "" and #steps == 0, "not at once: a knob may go on")
local told = run(200)
check((told == "1,2" or told == "2,1") and p.want("a", 1, "one") == 1 and #steps == 1, "read once, for both", told)
p.want("a", 1, "two") p.want("a", 1, "three")
check(run(400) == "1" and #steps == 2 and p.want("a", 1, "three") == 2, "one passed over is not read", #steps)
p.want("a", 1, "gone")
check(run(400) == "1" and p.want("a", 1, "gone") == 0 and #said_of == 1, "one not there: said once, and 0", said_of)
p.want("a", 1, "four")                  -- (there is no room: "three", which nobody wants, goes)
check(run(400) == "1" and closed[1] == "three" and p.want("a", 1, "four") == 3, "memory taken from what nobody has", closed)
p.want("a", 1, "five")
busy[3] = true                          -- (a note still sounds with it)
check(run(400) == "1" and p.want("a", 1, "five") == 0 and said_of[2] == "five: no memory", "none to be had: said", said_of)
busy[3] = nil
p.want("a", 1, "bad")
check(run(400) == "1" and p.want("a", 1, "bad") == 0 and room == 1, "an error in the core's code: said, and closed", room)
p.want("a", 1, "card")
check(run(400) == "1" and p.want("a", 1, "card") == 0 and room == 1, "half read: closed", room)
p.want("a", 1, "large")                 -- (there is no room as its tables are read, and nobody to take it from)
check(run(400) == "1" and p.want("a", 1, "large") == 0 and said_of[#said_of] == "large: no memory", "no memory half way", said_of)
p.want("a", 1, "") p.want("b", 2, "")
run(prepare.Keep + 1000)
check(room == 2, "what nobody wants is given back after a while", room)
p.want("a", 1, "one") run(270) p.want("a", 1, "")
run(50)
check(room == 2, "a load nobody wants any more is stopped", room)

-- A name with more after a line's end, which is not shown; and kept for as long as its kind says
said_of = {}
p.want("a", 1, "gone")
local made = prepare.new("Wave", { keep = 100, open = function(name) return name:match("^x") and 1 or nil, "not there" end,
  step = function() return 1 end, close = function() closed[#closed + 1] = "made" return true end }, function() end, function() end)
made.want("a", 1, "gone\n1 2 3") for _ = 1, 40 do clock = clock + 10 made.tick() end
check(said_of[#said_of] == "gone: not there", "what follows a line's end is not shown", said_of)
made.want("a", 1, "x\n1") for _ = 1, 40 do clock = clock + 10 made.tick() end
made.want("a", 1, "") for _ = 1, 20 do clock = clock + 10 made.tick() end
check(closed[#closed] == "made" and made.state("x\n1") == nil, "kept as long as its kind says", closed)

-- What a string's group is made with is not the engine's
do
  local rows = { { group = "wave", { "file", "string", "", list = "files", size = 20 },
    { "band", "number", 1, min = 0, max = 9, made = true, move = "no" } } }
  local spec = { name = "x", label = "X", name_size = 10, code = "x", voice = rows, banks = { { name = "B", voices = { { name = "V" } } } } }
  check(#corespec.check(spec) == 0 and util.same(corespec.names(spec), { "wave.file" }), "made: no name of the C++'s", corespec.check(spec))
  rows[1][2].move = "audio"
  check(#corespec.check(spec) == 1, "and it cannot be moved", corespec.check(spec))
end

print(("corespec: %d checks, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
