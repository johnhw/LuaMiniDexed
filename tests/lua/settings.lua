-- Test of changing settings while running (config.set, and the modules' config.on_change)
-- and of checkpoints keeping them. Run with the console command "test
-- settings".
--
-- Errors; a live setting (midi.program_change: a program change is then
-- ignored); an effect setting, with the performance's own effect values
-- kept; one that applies from the next boot; back to the file's;
-- config.changes; a checkpoint restoring the settings; scripts' handlers
-- (config.on_change: run, removed when one fails, gone with the script).
-- Leaves the settings as the file has them.
-- lualint: globals test_seen (its scripts set them)

local N = require "native"
local config = require "config"
local synth = require "synth"
local midi = require "midi"
local fx = require "fx"
local checkpoint = require "checkpoint"
local performance = require "performance"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

local function settle()
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    performance.tick()
  end
end

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

  settle()
  local start = checkpoint.take()
  fx.apply(nil)         -- no performance's own effect values (they win over settings)
  check(next(config.changes()) == nil, "no changes at first")
  local ok, err = config.set("midi.nothing", 1)
  check(ok == nil and err:find("not a setting"), "not a setting")
  ok, err = config.set("midi.program_change", "yes")
  check(ok == nil and err:find("midi.program_change", 1, true) == 1, "a wrong kind")

  -- live: program changes ignored
  local ch = synth.channel(1)
  if ch == "omni" then ch = 1 end
  local status = 0xC0 + (tonumber(ch) or 1) - 1
  local voice = synth.get(1, "voice")
  local other = voice == 6 and 7 or 6
  check(config.set("midi.program_change", false) == "live", "program_change: live")
  check(config.get("midi.program_change") == false, "get")
  midi.play(status, other - 1)                  -- (MIDI's programs from 0)
  check(synth.get(1, "voice") == voice, "a program change ignored")
  check(config.set("midi.program_change", nil) == "live" and config.get("midi.program_change") == true,
        "back to the file's")
  midi.play(status, other - 1)
  check(synth.get(1, "voice") == other, "a program change taken")
  midi.play(status, voice - 1)

  -- an effect: the setting changes, a performance's own value stays
  local size = fx.value("reverb", "size")
  fx.set("delay", "feedback", 0.31)             -- as a performance's would be
  check(config.set("reverb.size", 0.25) == "live", "reverb.size: live")
  check(math.abs(fx.value("reverb", "size") - 0.25) < 1e-6, "reverb.size applied")
  check(math.abs(fx.value("delay", "feedback") - 0.31) < 1e-6, "the performance's own value kept")

  -- from the next boot
  check(config.set("engine.polyphony", 4) == "reboot", "engine.polyphony: next boot")
  local changes = config.changes()
  check(count(changes) == 2 and changes["reverb.size"] == 0.25 and changes["engine.polyphony"] == 4,
        "changes")

  -- a checkpoint keeps them
  local cp = checkpoint.take()
  check(cp.settings["reverb.size"] == 0.25, "checkpoint: the settings")
  -- a table that contains itself: refused (changes() overflowed the stack)
  local loop = { demo = {} }
  loop.demo.again = loop
  ok, err = config.set("modules", loop)
  check(ok == nil and err:find("contains itself", 1, true) ~= nil, "a table that contains itself")
  check(pcall(config.changes), "changes() after it")
  config.set("modules", nil)

  config.set("reverb.size", nil)
  config.set("engine.polyphony", nil)
  config.set("midi.ignore_all_notes_off", true)
  check(checkpoint.restore(cp), "checkpoint: restore")
  settle()
  changes = config.changes()
  check(count(changes) == 2 and changes["reverb.size"] == 0.25
        and config.get("midi.ignore_all_notes_off") == false, "checkpoint: the settings back")

  local scripts = require "scripts"
  -- What a file's value would be held to holds for one set too; nothing else moves
  config.set("lua.late_note", 5)
  config.set("engine.polyphony", 65)
  config.set("network.hostname", "a b.local")
  config.set("engine.oversampling", 5)
  check(config.get("lua.late_note") == 20 and config.get("engine.polyphony") == config.platform.MaxNotes
        and config.get("network.hostname") == "a-b" and config.get("engine.oversampling") == 4, "held to what they may be")
  config.restore(changes)

  -- Whose a value is; what a restore puts back goes under a script's
  config.restore({})
  check(config.whose("reverb.size") ~= "set since the start", "whose: the file's, or the default")
  config.set("reverb.size", 0.4)
  scripts.load("t_over", 'require("config").set("reverb.size", 0.9)')
  check(config.whose("reverb.size") == "the script t_over's" and config.changes()["reverb.size"] == 0.4, "whose: a script's")
  config.restore({ ["reverb.size"] = 0.2 })
  check(math.abs(config.get("reverb.size") - 0.9) < 1e-6 and config.changes()["reverb.size"] == 0.2, "restored under it")
  scripts.unload("t_over")
  check(config.get("reverb.size") == 0.2 and config.whose("reverb.size") == "set since the start", "there once it goes")
  config.set_for_now("reverb.size", 0.6)
  check(next(config.changes()) == nil, "set for now: not a change to keep")
  config.restore({ ["reverb.size"] = 0.1 })
  check(config.get("reverb.size") == 0.6, "... which a restore leaves")
  config.restore(changes)
  config.set("reverb.size", changes["reverb.size"])

  -- false: none, for one that may be (a pin the board has)
  local pin = config.loaded.usb.gadget_pin
  config.loaded.usb.gadget_pin = 22
  config.set("usb.gadget_pin", nil)
  check(config.get("usb.gadget_pin") == 22 and config.set("usb.gadget_pin", false) and config.get("usb.gadget_pin") == nil
        and config.changes()["usb.gadget_pin"] == false, "a pin taken away")
  config.restore({ ["usb.gadget_pin"] = false })
  check(config.get("usb.gadget_pin") == nil and config.get("reverb.size") == size, "... and restored so")
  config.restore({})
  check(config.get("usb.gadget_pin") == 22 and not config.set("midi.baud_rate", false), "... and back; false is no number")
  config.loaded.usb.gadget_pin = pin
  config.set("usb.gadget_pin", nil)
  config.restore(changes)

  -- scripts follow settings too: every handler runs, a script's goes
  -- with it, and one that fails is reported and removed
  local fault = require "fault"
  _G.test_seen = {}
  check(scripts.load("t_watch", [[
		local config = require "config"
		config.on_change("reverb", function(cfg, path)
			test_seen[#test_seen + 1] = path .. "=" .. tostring(cfg.reverb.size)
		end)
		config.on_change("engine.polyphony", function() test_seen[#test_seen + 1] = "poly" end)
	]]) == true, "a script that follows settings")
  check(scripts.load("t_bad", [[
		require("config").on_change("reverb.size", function() error("boom") end)
	]]) == true, "a script whose handler fails")
  local faults = fault.counts["config reverb.size"] or 0
  check(config.set("reverb.size", 0.5) == "live", "reverb.size: still live")
  check(math.abs(fx.value("reverb", "size") - 0.5) < 1e-6, "applied, with a script's handler too")
  check(table.concat(test_seen, " ") == "reverb.size=0.5", "the script's handler ran")
  check((fault.counts["config reverb.size"] or 0) == faults + 1, "the failing handler reported")
  config.set("reverb.size", 0.25)
  check((fault.counts["config reverb.size"] or 0) == faults + 1, "and removed")
  check(config.set("engine.polyphony", 5) == "reboot", "a script's handler makes nothing live")
  scripts.unload("t_watch")
  scripts.unload("t_bad")
  config.set("reverb.size", 0.3)
  check(#test_seen == 3, "an unloaded script's handlers gone")
  _G.test_seen = nil

  -- a setting a script sets goes with it
  local function set_by(name, v)
    scripts.load(name, ("require('config').set('reverb.size', %s)"):format(v))
  end
  local function is(v)
    return config.get("reverb.size") == v and math.abs(fx.value("reverb", "size") - v) < 1e-6
  end
  config.set("reverb.size", 0.3)
  set_by("t_set1", 0.6)
  check(is(0.6) and config.changes()["reverb.size"] == 0.3
        and config.set_by_scripts()["reverb.size"] == "t_set1", "a script's setting: applied, not among the changes")
  scripts.unload("t_set1")
  check(is(0.3) and next(config.set_by_scripts()) == nil, "back when the script goes")
  set_by("t_set1", 0.6)
  set_by("t_set2", 0.7)
  scripts.unload("t_set1")
  check(is(0.7), "another script's over it stays")
  scripts.unload("t_set2")
  check(is(0.3), "both gone: back to before the first")
  set_by("t_set1", 0.6)
  set_by("t_set2", 0.7)
  scripts.unload("t_set2")
  check(is(0.6), "the one on top gone: the one under it")
  config.set("reverb.size", 0.4)
  scripts.unload("t_set1")
  check(is(0.4), "set since by the user: it stays")
  -- a checkpoint: without the script's, which stays while it is loaded
  set_by("t_set1", 0.6)
  local with = checkpoint.take()
  check(with.settings["reverb.size"] == 0.4, "a checkpoint: without the script's")
  config.set("midi.program_change", false)
  checkpoint.restore(with)
  settle()
  check(config.get("reverb.size") == 0.6 and config.get("midi.program_change") == true, "restored: the script's stays")
  scripts.reset()                       -- (a System Reset's)
  check(is(0.4), "a System Reset: back")

  config.set("reverb.size", nil)
  config.set("engine.polyphony", nil)
  check(next(config.changes()) == nil and math.abs(fx.value("reverb", "size") - size) < 1e-6,
        "as the file has them")
  checkpoint.restore(start)
  settle()

  return checks.done()
end

return M
