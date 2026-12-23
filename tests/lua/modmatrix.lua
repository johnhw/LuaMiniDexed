-- Test of modmatrix.lua. Run with the console command "test modmatrix".
--
-- Routes from a controller (through the MIDI hooks), an LFO and the notes
-- to per-TG and global targets: each target's value is its setting plus
-- the routes' sum, kept to its range; a channel filter; bad routes and
-- LFOs refused with warnings; a script's routes going with it; the
-- performance's matrix kept apart from the scripts', and through a
-- performance file and back; System Reset leaving only that one, the curves
-- given back. The updates are run with a time of the test's (modmatrix.run).
-- Scripts' sources: by name and as a function, one named before it is
-- made, one that fails or gives no number turned off while the others go
-- on, and going with their script. The smooth LFO: in range, moving, and
-- without jumps. Envelopes: started by the notes (single, multi), held,
-- released, on a channel; bad ones refused. The controllers at rest after
-- Reset All Controllers, System Reset and a performance; a script's LFO and
-- envelope over the performance's, and gone with it.

local modmatrix = require "modmatrix"
local curves = require "curves"
local midi = require "midi"
local hooks = require "hooks"
local perf = require "perffile"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. "=" .. tostring(cond and true or false))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function near(a, b) return a and b and math.abs(a - b) < 1e-3 end
  local now = 1e9
  local function run(ms)
    now = now + (ms or 10) * 1000
    modmatrix.run(now)
  end
  local function value(name, tg)
    for _, t in ipairs(modmatrix.targets()) do
      if t[1] == name and t[2] == tg then return t[3], t[4] end
    end
  end
  local function free_curves()
    local n = 0
    for slot = 1, curves.Slots do if not curves.state(slot) then n = n + 1 end end
    return n
  end
  local free = free_curves()
  modmatrix.clear()

  -- the mod wheel closes TG 1's filter
  local cutoff = curves.setting("cutoff", 1)
  modmatrix.set { routes = { { source = "mod_wheel", target = "cutoff", tg = 1, depth = -50 } } }
  midi.input("virtual", 0xB0, 1, 0)
  run()
  check(near(value("cutoff", 1), cutoff), "wheel down: the setting")
  midi.input("virtual", 0xB0, 1, 127)
  run()
  local v, s = value("cutoff", 1)
  check(near(v, math.max(0, cutoff - 50)) and near(s, cutoff),
        ("wheel up: setting - 50 (%s, %s)"):format(tostring(v), tostring(cutoff)))
  h:add(("%.4f"):format(v))
  check(free_curves() == free - 1, "one curve taken")

  -- an LFO on TG 2's pan and the master volume; two routes add up
  modmatrix.set {
    lfos = { { shape = "square", rate = 1 } },
    routes = {
      { source = "lfo1", target = "pan", tg = 2, depth = 32 },
      { source = "lfo1", target = "tg2.pan", depth = 13 },
      { source = "velocity", target = "master_volume", depth = -254 },
    },
  }
  check(value("cutoff", 1) == nil, "the old routes went with set")
  local pan = curves.setting("pan", 2)
  now = 2e9                     -- a whole second: the square's first half
  run()
  check(near(value("pan", 2), math.min(127, pan + 45)), "square high: + 45")
  run(500)
  check(near(value("pan", 2), math.max(0, pan - 45)), "square low: - 45")
  midi.input("virtual", 0x90, 60, 127)
  midi.input("virtual", 0x80, 60, 0)
  run()
  check(near(value("master_volume"), 0), "velocity 127 * -254: kept to 0")
  check(near(modmatrix.value("note"), 60 / 127), "the last note")

  -- a channel filter
  modmatrix.set { routes = { { source = "cc74", target = "resonance", tg = 1, channel = 2, depth = 99 } } }
  local res = curves.setting("resonance", 1)
  midi.input("virtual", 0xB0, 74, 127)          -- channel 1
  run()
  check(near(value("resonance", 1), res), "channel 1 does not move it")
  midi.input("virtual", 0xB1, 74, 64)           -- channel 2
  run()
  check(near(value("resonance", 1), math.min(99, res + 64 / 127 * 99)), "channel 2 does")

  -- bad ones are left out, with warnings
  local warnings = modmatrix.set {
    lfos = { { shape = "wobble", rate = 1 }, { rate = 0 } },
    routes = {
      { source = "no such", target = "cutoff" },
      { source = "lfo1", target = "nowhere" },
      { source = "cc130", target = "pan" },
      { source = "lfo1", target = "pan", tg = 0 },
      { source = "lfo1", target = "pan", channel = 0 },
      { source = "lfo1", target = "mono", tg = 1 },
      { source = "lfo1", target = "tg1.pan", tg = 1 },
      { source = "breath_control", target = "delay.level", depth = 0.2 },
    },
  }
  check(#warnings == 9, ("9 warnings (%d)"):format(#warnings))
  for _, w in ipairs(warnings) do h:add(w) end
  check(#modmatrix.routes() == 1, "the good route stays")

  -- a TG past the TG count is left out, not an error (a performance made
  -- for more TGs than this Pi has)
  warnings = modmatrix.set { routes = { { source = "lfo1", target = "pan", tg = { 1, 99 } } } }
  check(#warnings == 0 and #modmatrix.routes() == 1 and #modmatrix.targets() == 1,
        "past the TG count: left out")

  -- a script's route, apart from the performance's
  hooks.current = "myscript"
  local r = modmatrix.route { source = "aftertouch", target = "volume" }        -- every TG
  hooks.current = nil
  check(r and #modmatrix.routes() == 2, "a script's route")
  modmatrix.set(nil)
  check(#modmatrix.routes() == 1, "set(nil) leaves the script's")
  check(#modmatrix.targets() == require("native").md_tg_count(), "a target per TG")
  modmatrix.release("myscript")
  check(#modmatrix.routes() == 0 and #modmatrix.targets() == 0, "unloading takes it out")
  check(free_curves() == free, "the curves given back")

  -- through a performance file and back
  local m = { lfos = { { shape = "sine", beats = 4 } },
        routes = { { source = "lfo1", target = "cutoff", depth = 30 } } }
  modmatrix.set(m)
  local p = { tg = {}, midi_thru = { from = "", to = "" }, mod = modmatrix.get() }
  local text = perf.serialize(p, 1)
  h:add(text)
  local back = perf.parse(perf.run(text), 1)
  check(back.mod and back.mod.routes[1].depth == 30 and back.mod.lfos[1].beats == 4,
        "the matrix through a file")

  -- a script's sources: by name, as a function, named before made
  modmatrix.clear()
  hooks.current = "drifter"
  local walk = 0.25
  check(modmatrix.source("walk", function() return walk end), "a source by name")
  check(not modmatrix.source("mod_wheel", function() return 0 end), "not a built-in's name")
  check(not modmatrix.source("a b", function() return 0 end), "not a bad name")
  modmatrix.route { source = "walk", target = "pan", tg = 1, depth = 50 }
  modmatrix.route { source = function(t) return 0.5 end, target = "resonance", tg = 1, depth = 40 }
  modmatrix.route { source = "later", target = "cutoff", tg = 1, depth = 20 }
  hooks.current = nil
  pan = curves.setting("pan", 1)
  res = curves.setting("resonance", 1)
  cutoff = curves.setting("cutoff", 1)
  run()
  check(near(value("pan", 1), math.min(127, math.max(0, pan + 12.5))), "walk 0.25 * 50")
  check(near(value("resonance", 1), math.min(99, res + 20)), "a function's value")
  check(near(value("cutoff", 1), cutoff), "a source not made yet: 0")
  walk = -0.25
  hooks.current = "drifter"
  modmatrix.source("later", function() return 1 end)
  hooks.current = nil
  run()
  check(near(value("pan", 1), math.min(127, math.max(0, pan - 12.5))), "the source moves it")
  check(near(value("cutoff", 1), math.min(99, cutoff + 20)), "made later: it moves it")
  check(#modmatrix.sources() == 2, "two sources listed")

  -- a failing source is turned off, the others go on
  hooks.current = "drifter"
  modmatrix.source("later", function() error("boom") end)
  modmatrix.source("walk", function() return "a string" end)
  hooks.current = nil
  run()
  check(near(value("cutoff", 1), cutoff), "the failing source: 0")
  check(near(value("pan", 1), pan), "no number: 0")
  check(near(value("resonance", 1), math.min(99, res + 20)), "the function goes on")
  local off = 0
  for _, src in ipairs(modmatrix.sources()) do if src.off then off = off + 1 end end
  check(off == 2, "both turned off")
  modmatrix.release("drifter")
  check(#modmatrix.sources() == 0 and #modmatrix.routes() == 0, "the sources go with the script")

  -- the smooth LFO: in range, moving, no jumps
  check(modmatrix.lfo(1, { shape = "smooth", rate = 2 }), "a smooth LFO")
  local lo, hi, jump, prev = 1, -1, 0, nil
  for i = 0, 2000 do                            -- 10 s in 5 ms steps: 20 points
    local v = modmatrix.value("lfo1", nil, 3e9 + i * 5000)
    lo, hi = math.min(lo, v), math.max(hi, v)
    if prev then jump = math.max(jump, math.abs(v - prev)) end
    prev = v
  end
  log(("smooth LFO: %.3f to %.3f, largest step %.4f"):format(lo, hi, jump))     -- (random: not hashed)
  check(lo >= -1 and hi <= 1, "in range")
  check(hi - lo > 0.5, "it moves")
  -- a Catmull-Rom curve through points 2 apart moves at most about 3 a
  -- cycle (0.5 s): 0.03 in 5 ms; random's steps would be up to 2
  check(jump < 0.05, "no jumps")
  modmatrix.clear()

  -- key sync: a note on (of its channel) starts the LFO again
  local sched = require "sched"
  check(modmatrix.lfo(1, { shape = "saw", rate = 1, key_sync = true, channel = 3 }), "a key-synced LFO")
  check(not modmatrix.lfo(2, { rate = 1, key_sync = 1 }) and not modmatrix.lfo(2, { rate = 1, channel = 17 }),
        "key_sync and channel checked")
  local rk = modmatrix.route { source = "lfo1", target = "op2.gain", tg = 1, depth = 20 }
  check(rk ~= nil, "a route to op2.gain")
  midi.input("virtual", 0x92, 60, 100)
  local t = sched.now()
  check(math.abs(modmatrix.value("lfo1", nil, t) + 1) < 0.02, "a note on: the saw at its start")
  check(math.abs(modmatrix.value("lfo1", nil, t + 250000) + 0.5) < 0.02, "a quarter second on: a quarter up")
  midi.input("virtual", 0x93, 60, 100)                  -- (channel 4: not its)
  check(math.abs(modmatrix.value("lfo1", nil, t + 250000) + 0.5) < 0.02, "another channel's note: not again")
  midi.input("virtual", 0x82, 60, 0)
  midi.input("virtual", 0x83, 60, 0)
  run()
  local gv = value("op2.gain", 1)
  check(gv and gv >= -20 and gv <= 20, "op2.gain: a target, within the depth")
  modmatrix.remove(rk)
  modmatrix.clear()

  -- any numeric TG setting the engine takes has an audio-rate form
  -- (CCurves::TargetTGParam): portamento.time glides on a curve, in its
  -- own units, and the setting stays
  local synth = require "synth"
  local time0 = synth.get(1, "portamento.time")
  synth.set(1, "portamento.time", 30)
  local rp = modmatrix.route { source = function() return 0.5 end, target = "portamento.time", tg = 1, depth = -21 }
  run()
  check(free_curves() == free - 1, "portamento.time: a curve taken")
  check(near(value("portamento.time", 1), 19.5), "portamento.time: 30 - 10.5")
  check(synth.get(1, "portamento.time") == 30, "portamento.time: the setting kept")
  modmatrix.remove(rp)
  check(free_curves() == free and curves.applied("portamento.time", 1) == 30,
        "portamento.time: the route removed, the curve given back, the setting again")
  synth.set(1, "portamento.time", time0)

  -- targets without an audio-rate form, at control rate: a voice
  -- parameter and a TG setting the engine does not take as it is
  -- (delay_ms), in their own steps, around their settings; a change
  -- meanwhile is the new setting; a capture saves the settings;
  -- removing the route puts them back
  local performance = require "performance"
  local level0, delay0 = synth.voice_get(1, "op3.level"), synth.get(1, "delay_ms")
  synth.voice_set(1, "op3.level", 60)
  synth.set(1, "delay_ms", 30)
  local x = 0.5
  local r1 = modmatrix.route { source = function() return x end, target = "tg1.op3.level", depth = 20 }
  local r2 = modmatrix.route { source = function() return x end, target = "delay_ms", tg = 1, depth = -21 }
  run()
  check(synth.voice_get(1, "op3.level") == 70 and synth.get(1, "delay_ms") == 19.5,
        ("control rate: 60 + 10, 30 - 10.5 (%s, %s)"):format(synth.voice_get(1, "op3.level"),
                 synth.get(1, "delay_ms")))
  check(free_curves() == free, "control rate: no curve taken")
  local cap = performance.capture()
  check(cap.tg[1].delay_ms == 30, "a capture saves the setting, not the modulated value")
  check(synth.voice_get(1, "op3.level") == 60, "settled: the setting")
  run()
  check(synth.voice_get(1, "op3.level") == 70, "moved again after the capture")
  synth.voice_set(1, "op3.level", 40)           -- (a menu, a CC)
  run()
  check(synth.voice_get(1, "op3.level") == 50, "a change meanwhile: the new setting")
  x = 10
  run()
  check(synth.voice_get(1, "op3.level") == 99, "kept to the range")
  modmatrix.remove(r1)
  modmatrix.remove(r2)
  check(synth.voice_get(1, "op3.level") == 40 and synth.get(1, "delay_ms") == 30,
        "the route removed: the settings again")
  synth.voice_set(1, "op3.level", level0)
  synth.set(1, "delay_ms", delay0)

  -- poly aftertouch: the most any key held is pressed (channel 2 here)
  modmatrix.clear()
  local cut2 = curves.setting("cutoff", 2)
  modmatrix.set { routes = { { source = "poly_aftertouch", target = "cutoff", tg = 2,
             depth = -40, channel = 2 } } }
  local function pa(ch) return modmatrix.value("poly_aftertouch", ch == nil and 2 or ch or nil) end
  midi.input("virtual", 0x91, 60, 100)
  midi.input("virtual", 0x91, 64, 100)
  check(pa() == 0, "poly at: none before pressure")
  midi.input("virtual", 0xA1, 60, 127)
  midi.input("virtual", 0xA1, 64, 64)
  check(near(pa(), 1), "poly at: the most pressed")
  run()
  check(near(value("cutoff", 2), math.max(0, cut2 - 40)), "poly at: moves the route")
  midi.input("virtual", 0xA1, 60, 32)
  check(near(pa(), 64 / 127), "poly at: the most, now another key")
  midi.input("virtual", 0x81, 64, 0)
  check(near(pa(), 32 / 127), "poly at: a key let go")
  check(near(pa(false), 32 / 127), "poly at: any channel")
  check(pa(1) == 0, "poly at: another channel")
  midi.input("virtual", 0x91, 60, 90)
  check(pa() == 0, "poly at: struck again, no pressure yet")
  midi.input("virtual", 0xA1, 60, 50)
  midi.input("virtual", 0xB1, 121, 0)
  check(near(pa(), 50 / 127), "poly at: Reset All Controllers keeps the keys")
  midi.input("virtual", 0xB1, 123, 0)
  check(pa() == 0, "poly at: All Notes Off")
  midi.input("virtual", 0xA1, 61, 70)   -- a key held from before the route
  check(near(pa(), 70 / 127), "poly at: a key not seen struck")
  midi.input("virtual", 0x81, 61, 0)
  check(pa() == 0 and pa(false) == 0, "poly at: none held")
  run()
  check(near(value("cutoff", 2), cut2), "poly at: the setting again")
  modmatrix.clear()

  -- envelopes: started by a note (single: not again by a legato one),
  -- held at level 3, released by the last key; multi; a channel; bad ones
  modmatrix.clear()
  local function eg(n, ch) return modmatrix.value("eg" .. (n or 1), ch, now) end
  local sweep50 = 40 * 2 ^ (-50 / 9)            -- s, a whole sweep at rate 50
  local warns = modmatrix.set {
    egs = { { rates = { 50, 50, 99, 50 }, levels = { 99, 0, 50, 0 } } },
    routes = { { source = "eg1", target = "cutoff", tg = 3, depth = -60 } },
  }
  check(#warns == 0, "eg: set")
  run()
  check(eg() == 0, "eg: at rest, level 4")
  midi.input("virtual", 0x92, 60, 100)
  run()                         -- (it starts at an update)
  run(sweep50 * 500)
  check(math.abs(eg() - 0.5) < 0.02, "eg: half way to level 1 in half a sweep")
  run(3000)
  check(near(eg(), 50 / 99), "eg: held at level 3")
  check(near(value("cutoff", 3), math.max(0, curves.setting("cutoff", 3) - 60 * 50 / 99)),
        "eg: moves its route")
  midi.input("virtual", 0x92, 64, 100)
  run()
  check(near(eg(), 50 / 99), "eg: single, a legato note does not start it")
  midi.input("virtual", 0x82, 60, 0)
  run()
  check(near(eg(), 50 / 99), "eg: a key still held")
  midi.input("virtual", 0x82, 64, 0)
  run()
  run(sweep50 * 1000 * 50 / 99 / 2)
  local half = eg()
  check(half > 0.2 and half < 0.3, "eg: released, half way back")
  run(2000)
  check(eg() == 0, "eg: back at level 4")
  modmatrix.eg(1, { rates = { 50, 50, 99, 50 }, levels = { 99, 0, 50, 0 }, trigger = "multi" })
  midi.input("virtual", 0x92, 60, 100)
  run()
  run(3000)
  midi.input("virtual", 0x92, 64, 100)
  run()
  run(100)
  check(eg() > 50 / 99 + 0.05, "eg: multi, a legato note starts it again")
  midi.input("virtual", 0xB2, 123, 0)
  run()
  run(3000)
  check(eg() == 0, "eg: All Notes Off releases it")
  modmatrix.eg(1, { rates = { 99, 99, 99, 99 }, levels = { 99, 99, 99, 0 }, channel = 5 })
  midi.input("virtual", 0x92, 60, 100)
  run()
  run(100)
  check(eg() == 0, "eg: another channel's note does not start it")
  midi.input("virtual", 0x94, 60, 100)
  run()
  run(100)
  check(near(eg(), 1), "eg: its channel's does")
  midi.input("virtual", 0x94, 60, 0)    -- (a note on at velocity 0 lets go)
  run()
  run(100)
  check(eg() == 0, "eg: a note on at velocity 0 releases it")
  midi.input("virtual", 0x82, 60, 0)
  warns = modmatrix.set { egs = { { rates = { 1, 2, 3 }, levels = { 0, 0, 0, 0 } },
                [2] = { rates = { 0, 0, 0, 0 }, levels = { 0, 0, 100, 0 } },
                [3] = { rates = { 0, 0, 0, 0 }, levels = { 0, 0, 0, 0 }, trigger = "every" } },
          routes = { { source = "eg5", target = "cutoff" } } }
  check(#warns == 4, "eg: bad ones refused: " .. table.concat(warns, "; "))
  check(modmatrix.source("eg2", function() return 0 end) == nil, "eg: a built-in name")
  modmatrix.clear()

  -- the controllers at rest, as the engine's: Reset All Controllers (of its
  -- channel), System Reset, a performance
  local function at(name, ch) return modmatrix.value(name, ch) end
  modmatrix.set { routes = { { source = "mod_wheel", target = "cutoff", tg = 2 } } }
  local function up()
    midi.input("virtual", 0xB1, 1, 127)
    midi.input("virtual", 0xE1, 127, 127)
    midi.input("virtual", 0xD1, 127)
    midi.input("virtual", 0xB1, 11, 0)
    midi.input("virtual", 0xB1, 74, 127)
  end
  local function values(ch)
    return ("%.2g %.2g %.2g %.2g"):format(at("mod_wheel", ch), at("pitch_bend", ch), at("aftertouch", ch), at("expression", ch))
  end
  check(at("expression", 9) == 1, "rest: expression before any CC 11")
  up()
  check(values() == "1 1 1 0" and values(2) == "1 1 1 0", "rest: moved")
  midi.input("virtual", 0xB4, 121, 0)
  check(values() == "1 1 1 0" and values(2) == "1 1 1 0", "rest: another channel's Reset All Controllers")
  midi.input("virtual", 0xB1, 121, 0)
  check(values() == "0 0 0 1" and values(2) == "0 0 0 1", "rest: Reset All Controllers")
  check(at("cc74") == 1, "rest: any other CC stays")
  up()
  local performance = require "performance"
  local native = require "native"
  local cp, limit = performance.capture(), native.md_clock_us() + 5000000
  performance.apply_table(cp)
  while performance.busy() and native.md_clock_us() < limit do performance.tick() end
  check(values() == "0 0 0 1", "rest: a performance applied")

  -- a script's LFO over the performance's: it stays when a performance
  -- loads, and the performance's is back when it goes
  local hooks = require "hooks"
  local function lfo1() return at("lfo1") end           -- (square, at phase 0 or 0.5 of a slow one)
  local up_, down_ = { shape = "square", rate = 0.001 }, { shape = "square", rate = 0.001, phase = 0.5 }
  modmatrix.clear()
  modmatrix.set { lfos = { up_ } }
  local first = lfo1()
  hooks.as("t_lfo", modmatrix.lfo, 1, down_)
  check(lfo1() == -first, "LFOs: a script's over the performance's")
  modmatrix.set { lfos = { up_ } }
  check(lfo1() == -first, "LFOs: it stays when a performance loads")
  hooks.as("t_lfo", modmatrix.lfo, 1, nil)
  check(lfo1() == first, "LFOs: removed, the performance's is back")
  hooks.as("t_lfo", modmatrix.lfo, 1, down_)
  hooks.as("t_lfo", modmatrix.eg, 1, { rates = { 99, 99, 99, 99 }, levels = { 99, 99, 99, 99 } })
  check(at("eg1") == 1, "envelopes: a script's")
  modmatrix.release("t_lfo")
  check(lfo1() == first and at("eg1") == 0, "LFOs, envelopes: gone with the script")
  modmatrix.lfo(1, nil)
  check(lfo1() == 0, "LFOs: removed from the console, whoever's")
  check(not modmatrix.lfo(1.5, up_) and not modmatrix.remove({}), "LFO 1.5, a route not here: refused")

  -- System Reset: the performance's matrix again, the scripts' gone
  modmatrix.set { routes = { { source = "mod_wheel", target = "cutoff", tg = 2 } } }
  modmatrix.route { source = "mod_wheel", target = "pan", tg = 2 }
  run()
  midi.input("virtual", 0xB1, 1, 127)
  midi.input("virtual", 0xFF)
  check(#modmatrix.routes() == 1 and #modmatrix.get().routes == 1, "System Reset: the performance's only")
  check(at("mod_wheel") == 0, "System Reset: the wheel at rest")
  modmatrix.clear()
  check(#modmatrix.routes() == 0 and modmatrix.get() == nil, "clear: none")
  check(free_curves() == curves.Slots, "every curve stopped")

  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
