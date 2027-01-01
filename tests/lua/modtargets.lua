-- Test of what a modulation route can move beside the sound's own parameters. Run with the console command
-- "test modtargets".
--
-- An LFO's rate (in Hz, and one in beats), which goes on from where it is at each change; the depth of a route of
-- the performance's; the tempo that plays; a number of a script's settings, with the script there, not yet there, or
-- gone: what is set, shown and saved stays as it was; an operator's pitch, at audio rate. Each by a route and by a
-- CC. The updates are run with a time of the test's (modmatrix.run).

local check_lib = require "tests.check"
local config = require "config"
local curves = require "curves"
local hooks = require "hooks"
local modmatrix = require "modmatrix"
local performance = require "performance"
local scriptdata = require "scriptdata"
local synth = require "synth"
local targets = require "targets"
local tempo = require "tempo"

local M = {}

function M.run(log)
  local check = check_lib.new(log)
  local mod_was = modmatrix.get()
  local now = 2e9
  local function run(ms)
    now = now + (ms or 10) * 1000
    modmatrix.run(now)
  end
  local function near(a, b, within) return a and b and math.abs(a - b) < (within or 1e-3) end
  local function cc(path, v) targets.cc(check.must(targets.find(path), path))(v) end
  local by = 0
  local function source() return by end

  -- an LFO's rate
  modmatrix.set { lfos = { { shape = "saw", rate = 1 }, { shape = "saw", beats = 4 } } }
  local route = check.must(modmatrix.route { source = source, target = "mod.lfo1.rate", depth = 9 }, "a route to an LFO's rate")
  run()
  check("rate: as it is set", (select(2, modmatrix.lfo_rate(1))), 1)
  local function saw(n, ms) return modmatrix.value("lfo" .. n, nil, now + (ms or 0) * 1000) end
  local before = saw(1)
  by = 1
  run(0)
  modmatrix.run(now + 5000)
  now = now + 5000
  check.ok(near(select(2, modmatrix.lfo_rate(1)), 10), "rate: moved", select(2, modmatrix.lfo_rate(1)))
  local from = saw(1)
  check.ok(near((from - before) / 2 % 1, 0.005, 0.001), "rate: it goes on from where it was", ("%.4f, %.4f"):format(before, from))
  check.ok(near((saw(1, 20) - from) / 2 % 1, 0.2, 0.001), "rate: ten times as fast", saw(1, 20) - from)
  check("rate: the setting stays", (modmatrix.lfo_rate(1)), 1)
  check("rate: and so it is saved", modmatrix.get().lfos[1].rate, 1)
  modmatrix.remove(route)
  check("rate: the route gone", (select(2, modmatrix.lfo_rate(1))), 1)

  -- one in beats leaves the beat while it is moved, and is with it again after
  route = check.must(modmatrix.route { source = source, target = "mod.lfo2.rate", depth = 2 }, "a route to one in beats")
  by = 0
  run()
  local hz = modmatrix.lfo_rate(2)
  check.ok(near(hz, tempo.bpm() / 240), "beats: its rate in Hz", hz)
  by = 1
  run()
  check.ok(near(select(2, modmatrix.lfo_rate(2)), hz + 2), "beats: moved", select(2, modmatrix.lfo_rate(2)))
  modmatrix.value("lfo2", nil, now)
  modmatrix.remove(route)
  check.ok(near(saw(2), 2 * (tempo.beat() / 4 % 1) - 1, 0.02), "beats: with the beat again")
  check("beats: no knob sets its rate", (targets.find("mod.lfo2.rate").set(nil, 3)), nil)

  -- a knob: in ratios, and what it sets is saved
  cc("mod.lfo1.rate", 127)
  check("rate: a CC's top", (modmatrix.lfo_rate(1)), 50)
  cc("mod.lfo1.rate", 64)
  check.ok(near(modmatrix.lfo_rate(1), 0.73, 0.02), "rate: its middle", modmatrix.lfo_rate(1))
  check.ok(near(modmatrix.get().lfos[1].rate, modmatrix.lfo_rate(1)), "rate: saved as it was set")
  check("rate: no such LFO", targets.find("mod.lfo9.rate"), nil)
  check("rate: one that is not set", (targets.find("mod.lfo3.rate").set(nil, 1)), nil)
  -- (a script's over it: a knob moves the one that plays, and the performance's is as it was)
  local saved = modmatrix.get().lfos[1].rate
  hooks.as("t_modt", modmatrix.lfo, 1, { rate = 3 })
  cc("mod.lfo1.rate", 127)
  check("rate: a script's", (modmatrix.lfo_rate(1)), 50)
  check("rate: not the performance's", modmatrix.get().lfos[1].rate, saved)
  modmatrix.release("t_modt")
  check.ok(near(modmatrix.lfo_rate(1), saved), "rate: the performance's again")

  -- a route's depth: at 0 in the performance, opened by another
  local cutoff = synth.get(2, "cutoff")
  synth.set(2, "cutoff", 50)
  local one = 1
  hooks.as("t_modt", modmatrix.source, "t_one", function() return one end)
  modmatrix.set { routes = { { source = "t_one", target = "cutoff", tg = 2, depth = 0 } } }
  route = check.must(modmatrix.route { source = source, target = "mod.route1.depth", depth = -30 }, "a route to a depth")
  by = 0
  run()
  run()
  check.ok(near(curves.setting("cutoff", 2), 50) and near(modmatrix.targets()[1][3], 50), "depth: none")
  by = 1
  run()
  run()
  check("depth: moved", (select(2, modmatrix.depth(1))), -30)
  check.ok(near(modmatrix.targets()[1][3], 20), "depth: so is its target", modmatrix.targets()[1][3])
  check("depth: saved as it was", modmatrix.get().routes[1].depth, 0)
  modmatrix.remove(route)
  run()
  check.ok(near(modmatrix.targets()[1][3], 50), "depth: none again")
  cc("mod.route1.depth", 127)
  check("depth: a CC's top, the target's range", (modmatrix.depth(1)), 99)
  cc("mod.route1.depth", 64)
  check("depth: its middle", (modmatrix.depth(1)), 0)
  cc("mod.route1.depth", 0)
  check("depth: its bottom, and saved", modmatrix.get().routes[1].depth, -99)
  check("depth: where a knob is", targets.position(targets.find("mod.route1.depth")), 0)
  cc("mod.route2.depth", 90)            -- (no such route: nothing)
  check("depth: no such route", (targets.find("mod.route2.depth").set(nil, 1)), nil)
  -- (a route that moves its own depth, or two each other's: no number runs away)
  modmatrix.set { routes = { { source = "t_one", target = "mod.route2.depth", depth = 1e6 },
                             { source = "t_one", target = "mod.route1.depth", depth = 1e6 } } }
  for _ = 1, 50 do run() end
  check.ok(math.abs((select(2, modmatrix.depth(1)))) <= 2e6, "depth: two that move each other", (select(2, modmatrix.depth(1))))
  modmatrix.set(nil)
  synth.set(2, "cutoff", cutoff)

  -- the tempo that plays: the performance's own too, where the setting does nothing to it
  local was_saved, setting = tempo.saved(), config.get("tempo.bpm")
  tempo.apply(96)
  cc("tempo", 127)
  check("tempo: a CC's top", tempo.saved(), 300)
  check("tempo: get", targets.find("tempo").set(nil, 133) and targets.find("tempo").get(), 133)
  check("tempo: the setting stays", config.get("tempo.bpm"), setting)
  check("tempo: no route", modmatrix.route { source = source, target = "tempo" }, nil)
  tempo.apply(was_saved)

  -- a script's setting, named before the script is there
  modmatrix.set { routes = { { source = "t_one", target = "script.t_modt.gate", depth = 20.4 },
                             { source = "t_one", target = "script.t_modt.mode", depth = 1 } } }
  check("script: a route to one not there yet", #modmatrix.routes(), 2)
  run()
  local told = {}
  local _, cfg = hooks.as("t_modt", performance.script_settings, "t_modt", {
    { "gate", "number", 50, min = 0, max = 100 }, { "mode", "choice", "a", choices = { "a", "b" } } }, nil,
    function(c, key) told[#told + 1] = key .. " " .. c[key] end)
  run()
  check("script: moved", cfg.gate, 70)
  check("script: a choice is not", cfg.mode, "a")
  check("script: it is told", table.concat(told, ", "), "gate 70")
  run()
  check("script: once", #told, 1)
  local t = targets.find("script.t_modt.gate")
  check("script: the setting", t.get(), 50)
  check("script: as it is saved", (scriptdata.gather(performance.capture()).t_modt or {}).gate, nil)
  t.set(nil, 90)
  run()
  check("script: set meanwhile", cfg.gate, 100)
  check("script: that is saved", scriptdata.gather(performance.capture()).t_modt.gate, 90)
  cfg.gate = 10                         -- (the script's own hand)
  run()
  check("script: set by the script", cfg.gate, 30)
  check("script: and kept", t.get(), 10)
  modmatrix.set_part("route", 1, false)
  check("script: the route gone", cfg.gate, 10)
  check("script: a route of a script's to its choice: refused",
    modmatrix.route { source = source, target = "script.t_modt.mode" }, nil)
  modmatrix.set_part("route", 1, { source = "t_one", target = "script.t_modt.gate", depth = 5 })
  run()
  hooks.release("t_modt")
  one = 0
  run()
  check("script: unloaded while it is moved", targets.find("script.t_modt.gate").get(), nil)
  modmatrix.set(nil)

  -- an operator's pitch: a curve, in semitones, and not in whole ones
  if synth.op_pitch and targets.find("op1.pitch") then
    check("pitch: a value", synth.op_pitch(1, 2, 0.5), true)
    check.ok(near(curves.applied("op2.pitch", 1), 0.5), "pitch: as it is heard", curves.applied("op2.pitch", 1))
    synth.op_pitch(1, 2, 100)
    check.ok(near(curves.applied("op2.pitch", 1), 48), "pitch: held to its range", curves.applied("op2.pitch", 1))
    synth.op_pitch(1, 2, 0)
    by = -0.25
    route = check.must(modmatrix.route { source = source, target = "op2.pitch", tg = 1, depth = 7 }, "a route to an operator's pitch")
    run()
    require("tests.pump").wait(30)
    check.ok(near(curves.applied("op2.pitch", 1), -1.75), "pitch: a route", curves.applied("op2.pitch", 1))
    modmatrix.remove(route)
    check.ok(near(curves.applied("op2.pitch", 1), 0), "pitch: and back", curves.applied("op2.pitch", 1))
  end

  modmatrix.set(mod_was)
  return check.done()
end

return M
