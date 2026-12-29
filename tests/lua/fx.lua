-- Test of the effects by name (lua/fx.lua, core/effects.h): the settings
-- rows against C++'s tables, values (clamped, choices, switches), the
-- route (and its setting), a performance's overrides, curve targets, MIDI
-- learn and the menus' steps and labels.
-- Run with the console command "test fx". Each check logs a line only if
-- it fails; the hash covers every check's name and result. Leaves the
-- effects as the settings have them, in the default route.

local S = require "synth"
local fx = require "fx"
local config = require "config"
local curves = require "curves"
local learn = require "learn"

local M = {}

local function f3(v)            -- a float to compare
  return v and ("%.3f"):format(v)
end

local function route_text(r)
  local t = {}
  for _, s in ipairs(r) do t[#t + 1] = table.concat({ s.effect, s.from, s.to }, ">") end
  return table.concat(t, " ")
end

function M.run(log)
  local check = require("tests.check").new(log)

  -- The effects and their parameters, from C++
  -- (as fxparams.lua, made from C++'s source, has them: the kernel is of the same source)
  local function list(effects)
    local names = {}
    for _, e in ipairs(effects) do
      names[#names + 1] = ("%s(%s%s%s)"):format(e.name, e.section, e.routed and " routed" or "", e.insert and " insert" or "")
    end
    return table.concat(names, " ")
  end
  check("effects", list(fx.effects), list(require "fxparams"))
  check("the reverb's kind", list({ fx.by_name.reverb, fx.by_name.dattorro, fx.by_name.chorus }),
        "reverb(reverb routed) dattorro(reverb.dattorro) chorus(chorus routed insert)")
  check("buses", table.concat({ fx.bus_names[0], fx.bus_names[1], fx.bus_names[2] }, " "),
        "main reverb delay")
  local _, rate = fx.find("chorus", "rate")
  check("chorus rate", ("%s %s %s %s %s log=%s"):format(rate.min, rate.max, rate.default,
    rate.step, rate.unit, tostring(rate.log)), "0.05 5 0.6 1.06 Hz log=true")
  local _, rtype = fx.find("reverb", "type")
  check("reverb type choices", table.concat(rtype.choices, ","), "plate,dattorro")
  local _, enabled = fx.find("delay", "enabled")
  check("enabled is a switch", enabled.switch, true)
  check("dattorro has no enabled", fx.find("dattorro", "enabled") and select(2, fx.find("dattorro", "enabled")), nil)

  -- The settings rows (lua/configschema.lua, made from fxparams.lua,
  -- which tools/generate.lua generates from these tables) match
  -- them: each parameter has one, of its kind, with its default and its
  -- range or choices (fxparams.lua not regenerated after a change fails
  -- here)
  local rows = {}
  for _, r in ipairs(config.schema) do rows[r[1]] = r end
  local bad = {}
  for _, e in ipairs(fx.effects) do
    for _, p in ipairs(e.params) do
      local path = e.section .. "." .. p.name
      local r = rows[path]
      local kind = p.switch and "bool" or p.choices and "choice" or "real"
      local default = p[3]
      if not r then
        bad[#bad + 1] = path .. ": no row"
      elseif r[2] ~= kind then
        bad[#bad + 1] = path .. ": kind " .. r[2]
      elseif type(default) == "number" and math.abs(r[3] - default) > 1e-6
             or type(default) ~= "number" and r[3] ~= default then
        bad[#bad + 1] = path .. ": default " .. tostring(r[3]) .. ", C++ " .. tostring(default)
      elseif kind == "real" and (math.abs(r.min - p.min) > 1e-6 or math.abs(r.max - p.max) > 1e-6) then
        bad[#bad + 1] = ("%s: %s to %s, C++ %s to %s"):format(path, tostring(r.min),
          tostring(r.max), tostring(p.min), tostring(p.max))
      elseif kind == "choice" and table.concat(r.choices, ",") ~= table.concat(p.choices, ",") then
        bad[#bad + 1] = path .. ": choices " .. table.concat(r.choices, ",")
      end
      rows[path] = nil
    end
  end
  for path in pairs(rows) do
    local section = path:match("^(.*)%.[%w_]+$")
    for _, e in ipairs(fx.effects) do
      if e.section == section then bad[#bad + 1] = path .. ": not a parameter" end
    end
  end
  table.sort(bad)
  check("settings rows", table.concat(bad, "; "), "")

  -- Values: clamped, NAN and bad names refused, choices by name or
  -- number, switches by bool
  check("set", f3(fx.set("delay", "feedback", 0.25)), "0.250")
  check("get", f3(fx.get("delay", "feedback")), "0.250")
  check("clamped", f3(fx.set("delay", "feedback", 3)), "0.950")
  check("nan", fx.set("delay", "feedback", 0 / 0), nil)
  check("nan: kept", f3(fx.get("delay", "feedback")), "0.950")
  check("unknown", select(2, fx.set("delay", "echo", 1)), "delay.echo: not an effect's parameter")
  check("unknown effect", fx.get("flanger", "rate"), nil)
  check("choice by name", fx.set("reverb", "type", "Dattorro"), 1)
  check("choice value", fx.value("reverb", "type"), "dattorro")
  check("choice by number", fx.set("reverb", "type", 0.2), 0)
  check("bad choice", select(2, fx.set("reverb", "type", "spring")), "reverb.type: spring is not a value of it")
  check("bad choice: kept", fx.get("reverb", "type"), 0)
  check("switch off", fx.set("chorus", "enabled", false), 0)
  check("switch value", fx.value("chorus", "enabled"), false)
  check("switch on", fx.set("chorus", "enabled", 1), 1)

  -- One that has whole steps (the phaser's stages, an even number): what is set, said and saved is what plays,
  -- whichever way it is set
  do
    local native, targets, nrpn, remote = require "native", require "targets", require "nrpn", require "remote"
    local stages = targets.find("phaser.stages")
    local function plays()              -- (the effect's own: the audio takes what was set at its next chunk)
      local t0 = native.md_clock_us()
      while native.md_clock_us() - t0 < 50000 do end
      return targets.applied(stages)
    end
    for _, x in ipairs { { 7, 8 }, { 6.9, 6 }, { 3, 4 }, { 2.9, 2 }, { 11.5, 12 }, { 99, 12 }, { 0, 2 } } do
      check("stages: set " .. x[1], fx.set("phaser", "stages", x[1]), x[2])
      check("stages: got " .. x[1], fx.get("phaser", "stages"), x[2])
      check("stages: plays " .. x[1], plays(), x[2])
    end
    local odd = {}
    for v = 0, 127 do
      targets.cc(stages)(v)
      local n = fx.get("phaser", "stages")
      if n % 2 ~= 0 then odd[#odd + 1] = n end
    end
    check("stages: a CC, even ones only", table.concat(odd, " "), "")
    check("stages: a CC, the last", fx.get("phaser", "stages"), 12)
    config.set("midi.nrpn", { ["9:1"] = "phaser.stages" })
    fx.set("phaser", "stages", 6)
    local from = nrpn.from("t_fx")
    nrpn.cc(1, 99, 9, from)
    nrpn.cc(1, 98, 1, from)
    local e, up = nrpn.cc(1, 96, 0, from)
    e.set(up)
    check("stages: an NRPN's step up", fx.get("phaser", "stages"), 8)
    e, up = nrpn.cc(1, 97, 0, from)
    e.set(up)
    e.set(up)
    check("stages: and two down", fx.get("phaser", "stages"), 4)
    config.set("midi.nrpn", config.default("midi.nrpn"))
    remote.ask("t_fx", 0, 1, '{"set":["phaser.stages",9]}')
    check("stages: over MIDI", fx.get("phaser", "stages"), 10)
    fx.apply { phaser = { stages = 7 } }
    check("stages: a performance's", fx.get("phaser", "stages"), 8)
    check("stages: saved as it plays", fx.saved().phaser.stages, 8)
    fx.apply { phaser = { stages = 14 } }
    check("stages: past its range: as it was given", fx.get("phaser", "stages") .. " " .. fx.saved().phaser.stages, "12 14")
    fx.apply {}
    require("menu").undo_clear()
  end

  -- The route
  check("default route", route_text(fx.route()), route_text(fx.DefaultRoute))
  check("route set", fx.route {
    { effect = "eq", from = "main", to = "main" },
    { effect = "reverb", from = "delay", to = "main" },
    { effect = "delay", from = "reverb", to = "reverb" } }, true)
  check("route now", route_text(fx.route()), "eq>main>main reverb>delay>main delay>reverb>reverb")
  check("empty route", fx.route {}, true)
  check("empty route now", route_text(fx.route()), "")
  check("insert to another bus", select(2, fx.route { { effect = "chorus", from = "main", to = "reverb" } }),
        "step 1: chorus changes a bus in place: from a bus to the same bus")
  check("twice", select(2, fx.route { { effect = "delay", from = "delay", to = "main" }, { effect = "delay", from = "main", to = "main" } }),
        "step 2: delay is in the route already")
  check("dattorro", select(2, fx.route { { effect = "dattorro", from = "reverb", to = "main" } }),
        "step 1: dattorro is not in a route (it goes with another)")
  check("bad bus", fx.route { { effect = "delay", from = "aux", to = "main" } }, nil)
  local long = {}
  for i = 1, fx.MaxRouteSteps + 1 do long[i] = {} end
  check("too long", select(2, fx.route(long)), ("up to %d steps"):format(fx.MaxRouteSteps))
  check("the default route has each routed effect", fx.MaxRouteSteps, #fx.DefaultRoute)
  check("unchanged", route_text(fx.route()), "")
  check("default again", fx.route(fx.DefaultRoute), true)

  -- A performance's overrides: the settings, with its values
  local cfg = config.current or config.resolve({})
  fx.configure(cfg)
  check("no overrides", fx.overrides(), nil)
  local warnings = fx.apply { delay = { level = 0.3, levle = 1 }, reverb = { size = "big", dattorro = { predelay = 20 } },
           flanger = {} }
  check("applied", f3(fx.get("delay", "level")), "0.300")
  check("applied dattorro", f3(fx.get("dattorro", "predelay")), "20.000")
  check("apply warnings", table.concat(warnings, " "), "delay.levle flanger reverb.size")
  local o = fx.overrides()
  check("overrides", o and f3(o.delay.level) .. " " .. f3(o.reverb.dattorro.predelay) .. " "
        .. tostring(o.reverb.size), "0.300 20.000 nil")
  fx.apply(nil)
  check("back to the settings", f3(fx.get("delay", "level")), f3(fx.setting("delay", "level")))
  check("none again", fx.overrides(), nil)

  -- What a save writes: what is not the setting's, or not the built-in default's (0.7), so
  -- that it sounds the same elsewhere; and what the file had past its range
  check("saved: nothing", fx.saved(), nil)
  local other = config.resolve({ reverb = { size = 0.9 } })
  fx.configure(other)
  local function size(over)
    fx.apply(over)
    local s = fx.saved()
    return tostring(s and s.reverb and s.reverb.size)
  end
  check("saved: the setting's, not the default", size(nil), "0.9")
  check("saved: no override", fx.overrides(), nil)
  check("saved: the default, not the setting's", size { reverb = { size = 0.7 } }, "0.7")
  check("saved: neither", size { reverb = { size = 0.5 } }, "0.5")
  check("saved: past its range", size { reverb = { size = 7 } }, "7")
  -- (a setting changed while the performance plays: what is not the performance's follows it)
  local was = config.get("reverb.size")
  fx.configure(cfg)
  fx.apply(nil)
  config.set("reverb.size", 0.9)
  config.set("reverb.size", 0.8)
  check("a setting is followed", f3(fx.get("reverb", "size")), "0.800")
  fx.apply { reverb = { size = 7 } }
  config.set("reverb.size", 1)
  config.set("reverb.size", 0.9)
  check("the file's own is not", tostring(fx.saved().reverb.size) .. " " .. f3(fx.get("reverb", "size")), "7 1.000")
  config.set("reverb.size", was)
  fx.configure(cfg)
  fx.apply(nil)

  -- Curve targets: an effect parameter by its path, in its units
  fx.set("eq", "low_gain", 4.5)
  check("curve setting", f3(curves.setting("eq.low_gain")), "4.500")
  -- (for a moment, as the audio core has taken it and not yet given it to the effect, it is the last one: a chunk at most)
  local native = require "native"
  local by = native.md_clock_us() + 20000
  while f3(curves.applied("eq.low_gain")) ~= "4.500" and native.md_clock_us() < by do end
  check("curve applied", f3(curves.applied("eq.low_gain")), "4.500")
  check("curve: reverb level", f3(curves.setting("reverb.level")), f3(require("fx").get("reverb", "level")))
  check("curve: unknown", curves.play { target = "eq.mid9_gain", points = { { 0, 1 } } }, nil)
  check("delay send target", curves.setting("delay_send", 1), S.get(1, "delay_send"))
  fx.set("eq", "low_gain", fx.setting("eq", "low_gain"))

  -- TG parameters: the delay send and the compressor
  check("delay send param", S.params.delay_send and S.params.delay_send.max, 99)
  check("compressor param", S.params["compressor.enabled"] and S.params["compressor.enabled"].default, 1)
  check("compressor threshold param", S.params["compressor.threshold"] and S.params["compressor.threshold"].default, -20)

  -- The menus' steps and text
  local _, gain = fx.find("eq", "low_gain")
  check("text dB", fx.text(gain, -3), "-3 dB")
  check("text half dB", fx.text(gain, 2.5), "2.5 dB")
  check("step dB", fx.step(gain, 2.5, true), 3)
  check("step dB off grid", fx.step(gain, 2.3, false), 2)
  check("step clamped", fx.step(gain, 24, true), 24)
  local _, freq = fx.find("eq", "low_freq")
  check("log step up", fx.step(freq, 100, true), 106)
  check("log step down", fx.step(freq, 100, false), 94.3)
  check("log text", fx.text(freq, 5040), "5040 Hz")
  check("log text small", fx.text(rate, 0.6), "0.6 Hz")
  check("choice text", fx.text(rtype, 1), "Dattorro")
  check("switch text", fx.text(enabled, 1), "On")
  local _, level = fx.find("delay", "level")
  check("level text", fx.text(level, 0.35), "0.35")
  check("label", fx.label("mid1_q") .. "/" .. fx.label("eq"), "Mid1 Q/EQ")

  -- Every label fits a menu line (14 characters)
  local long = {}
  for _, e in ipairs(fx.effects) do
    for _, p in ipairs(e.params) do
      if #fx.label(p.name) > 14 then long[#long + 1] = fx.label(p.name) end
    end
  end
  check("labels fit", table.concat(long, ", "), "")

  -- MIDI learn: a CC moves an effect parameter over its range (log
  -- parameters logarithmically), and is read back
  local saved_file = learn.File
  learn.File = "SD:/test/fx-learn.lua"
  learn.forget()
  learn.target { path = "delay.level", name = "Delay Level" }
  learn.arm()
  check("learn: learns", learn.cc(2, 30, 0), true)
  learn.settle()
  learn.cc(2, 30, 127)
  check("learn: top", f3(fx.get("delay", "level")), "4.000")
  learn.cc(2, 30, 64)
  check("learn: middle", f3(fx.get("delay", "level")), "2.016")
  learn.target { path = "eq.low_freq", name = "EQ Low freq" }
  learn.arm()
  learn.cc(2, 31, 0)
  learn.settle()
  learn.cc(2, 31, 0)
  check("learn: log bottom", f3(fx.get("eq", "low_freq")), "20.000")
  learn.cc(2, 31, 127)
  check("learn: log top", f3(fx.get("eq", "low_freq")), "20000.000")
  learn.cc(2, 31, 64)
  check("learn: log middle", math.floor(fx.get("eq", "low_freq") + 0.5), 650)
  require "tests.written"()
  learn.start()         -- read back
  check("learn: kept", learn.count(), 2)
  learn.cc(2, 30, 0)
  check("learn: kept moves", f3(fx.get("delay", "level")), "0.000")
  learn.forget()
  require "tests.written"()
  learn.File = saved_file
  learn.target(nil)

  -- The route in the settings
  local c, w = config.resolve({ sound = { effects_route = { { effect = "eq", from = "main", to = "main" } } } })
  check("route setting", #w .. " " .. route_text(c.sound.effects_route), "0 eq>main>main")
  local _, w2 = config.resolve({ sound = { effects_route = { { "eq", "main" } } } })
  check("bad route setting", table.concat(w2, "; "),
        "sound.effects_route: a table is not a list (8 at most) of { effect = , from = , to = } (or { effect, from, to })")
  local c3, w3 = config.resolve({ sound = { effects_route = { { "eq", "main", "main" } } } })
  check("route setting, in order", #w3 .. " " .. route_text(c3.sound.effects_route), "0 eq>main>main")
  check("no route setting", config.resolve({}).sound.effects_route, nil)

  -- An effect cleared (a sound that is not a number): a problem once, then a line
  local fault, native = require "fault", require "native"
  local real, n = native.md_fx_not_finite, native.md_fx_not_finite()
  native.md_fx_not_finite = function() return n end
  local before = fault.problem_count
  fx.check_cleared()
  check("cleared: none", fault.problem_count - before, 0)
  n = n + 3
  fx.check_cleared()
  check("cleared: a problem", fault.problem_count - before, 1)
  check("cleared: what", fault.problems[#fault.problems].text,
        "an effect or a TG's filter had a sound that is not a number, and was cleared (chunks: 3)")
  n = n + 1
  fx.check_cleared()
  check("cleared: again, no problem", fault.problem_count - before, 1)
  native.md_fx_not_finite = real

  -- Put back
  fx.configure(cfg)
  fx.route(fx.DefaultRoute)
  check("restored", fx.overrides(), nil)

  return check.done()
end

return M
