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
-- envelope over the performance's, and gone with it. A second source that scales the depth;
-- macros: kept with the performance, moved by a CC, a route, the menus; a TG's level, up and
-- down in its times; the performance's matrix set a part at a time.

local modmatrix = require "modmatrix"
local curves = require "curves"
local midi = require "midi"
local hooks = require "hooks"
local perf = require "perffile"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what, got)
    h:add(what .. "=" .. tostring(cond and true or false))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what .. (got ~= nil and ": " .. tostring(got) or ""))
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

  -- targets without an audio-rate form, at control rate: a DX7 voice's parameter and a TG
  -- setting that is Lua's (note_shift), in their own steps, from their settings, which
  -- stay as they are; a change meanwhile is the new setting; removing the route ends it
  local performance = require "performance"
  local level0, shift0, delay0 = synth.voice_get(1, "op3.level"), synth.get(1, "note_shift"), synth.get(1, "delay_ms")
  synth.voice_set(1, "op3.level", 60)
  synth.set(1, "note_shift", 2)
  synth.set(1, "delay_ms", 30)
  local x = 0.5
  local level, shift = targets.find("tg1.op3.level"), targets.find("tg1.note_shift")
  local function heard() return targets.applied(level, 1) .. " " .. targets.applied(shift, 1) end
  local function set() return level.get(1) .. " " .. shift.get(1) end
  local r1 = modmatrix.route { source = function() return x end, target = "tg1.op3.level", depth = 20 }
  local r2 = modmatrix.route { source = function() return x end, target = "note_shift", tg = 1, depth = -21 }
  run()
  check(heard() == "70 -8" and set() == "60 2", ("control rate: 60 + 10, 2 - 10.5 (%s, %s)"):format(heard(), set()))
  check(free_curves() == free, "control rate: no curve taken")
  local cap = performance.capture()
  check(cap.tg[1].note_shift == 2, "a capture saves the setting, not the modulated value")
  run()
  check(heard() == "70 -8", "and it stays moved")
  synth.voice_set(1, "op3.level", 40)           -- (a menu, a CC)
  synth.set(1, "note_shift", 2)
  run()
  check(heard() == "50 -8", "a change meanwhile: the new setting")
  synth.sysex_voice_data(1, 3 * 21 + 16, 50)    -- (OP3's level: a DX7 editor)
  run()
  check(heard() == "60 -8", "a parameter change that sends what the route has just made: the setting")
  synth.voice_set(1, "op3.level", 40)
  x = 10
  run()
  check(heard() == "99 -24", "kept to the range")
  modmatrix.remove(r1)
  modmatrix.remove(r2)
  check(heard() == "40 2" and set() == "40 2", "the route removed: the settings again")
  -- (delay_ms has one, the engine's delay, in hundredths of a ms)
  x = 0.5
  local r3 = modmatrix.route { source = function() return x end, target = "delay_ms", tg = 1, depth = -21 }
  run()
  check(free_curves() == free - 1 and near(value("delay_ms", 1), 19.5) and synth.get(1, "delay_ms") == 30,
        "delay_ms: on a curve", value("delay_ms", 1))
  modmatrix.remove(r3)
  -- (the bank: asked for at the next program change)
  local bank0, voice0 = synth.get(1, "bank"), synth.get(1, "voice")
  x = 1
  local r4 = modmatrix.route { source = function() return x end, target = "bank", tg = 1, depth = 1 }
  run()
  check(synth.get(1, "bank") == bank0 and synth.applied(1, "bank") == bank0 + 1, "bank: moved")
  modmatrix.remove(r4)
  check(synth.applied(1, "bank") == bank0 and synth.get(1, "voice") == voice0, "bank: no more")
  -- a macro moved by a route: its setting stays
  modmatrix.set_macro(1, 10)
  local r5 = modmatrix.route { source = function() return x end, target = "macro1", depth = 20 }
  run()
  check(modmatrix.macro(1) == 10 and near(modmatrix.value("macro1") * 127, 30), "a macro: moved, its value as set")
  modmatrix.set_macro(1, 30)
  run()
  check(near(modmatrix.value("macro1") * 127, 50), "a macro: set meanwhile")
  modmatrix.remove(r5)
  check(near(modmatrix.value("macro1") * 127, 30), "a macro: the route removed")
  modmatrix.set_macro(1, 0)
  synth.voice_set(1, "op3.level", level0)
  synth.set(1, "note_shift", shift0)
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
          routes = { { source = "eg9", target = "cutoff" } } }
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
  performance.apply_table(performance.capture())
  require("tests.pump").settle()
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

  -- a second source scales the depth
  modmatrix.clear()
  local by_value = 0
  modmatrix.set { routes = { { source = "macro1", by = "macro2", target = "cutoff", tg = 2, depth = -60 } },
                  macros = { { name = "One", value = 127 }, { name = "Two" } } }
  cut2 = curves.setting("cutoff", 2)
  run()
  check(near(value("cutoff", 2), cut2), "by: at 0, nothing")
  modmatrix.set_macro(2, 127)
  run()
  check(near(value("cutoff", 2), math.max(0, cut2 - 60)), "by: at 1, all of it")
  modmatrix.set_macro(2, 63.5)
  run()
  check(near(value("cutoff", 2), math.max(0, cut2 - 30)), "by: half")
  local rb = modmatrix.route { source = function() return 1 end, by = function() return by_value end,
                               target = "resonance", tg = 2, depth = 20 }
  by_value = 0/0
  run()
  check(near(value("resonance", 2), curves.setting("resonance", 2)), "by: no number, nothing")
  modmatrix.remove(rb)
  check(not modmatrix.route { source = "lfo1", by = "no such", target = "cutoff" }
        and not modmatrix.route { source = "macro9", target = "cutoff" }, "by: a source there is none of")

  -- the macros
  check(modmatrix.macro(1) == 127 and select(2, modmatrix.macro(1)) == "One", "macros: as set")
  check(not modmatrix.macro(0) and not modmatrix.set_macro(9, 1) and not modmatrix.set_macro(1, 0/0)
        and not modmatrix.set_macro_name(1, 5) and not modmatrix.set_macro(1), "macros: refused")
  modmatrix.set_macro(1, 500)
  check(modmatrix.macro(1) == 127, "macros: kept to the range")
  modmatrix.set_macro_name(1, "  A name that is far too long ")
  check(select(2, modmatrix.macro(1)) == "A name that is f", "macros: a name's size")
  local menu = require "menu"
  targets.cc(targets.find("macro3"))(99)
  check(modmatrix.macro(3) == 99, "macros: a CC's value as it is")
  check(menu.go("/Performance/Macros") and menu.list().items[1].name == "A name that is f"
        and menu.list().items[2].name == "Two" and menu.list().items[3].name == "Macro 3", "macros: in the menu by name")
  menu.event("home")
  check(menu.go("/Performance/Macros/Two"), "macros: one shown")
  menu.set_value(20)
  check(modmatrix.macro(2) == 20 and table.concat({ menu.shown_text() }, "|"):find("Two") ~= nil, "macros: set there")
  menu.undo()
  check(modmatrix.macro(2) == 63.5, "macros: undone")
  menu.event("home")
  -- (a route moves one: what is saved is as it was set)
  local rm = modmatrix.route { source = function() return 1 end, target = "macro3", depth = -9 }
  run()
  check(near(modmatrix.value("macro3") * 127, 90) and modmatrix.get().macros[3].value == 99, "macros: a route moves one")
  modmatrix.remove(rm)
  check(modmatrix.macro(3) == 99, "macros: and back")
  local mt = { tg = {}, midi_thru = { from = "", to = "" }, mod = modmatrix.get() }
  text = perf.serialize(mt, 1)
  h:add(text)
  modmatrix.set(perf.parse(perf.run(text), 1).mod)
  check(modmatrix.macro(3) == 99 and select(2, modmatrix.macro(2)) == "Two", "macros: through a file")
  modmatrix.set(nil)
  check(modmatrix.macro(3) == 0 and select(2, modmatrix.macro(2)) == modmatrix.Standard[2][1] and modmatrix.get() == nil,
        "macros: another performance has its own")
  modmatrix.set_macro(4, 50)
  check(modmatrix.get().macros[4].value == 50 and #modmatrix.get().macros == 4, "macros: moved, so saved")
  warns = modmatrix.set { macros = { { value = "x" }, 5, [9] = { value = 1 }, [4] = { value = 3 } } }
  check(#warns == 3 and modmatrix.macro(4) == 3, "macros: bad ones ignored: " .. #warns)

  -- a TG's level: up at once as it starts, down in its time
  local native = require "native"
  local wait = require("tests.pump").wait
  synth.voice_set(1, "algorithm", 32)           -- (six sines)
  for op = 1, 6 do
    synth.voice_set(1, ("op%d.level"):format(op), 99)
    synth.voice_set(1, ("op%d.mode"):format(op), 0)
    synth.voice_set(1, ("op%d.coarse"):format(op), 1)
    for i = 1, 4 do
      synth.voice_set(1, ("op%d.rate%d"):format(op, i), 99)
      synth.voice_set(1, ("op%d.level%d"):format(op, i), i < 4 and 99 or 0)
    end
  end
  modmatrix.set { level_release = 100, level_attack = 0,
                  routes = { { source = "tg1_level", target = "pan", tg = 2, depth = 1 } } }
  check(modmatrix.value("tg1_level") < 0.01, "level: silent")
  midi.input("virtual", 0x90, 60, 120)
  local most = 0
  for _ = 1, 40 do wait(5) most = math.max(most, modmatrix.value("tg1_level")) end
  log(("level: %.3f at most"):format(most))
  check(most > 0.1 and most <= 1, "level: a note")
  modmatrix.set_level_time("level_release", 5000)
  midi.input("virtual", 0x80, 60, 0)
  midi.input("virtual", 0xB0, 120, 0)   -- (All Sound Off)
  wait(400)
  check(modmatrix.value("tg1_level") > most / 4, "level: slow to fall")
  modmatrix.set_level_time("level_release", 0)
  wait(1000)
  check(modmatrix.value("tg1_level") < most / 10, "level: at once")
  check(modmatrix.value("tg99_level") == 0 and not modmatrix.route { source = "tg0_level", target = "cutoff" },
        "level: a TG there is none of")
  check(modmatrix.get().level_attack == 0 and not modmatrix.set_level_time("level_attack", -1)
        and #modmatrix.set { level_attack = "x", level_release = 9000 } == 2, "level: its times")

  -- a part at a time
  modmatrix.set { lfos = { up_ }, routes = { { source = "lfo1", target = "cutoff", tg = 2 },
                                             { source = "lfo1", target = "pan", tg = 2 } } }
  check(modmatrix.set_part("route", 1, { source = "lfo2", target = "resonance", tg = 2, depth = 5 }), "part: a route")
  check(modmatrix.part("route", 1).target == "resonance" and #modmatrix.routes() == 2, "part: in its place")
  check(not modmatrix.set_part("route", 1, { source = "lfo2", target = "nothing" })
        and modmatrix.part("route", 1).target == "resonance", "part: a wrong one leaves it")
  check(modmatrix.set_part("route", 1, false) and modmatrix.part("route", 1) == false
        and modmatrix.part("route", 2).target == "pan" and #modmatrix.get().routes == 1, "part: taken out, the others stay")
  check(modmatrix.set_part("route", 4, { source = "lfo1", target = "volume", tg = 2 })
        and #modmatrix.get().routes == 2 and modmatrix.part("route", 3) == false, "part: a later number")
  check(modmatrix.set_part("lfo", 3, { rate = 2 }) and modmatrix.set_part("lfo", 1, false)
        and modmatrix.get().lfos[1] == nil and modmatrix.get().lfos[3].rate == 2, "part: LFOs")
  check(not modmatrix.set_part("lfo", 9, false) and not modmatrix.set_part("route", 0, false)
        and not modmatrix.set_part("moon", 1, false) and not modmatrix.set_part("eg", 1, { rates = {} }), "part: refused")
  run()
  modmatrix.set_part("route", 2, false)
  modmatrix.set_part("route", 4, false)
  modmatrix.set_part("lfo", 3, false)
  check(modmatrix.get() == nil and #modmatrix.routes() == 0, "part: none left")

  -- edited while a key is held: it goes on from where it is
  local eg = { rates = { 99, 99, 99, 50 }, levels = { 99, 99, 99, 0 } }
  modmatrix.set { egs = { eg }, lfos = { { shape = "saw", rate = 0.1, key_sync = true } },
                  routes = { { source = "eg1", target = "pan", tg = 2, depth = 5 } } }
  midi.input("virtual", 0x90, 60, 100)
  modmatrix.value("eg1")                -- (it starts when it is first looked at)
  wait(100)
  local up, swung = modmatrix.value("eg1"), modmatrix.value("lfo1")
  eg.rates[4] = 60
  modmatrix.set_part("eg", 1, eg)
  modmatrix.set_part("lfo", 1, { shape = "saw", rate = 0.1, key_sync = true })
  local after, swings = modmatrix.value("eg1"), modmatrix.value("lfo1")
  wait(100)
  check(up == 1 and after == 1 and modmatrix.value("eg1") == 1, "an envelope edited, the key down: it stays")
  check(math.abs(swings - swung) < 0.05, "an LFO that starts with the key: set again, it goes on")
  modmatrix.set_part("lfo", 1, { shape = "random", rate = 0.1, key_sync = true })
  local drawn = {}
  for i = 1, 4 do
    midi.input("virtual", 0x90, 61, 100)
    midi.input("virtual", 0x80, 61, 0)
    run()
    drawn[i] = modmatrix.value("lfo1")
  end
  check(drawn[1] ~= drawn[2] or drawn[2] ~= drawn[3] or drawn[3] ~= drawn[4], "a random LFO that starts with the key: a new value for each")
  -- (a script's over it, the key let go meanwhile: the performance's is not left open)
  hooks.as("t_eg", modmatrix.eg, 1, eg)
  midi.input("virtual", 0x80, 60, 0)
  modmatrix.release("t_eg")
  modmatrix.value("eg1")
  wait(600)
  check(modmatrix.value("eg1") < 0.6, "a script's envelope gone, the key up: the other falls")
  modmatrix.set(nil)

  -- a CC moved with no route set is known to the next matrix
  midi.input("virtual", 0xB0, 74, 127)
  check(modmatrix.value("cc74") == 1, "a CC with no routes: known")
  midi.input("virtual", 0xB0, 74, 0)

  -- a macro that a route holds: the next matrix has none of it, and what is set meanwhile is its setting
  local hold = { macros = { { value = 40 } }, routes = { { source = function() return 1 end, target = "macro1", depth = -40 } } }
  modmatrix.set(hold)
  run()
  check(modmatrix.value("macro1") == 0, "macros: held at 0")
  modmatrix.set_macro(1, 0)
  check(modmatrix.get().macros == nil, "macros: set to what a route has made of it")
  modmatrix.set(hold)
  run()
  modmatrix.set { lfos = { { rate = 1 } } }
  check(modmatrix.macro(1) == 0, "macros: none left over from the matrix before")

  -- System Reset: the performance's matrix again, the scripts' gone
  modmatrix.set { routes = { { source = "mod_wheel", target = "cutoff", tg = 2 } } }
  modmatrix.route { source = "mod_wheel", target = "pan", tg = 2 }
  run()
  midi.input("virtual", 0xB1, 1, 127)
  midi.input("virtual", 0xFF)
  check(#modmatrix.routes() == 1 and #modmatrix.get().routes == 1, "System Reset: the performance's only")
  check(at("mod_wheel") == 0, "System Reset: the wheel at rest")
  modmatrix.clear()
  do                                    -- twelve parameters of eight TGs or more: a curve for each
    local many = {}
    for op = 1, 6 do
      many[2 * op - 1] = { source = "mod_wheel", target = ("op%d.gain"):format(op), depth = 1 }
      many[2 * op] = { source = "mod_wheel", target = ("op%d.amount"):format(op), depth = 1 }
    end
    modmatrix.set { routes = many }
    run()
    check(curves.Slots - free_curves() == math.min(curves.Slots, 12 * native.md_tg_count()), "more targets than 64")
  end
  modmatrix.clear()
  check(#modmatrix.routes() == 0 and modmatrix.get() == nil, "clear: none")
  modmatrix.set_macro(1, 0.5)
  local moved = #modmatrix.routes()
  modmatrix.clear()
  modmatrix.set_macro(1, 0.5)
  check(moved > 0 and #modmatrix.routes() == moved, "clear: a macro moved after it has its routes again")
  modmatrix.clear()
  modmatrix.set { routes = { { source = "mod_wheel", target = "pan", tg = 2 }, { source = "lfo1", target = "mod.route3.depth" },
                             { source = "mod_wheel", target = "cutoff", tg = 2 } } }
  modmatrix.set_part("route", 1, false)
  check(modmatrix.get().routes[1].target == "mod.route2.depth", "a route taken out: what moves another's depth goes with it")
  modmatrix.clear()
  check(free_curves() == curves.Slots, "every curve stopped")

  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
