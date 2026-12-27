-- Test of RPNs and NRPNs (nrpn.lua). Run with the console command "test nrpn".
--
-- As a controller sends them, through midi.input: the pitch bend's range, the tunings, in the TGs of
-- the channel only; no parameter chosen (127:127, Reset All Controllers); the numbers in
-- either order; the high bits alone, or with the low; steps up and down; the map
-- (midi.nrpn): a TG setting, a TG's own, every TG's, a voice parameter, an effect's, a switch; wrong
-- entries; a CC that midi.cc has, or that is learnt, stays that; not learnt while they are a parameter's;
-- two inputs on one channel.
-- All put back.

local config = require "config"
local cores = require "cores"
local fx = require "fx"
local learn = require "learn"
local midi = require "midi"
local nrpn = require "nrpn"
local synth = require "synth"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
  end
  local function cc(ch, ...)
    local t = { ... }
    for i = 1, #t, 2 do midi.input("virtual", 0xB0 + ch - 1, t[i], t[i + 1]) end
  end
  local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-3 end
  -- (a step of the DX7's detune is 2 cents, another synth's 1)
  local function detune(cents) return math.floor(cents / (cores.of(1).Name == "dexed" and 2 or 1) + 0.5) end
  local Paths = { "channel", "pitch_bend.range", "detune", "note_shift", "cutoff", "volume", "pan", "mono", "portamento.time" }
  local saved = {}
  for tg = 1, 4 do
    saved[tg] = {}
    for _, p in ipairs(Paths) do saved[tg][p] = synth.get(tg, p) end
    synth.set(tg, "channel", tg == 4 and 9 or 7)
  end
  local level, size, map, ccs = synth.voice_get(1, "op3.level"), fx.get("reverb", "size"), config.get("midi.nrpn"), config.get("midi.cc")
  nrpn.reset()

  -- the RPNs
  cc(7, 101, 0, 100, 0, 6, 9)
  check(synth.get(1, "pitch_bend.range") == 9 and synth.get(3, "pitch_bend.range") == 9
        and synth.get(4, "pitch_bend.range") ~= 9, "the bend's range, on its channel")
  cc(7, 38, 50)
  check(synth.get(1, "pitch_bend.range") == 9, "its cents left out")
  cc(7, 6, 48)
  check(synth.get(1, "pitch_bend.range") == 12, "kept to its range")
  cc(7, 97, 0, 97, 0)
  check(synth.get(1, "pitch_bend.range") == 10, "two steps down", synth.get(1, "pitch_bend.range"))
  cc(7, 96, 0)
  check(synth.get(1, "pitch_bend.range") == 11, "one up")
  cc(7, 100, 1, 101, 0, 6, 64)
  check(synth.get(2, "detune") == 0, "fine tuning: 64 is none; the low number first")
  cc(7, 6, 80, 38, 0)
  check(near(synth.get(2, "detune"), detune(25)), "fine tuning: a quarter of a semitone up", synth.get(2, "detune"))
  cc(7, 6, 48, 38, 0)
  check(near(synth.get(2, "detune"), detune(-25)), "and down")
  cc(7, 100, 2, 6, 67)
  check(synth.get(2, "note_shift") == 3 and near(synth.get(2, "detune"), detune(-25)), "coarse tuning")
  check(nrpn.chosen(7, nrpn.from("virtual")) == "RPN 0:2" and nrpn.chosen(9) == nil, "which is chosen")
  cc(7, 101, 127, 100, 127, 6, 10)
  check(synth.get(2, "note_shift") == 3 and nrpn.chosen(7, nrpn.from("virtual")) == nil, "none chosen: nothing")
  cc(7, 101, 0, 100, 2, 121, 0, 6, 70)
  check(synth.get(2, "note_shift") == 3, "Reset All Controllers: none chosen")
  cc(7, 101, 5, 100, 5, 6, 1)
  check(true, "one that is not known")

  -- the map
  local before = require("fault").problem_count
  check(config.set("midi.nrpn", { ["1:20"] = "cutoff", ["1:21"] = "tg3.volume", [150] = "all.pan", ["2:0"] = "op3.level",
    ["2:1"] = "reverb.size", ["2:2"] = "mono", ["2:3"] = "portamento.time" }), "a map set")
  cc(7, 99, 1, 98, 20, 6, 127)
  check(synth.get(1, "cutoff") == 99 and synth.get(4, "cutoff") ~= nil, "an NRPN, the high bits alone: to the top")
  cc(7, 6, 64, 38, 0)
  check(synth.get(1, "cutoff") == 50, "with the low bits", synth.get(1, "cutoff"))
  cc(7, 6, 127, 38, 127)
  check(synth.get(2, "cutoff") == 99, "both at the top")
  cc(7, 98, 21, 6, 0)
  check(synth.get(3, "volume") == 0 and synth.get(1, "volume") == saved[1].volume, "a TG's own")
  cc(7, 98, 22, 6, 127)
  check(synth.get(1, "pan") == 127 and synth.get(4, "pan") == 127, "every TG's; a number for its key")
  cc(7, 99, 2, 98, 0, 6, 0, 38, 0)
  check(synth.voice_get(1, "op3.level") == 0, "a voice parameter")
  cc(7, 96, 0)
  check(synth.voice_get(1, "op3.level") == 1, "a step of it")
  cc(7, 98, 1, 6, 64, 38, 0)
  check(near(fx.get("reverb", "size"), 8192 / 16383), "an effect's, finely", fx.get("reverb", "size"))
  -- (frequencies have steps that are ratios, however they are moved)
  local venue, targets = require "venue", require "targets"
  local freq, sync, matrix = venue.get("low_freq"), fx.get("delay", "sync_left"), require("modmatrix").get()
  check(config.set("midi.nrpn", { ["3:1"] = "venue_eq.low_freq", ["3:2"] = "delay.sync_left", ["3:3"] = "macro1",
    ["1:20"] = "cutoff", ["1:21"] = "tg3.volume", [150] = "all.pan", ["2:0"] = "op3.level",
    ["2:1"] = "reverb.size", ["2:2"] = "mono", ["2:3"] = "portamento.time" }), "another map set")
  local low = targets.find("venue_eq.low_freq")
  targets.cc(low)(64)
  local by_cc, at = venue.get("low_freq"), targets.position(low)
  cc(7, 99, 3, 98, 1, 6, 10, 6, 64)
  check(near(venue.get("low_freq"), by_cc) and at == 64, "a frequency: as a CC sets it", venue.get("low_freq"), by_cc)
  cc(7, 96, 0)
  check(targets.position(low) == 65, "a step of it", targets.position(low))
  venue.set("low_freq", freq)
  fx.set("delay", "sync_left", 3)
  cc(7, 98, 2, 96, 0)
  check(fx.get("delay", "sync_left") == 4, "a step of an effect's choice", fx.get("delay", "sync_left"))
  fx.set("delay", "sync_left", sync)
  local modmatrix, sched = require "modmatrix", require "sched"
  modmatrix.set { macros = { { value = 20 } }, routes = { { source = function() return 1 end, target = "macro1", depth = 40 } } }
  modmatrix.run(sched.now() + 1e9)
  local moved = modmatrix.macro(1)
  cc(7, 98, 3, 96, 0)
  check(moved == 60 and modmatrix.get().macros[1].value == 21, "a step of what a route moves: from its setting")
  modmatrix.set(matrix)
  cc(7, 99, 2, 98, 2, 6, 127)
  check(synth.get(1, "mono") == true, "a switch")
  cc(7, 97, 0)
  check(synth.get(1, "mono") == false, "and off, a step down")
  cc(9, 99, 1, 98, 20, 6, 0)
  check(synth.get(4, "cutoff") == 0 and synth.get(1, "cutoff") == 99, "each channel its own")
  cc(7, 98, 99, 6, 5)
  check(true, "an NRPN that is not in the map")
  check(nrpn.number("1:20") == 148 and nrpn.number(148) == 148 and not nrpn.number("1:200") and not nrpn.number("x")
        and not nrpn.number(16383) and not nrpn.number(1.5), "the keys")
  check(not config.set("midi.nrpn", { ["1:200"] = "cutoff" }) and not config.set("midi.nrpn", { ["1:2"] = "action:down" }), "refused")
  check(require("fault").problem_count == before, "no problems")

  -- two inputs on one channel, and two cables of one: each its own choice, and its own low bits
  local function from(device, ...)
    local t = { ... }
    for i = 1, #t, 2 do midi.input(device, 0xB0 + 6, t[i], t[i + 1]) end
  end
  synth.set(1, "note_shift", 0)
  from("virtual", 101, 0, 100, 0)
  from("other", 101, 0, 100, 2)
  from("virtual", 6, 7)
  check(synth.get(1, "pitch_bend.range") == 7 and synth.get(1, "note_shift") == 0, "another input chooses for itself",
        synth.get(1, "note_shift"))
  from("other", 6, 67)
  check(synth.get(1, "pitch_bend.range") == 7 and synth.get(1, "note_shift") == 3, "and moves what it chose")
  from("other", 101, 127, 100, 127)
  from("virtual", 6, 4)
  from("other", 6, 9)
  check(synth.get(1, "pitch_bend.range") == 4, "one has chosen none: the other goes on", synth.get(1, "pitch_bend.range"))
  from("virtual", 101, 0, 100, 1, 6, 64, 38, 0)
  from("other", 101, 0, 100, 1, 38, 127)
  from("virtual", 6, 80)
  check(near(synth.get(1, "detune"), detune(25)), "the low bits are each input's", synth.get(1, "detune"))
  local a, b = nrpn.from("virtual", 0), nrpn.from("virtual", 1)
  nrpn.cc(7, 100, 2, a) nrpn.cc(7, 101, 0, a)
  check(a ~= b and nrpn.chosen(7, a) == "RPN 0:2" and nrpn.chosen(7, b) == nil, "a cable its own")
  nrpn.reset(7, "other")
  check(nrpn.chosen(7, a) == "RPN 0:2" and nrpn.chosen(7, nrpn.from("other")) == nil, "Reset All Controllers: its sender's")
  nrpn.reset()
  check(nrpn.chosen(7, a) == nil, "a System Reset: all")
  synth.set(1, "pitch_bend.range", 11)
  cc(7, 101, 0, 100, 0)

  -- midi.cc and MIDI learn go first
  local own = {}
  for k, v in pairs(ccs) do own[k] = v end
  own[6] = "cutoff"
  config.set("midi.cc", own)
  cc(7, 101, 0, 100, 0, 6, 0)
  check(synth.get(1, "cutoff") == 0 and synth.get(1, "pitch_bend.range") == 11, "midi.cc's CC 6 is that")
  config.set("midi.cc", ccs)
  local count = learn.count()
  learn.target { path = "tg1.cutoff", name = "Cutoff" }
  learn.arm()
  cc(7, 101, 0, 100, 0, 6, 5)
  learn.settle()
  check(learn.count() == count and learn.armed() and synth.get(1, "pitch_bend.range") == 5, "not learnt")
  learn.disarm()
  learn.hidden()

  nrpn.reset()
  config.set("midi.nrpn", map)
  for tg = 1, 4 do for _, p in ipairs(Paths) do synth.set(tg, p, saved[tg][p]) end end
  synth.voice_set(1, "op3.level", level)
  fx.set("reverb", "size", size)
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
