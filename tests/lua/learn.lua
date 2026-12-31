-- Test of MIDI learn (lua/learn.lua) beyond its basics (tests/lua/issues.lua
-- and fx.lua): which CC is learnt when several move, re-learning one,
-- relative encoders, pickup, forgetting one CC, learn mode in the menus and
-- the learn actions; a value a CC moves shown for a moment. Run with the console command "test learn".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. Leaves the synthesizer's state as it was; its file goes
-- in SD:/test.

local learn = require "learn"
local S = require "synth"
local menu = require "menu"
local hooks = require "hooks"
local actions = require "actions"
local targets = require "targets"
local fx = require "fx"
local native = require "native"

local M = {}

function M.run(log)
  local check = require("tests.check").new(log)

  local saved = { file = learn.File, pickup = learn.pickup, volume = S.get(1, "volume"), pan = S.get(1, "pan"),
      cutoff = S.get(1, "cutoff"), level = fx.get("delay", "level"),
      resonance = S.get(1, "resonance"), size = fx.get("reverb", "size") }
  local written = require "tests.written"
  learn.File = "SD:/test/learn.txt"          -- (a Lua error in a .lua is a failure to run-qemu.sh)
  learn.pickup = false
  learn.set_mode(false)
  learn.forget()
  local learnt, several = nil, 0
  -- (the menus' handlers do not show them: put back at the end)
  local menus_own = {}
  for _, point in ipairs { "learn.learnt", "learn.several" } do
    for _, e in ipairs(hooks.lists[point] or {}) do
      if e.name == "menu.learn" then
        menus_own[point] = e.fn
        hooks.off(point, e.fn)
      end
    end
  end
  local function on_learnt(ch, cc, t, previous, mode)
    learnt = ("%d/%d %s %s %s"):format(ch, cc, t.name, tostring(previous), mode)
  end
  local function on_several() several = several + 1 end
  hooks.on("learn.learnt", on_learnt, { owner = false })
  hooks.on("learn.several", on_several, { owner = false })
  local function arm(path, name)
    learn.target { path = path, name = name }
    learn.arm()
  end
  local function cc(c, ...)
    for _, v in ipairs { ... } do learn.cc(3, c, v) end
  end

  -- One CC: learnt once the window ends
  arm("tg1.volume", "TG1 Volume")
  check("listening", learn.listening(), true)
  check("used up", learn.cc(3, 21, 64), true)
  check("not yet", learn.count(), 0)
  learn.settle()
  check("learnt", learnt, "3/21 TG1 Volume nil absolute")
  check("disarmed", learn.armed(), false)
  cc(21, 127)
  check("moves", S.get(1, "volume"), 127)
  check("mapped", learn.mapped(3, 21), "TG1 Volume")
  check("mapped: the CC map", learn.mapped(3, 74), "cutoff")
  check("mapped: nothing", learn.mapped(3, 85), nil)
  check("channel mode", learn.cc(3, 123, 0), false)

  -- Several: the one that does nothing yet
  learnt = nil
  arm("tg1.pan", "TG1 Pan")
  cc(21, 10, 11)
  cc(22, 5)
  learn.settle()
  check("several: the free one", learnt, "3/22 TG1 Pan nil absolute")
  check("several: the mapped one kept", learn.mapped(3, 21), "TG1 Volume")

  -- Several free: the one that moved most
  learnt = nil
  arm("tg1.pan", "TG1 Pan")
  cc(30, 1)
  cc(31, 1, 2, 3)
  learn.settle()
  check("several: the most moved", learnt, "3/31 TG1 Pan nil absolute")

  -- Several, each doing something: nothing learnt, still listening
  learnt = nil
  arm("tg1.cutoff", "TG1 Cutoff")
  cc(21, 50)
  cc(74, 60)
  learn.settle()
  check("several mapped: none", learnt, nil)
  check("several mapped: told", several, 1)
  check("several mapped: still armed", learn.armed(), true)

  -- One CC that does something: re-learnt, and what it did is told
  cc(74, 61)
  learn.settle()
  check("one mapped: re-learnt", learnt, "3/74 TG1 Cutoff cutoff absolute")
  arm("tg1.pan", "TG1 Pan")
  cc(21, 70)
  learn.settle()
  check("one learnt: re-learnt", learnt, "3/21 TG1 Pan TG1 Volume absolute")
  cc(21, 30)
  check("re-learnt moves", S.get(1, "pan"), 30)

  -- Relative encoders: two's complement and offset
  arm("tg1.volume", "TG1 Volume")
  cc(40, 1, 1, 1, 1)
  learn.settle()
  check("relative: found", learnt, "3/40 TG1 Volume nil relative")
  S.set(1, "volume", 50)
  cc(40, 1)
  check("relative: up", S.get(1, "volume"), 51)
  cc(40, 127, 127)
  check("relative: down", S.get(1, "volume"), 49)
  cc(40, 3)
  check("relative: faster", S.get(1, "volume"), 52)
  arm("tg1.cutoff", "TG1 Cutoff")
  cc(41, 65, 65, 65)
  learn.settle()
  check("offset: found", learnt, "3/41 TG1 Cutoff nil offset")
  S.set(1, "cutoff", 40)
  local before = S.get(1, "cutoff")
  cc(41, 65)
  check("offset: up", S.get(1, "cutoff") > before, true)
  cc(41, 63, 63)
  check("offset: down", S.get(1, "cutoff") < before, true)
  arm("tg1.cutoff", "TG1 Cutoff")
  cc(42, 10, 11, 12, 14)
  learn.settle()
  check("a knob: absolute", learnt, "3/42 TG1 Cutoff nil absolute")

  -- Pickup: a knob moves the value only once it reaches it
  learn.pickup = true
  arm("tg1.volume", "TG1 Volume")
  cc(43, 0)
  learn.settle()
  S.set(1, "volume", 100)
  cc(43, 20, 90)
  check("pickup: waits", S.get(1, "volume"), 100)
  cc(43, 99)
  check("pickup: reached", S.get(1, "volume"), 99)
  cc(43, 40)
  check("pickup: then follows", S.get(1, "volume"), 40)
  S.set(1, "volume", 60)
  cc(43, 50)
  check("pickup: moved elsewhere, waits", S.get(1, "volume"), 60)
  cc(43, 70)
  check("pickup: passed over", S.get(1, "volume"), 70)
  learn.pickup = false
  S.set(1, "volume", 100)
  cc(43, 20)
  check("no pickup: jumps", S.get(1, "volume"), 20)

  -- Kept with their modes; one forgotten
  local n = learn.count()
  written()
  learn.start()
  check("kept", learn.count(), n)
  local modes = {}
  for _, e in ipairs(learn.list()) do modes[#modes + 1] = e.cc .. (e.mode and ("=" .. e.mode) or "") end
  check("kept: modes", table.concat(modes, " "), "21 22 31 40=relative 41=offset 42 43 74")
  learn.forget(3, 22)
  check("forget one", learn.count(), n - 1)
  check("forget one: gone", learn.mapped(3, 22), nil)
  check("forget one: others", learn.mapped(3, 21), "TG1 Pan")

  -- Where a parameter is, as a CC's value
  S.set(1, "volume", 127)
  check("position: number", targets.position(targets.find("tg1.volume")), 127)
  fx.set("delay", "level", 2)
  check("position: effect", targets.position(targets.find("delay.level")), 64)
  check("position: control", targets.position(targets.find("tg1.sustain")), nil)

  -- Learn mode in the menus: each parameter shown is listening, and says so
  local row1
  local function draw(rows) row1 = rows[1] end
  hooks.on("display.draw", draw)
  local multi = native.md_tg_count() > 1
  menu.event("home")
  learn.set_mode(true)
  menu.go("/TG1/Resonance")
  check("mode: listening", learn.listening(), true)
  check("mode: shown", row1:sub(-#(multi and "L:TG1" or "Learn")), multi and "L:TG1" or "Learn")
  check("mode: a menu control passes", learn.cc(16, 46, 127), false)
  learnt = nil
  cc(44, 10)
  learn.settle()
  check("mode: learnt", learnt, "3/44 TG1 Resonance nil absolute")
  check("mode: still on", learn.mode(), true)
  menu.event("back")
  check("mode: a list is not", learn.listening(), false)
  check("mode: a list passes", learn.cc(3, 45, 10), false)
  learn.set_mode(false)
  menu.go("/TG1/Resonance")
  check("mode off: not listening", learn.listening(), false)

  -- The actions
  check("learn action", actions.run("learn"), true)
  check("learn action: armed", learn.armed(), true)
  learn.disarm()
  actions.run("learn_mode")
  check("learn_mode action", learn.mode(), true)
  actions.run("learn_mode")
  check("learn_mode action off", learn.mode(), false)

  -- The Learnt CCs list: shown in turn; Select asks, Keep first, what to do with the one shown
  if multi then
    menu.event("home")
    menu.go("/MIDI/Learnt CCs")
    check("list: first", row1:match("CC%d+ ch%d+"), "CC21 ch3")
    menu.event("up")
    check("list: next", row1:match("CC%d+ ch%d+"), "CC31 ch3")
    n = learn.count()
    menu.event("select")
    check("list: asks", (select(3, menu.shown_text())), "Keep")
    menu.event("select")
    check("list: Keep", learn.count(), n)
    local function mode_of_31() for _, x in ipairs(learn.list()) do if x.cc == 31 then return x.mode or "absolute" end end end
    menu.event("select")
    menu.event("up")
    menu.event("up")
    check("list: an encoder", (select(3, menu.shown_text())), "An encoder")
    menu.event("select")
    check("list: it is one", mode_of_31(), "relative")
    menu.dismiss()
    menu.event("select")
    menu.event("up")
    menu.event("select")
    check("list: a knob again", mode_of_31(), "absolute")
    menu.dismiss()
    menu.event("select")
    for _ = 1, 6 do menu.event("up") end
    menu.event("select")
    check("list: forgets", learn.count(), n - 1)
    check("list: that one", learn.mapped(3, 31), nil)
  end

  -- A value a CC moves is shown for a moment (display.show_cc_edits): a
  -- learnt CC's, the CC map's (a TG setting, an effect's); not a playing
  -- control's, nor with the setting off
  local config = require "config"
  local midi = require "midi"
  local row2
  local function draw2(rows) row1, row2 = rows[1], rows[2] end
  hooks.off("display.draw", draw)
  hooks.on("display.draw", draw2)
  local function shown(what)
    menu.event("home")
    row1, row2 = nil, nil
    what()
    menu.tick()
    return (row1 or "") .. "|" .. (row2 or "")
  end
  local was_shown = config.get("display.show_cc_edits")
  config.set("display.show_cc_edits", true)
  local quiet = menu.EditQuiet
  menu.EditQuiet = 0                    -- shown() presses a key just before
  learn.forget()
  arm("tg1.resonance", "TG1 Resonance")
  cc(47, 10)
  learn.settle()
  local text = shown(function() learn.cc(3, 47, 127) end)
  check("shown: learnt", text:find("Resonance", 1, true) ~= nil and text:find("TG1", 1, true) ~= nil
      and text:find("99", 1, true) ~= nil, true)
  local map = config.get("midi.cc")
  midi.set_cc { [20] = "tg1.cutoff", [21] = "reverb.size", [22] = "tg1.mod_wheel" }
  text = shown(function() midi.input("virtual", 0xB0, 20, 0) end)
  check("shown: the CC map's TG setting", text:find("Cutoff", 1, true) ~= nil
      and text:find("TG1", 1, true) ~= nil, true)
  text = shown(function() midi.input("virtual", 0xB0, 21, 127) end)
  check("shown: an effect's", text:find("Reverb", 1, true) ~= nil
      and text:find("Size", 1, true) ~= nil, true)
  text = shown(function() midi.input("virtual", 0xB0, 22, 100) end)
  check("not shown: a playing control", text:find("Mod", 1, true), nil)
  config.set("display.show_cc_edits", false)
  text = shown(function() midi.input("virtual", 0xB0, 20, 30) end)
  check("not shown: the setting off", text:find("Cutoff", 1, true), nil)
  config.set("display.show_cc_edits", true)
  menu.EditQuiet = 2000                 -- just after a key: the user is at the keys
  text = shown(function() midi.input("virtual", 0xB0, 20, 60) end)
  check("not shown: just after a key", text:find("Cutoff", 1, true), nil)
  menu.EditQuiet = quiet
  config.set("display.show_cc_edits", was_shown)
  midi.input("virtual", 0xB0, 22, 0)
  midi.set_cc(map)
  learn.forget()
  hooks.off("display.draw", draw2)
  menu.event("home")

  -- An encoder on a macro that a route moves: a step from its setting
  local modmatrix = require "modmatrix"
  local sched = require "sched"
  local matrix = modmatrix.get()
  modmatrix.set { macros = { { value = 20 } }, routes = { { source = function() return 1 end, target = "macro1", depth = 40 } } }
  arm("macro1", "Macro 1")
  cc(40, 1, 1, 1, 1)
  learn.settle()
  for _ = 1, 2 do
    modmatrix.run(sched.now() + 1e9)
    cc(40, 1)
  end
  check("relative: a macro a route moves", modmatrix.get().macros[1].value, 22)
  modmatrix.run(sched.now() + 2e9)
  actions.run("set:macro1+1")
  check("set:macro1+1, a route moves it", modmatrix.get().macros[1].value, 23)
  modmatrix.set(matrix)

  -- A pedal that is learnt already, while another is being learnt: it holds no notes
  arm("tg1.pan", "TG1 Pan")
  cc(64, 127)
  learn.settle()
  learn.set_mode(true)
  learn.target { path = "tg1.volume", name = "TG1 Volume" }
  check("a learnt pedal, while learning: not the TGs'", learn.cc(3, 64, 127), true)
  learn.set_mode(false)

  -- A System Reset ends learn mode
  learn.set_mode(true)
  for _, r in ipairs(hooks.resets()) do if r[1] == "learn" then r[2]() end end
  check("System Reset: learn mode off", learn.mode() or learn.listening(), false)

  -- Its file: an entry that names no TG is said, not taken; a file with a mistake is not written over
  local datafile = require "datafile"
  local fault = require "fault"
  local lfs = require "lfs"
  learn.forget()
  local jobs = require "jobs"
  check("written in steps, not in the player's event", jobs.busy(), true)
  jobs.step_us = {}
  written()
  check("... beside the main loop", jobs.step_us.card ~= nil, true)
  local bad = learn.File .. ".bad"
  os.remove(bad)
  datafile.write(learn.File, 'return { { channel = 1, cc = 20, path = "cutoff" }, { channel = 1, cc = 21, path = "tg1.pan" } }')
  local problems = fault.problem_count
  learn.start()
  check("no TG: said", learn.count() .. " " .. fault.problem_count - problems, "1 1")
  local slip = 'return { { channel = 1, cc = 21, path = "tg1.pan" }'
  datafile.write(learn.File, slip)
  learn.start()
  check("a mistake in it: nothing learnt", learn.count(), 0)
  arm("tg1.volume", "TG1 Volume")
  cc(21, 1)
  learn.settle()
  written()
  check("... and kept aside", datafile.read(bad), slip)
  learn.start()
  check("... the new one read", learn.count(), 1)
  cc(21, 2)
  learn.forget(3, 21)
  written()
  check("... only once", lfs.attributes(bad .. "2"), nil)
  os.remove(bad)

  -- As it was
  learn.forget()
  written()
  learn.target(nil)
  learn.File, learn.pickup = saved.file, saved.pickup
  hooks.off("learn.learnt", on_learnt)
  hooks.off("learn.several", on_several)
  for point, fn in pairs(menus_own) do
    hooks.on(point, fn, { name = "menu.learn", owner = false })
  end
  learn.start()
  S.set(1, "volume", saved.volume)
  S.set(1, "pan", saved.pan)
  S.set(1, "cutoff", saved.cutoff)
  S.set(1, "resonance", saved.resonance)
  fx.set("delay", "level", saved.level)
  fx.set("reverb", "size", saved.size)

  return check.done()
end

return M
