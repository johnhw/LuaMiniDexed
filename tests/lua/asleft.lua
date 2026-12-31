-- Test of the box as it was left (asleft.lua). Run with the console command "test asleft".
--
-- The volume, once it has settled and no note sounds, and what the menus set are in the file, and there at the next
-- start: the volume no louder than the limit; not 0. What the settings file has had changed since counts. A
-- read-only card is not written; a file with a mistake is put aside. All put back.

local asleft = require "asleft"
local card = require "card"
local config = require "config"
local datafile = require "datafile"
local jobs = require "jobs"
local menu = require "menu"
local N = require "native"
local ownfile = require "ownfile"
local synth = require "synth"
local lfs = require "lfs"

local M = {}

local Volume = "sound.master_volume"

function M.run(log)
  local check = require("tests.check").new(log)
  local file, settled, quiet, mode = asleft.File, asleft.SettledMs, asleft.QuietMs, card.mode
  local volume, limit = synth.master_volume(), config.get("sound.start_limit")
  asleft.File, asleft.SettledMs, asleft.QuietMs = "SD:/test-asleft.txt", 0, 0       -- (a Lua error in a .lua is a failure to run-qemu.sh)
  local function look()
    asleft.look() asleft.look()         -- (seen, then the same)
    while jobs.busy() do jobs.tick() end
  end
  local function kept()
    local t = datafile.read(asleft.File)
    return t and datafile.run(t, "as left", {}) or { left = {}, instead_of = {} }
  end
  -- The next start: the settings as their file has them, then what was left
  local function start()
    config.restore({})
    asleft.start()
    synth.boot(config.current)
  end
  os.remove(asleft.File)
  local given = config.given(Volume)
  synth.set_master_volume(given)
  asleft.start()
  look()
  check("nothing changed: nothing written", lfs.attributes(asleft.File), nil)

  -- The volume
  local function wait_until(done)
    local t = N.md_clock_us()
    while not done() and N.md_clock_us() - t < 500000 do end
  end
  local function sounds() return synth.voice_count(1) > 0 end
  local function silent() return not sounds() end
  synth.note_on(1, 60, 100)
  wait_until(sounds)
  look()                                -- (nothing to write yet, but played on)
  require("midi").panic()
  wait_until(silent)
  synth.set_master_volume(50)
  asleft.QuietMs = 300
  look()
  check("played until just now: not written", lfs.attributes(asleft.File), nil)
  asleft.QuietMs = 0
  synth.note_on(1, 60, 100)
  wait_until(sounds)
  look()
  check("a note sounds: not written", lfs.attributes(asleft.File), nil)
  require("midi").panic()
  wait_until(silent)
  look()
  check("the volume: written", kept().left[Volume], 50)
  check("the volume: what the settings had", kept().instead_of[Volume], given)
  start()
  check("the next start", synth.master_volume(), 50)
  synth.set_master_volume(110)
  look()
  start()
  check("no louder than the limit", kept().left[Volume] .. " " .. synth.master_volume(), "110 64")
  config.set("sound.start_limit", 127)
  asleft.start()
  check("another limit", config.get(Volume), 110)
  synth.set_master_volume(0)
  look()
  check("0 is not kept", kept().left[Volume], 110)
  synth.set_master_volume(given)
  look()
  check("as the settings have it: nothing kept", kept().left[Volume], nil)
  synth.set_master_volume(40)
  look()
  config.set("sound.start_limit", 0)
  asleft.start()
  check("limit 0: as the settings", config.get(Volume), given)
  synth.set_master_volume(70)
  look()
  check("limit 0: not kept", kept().left[Volume], 40)
  synth.set_master_volume(given)
  config.set("sound.start_limit", nil)

  -- A setting, in the menus; by a script or the console it lasts till power off
  local pcch = config.given("performance.select_channel")
  menu.go("/Performance/PCCH")
  menu.event("down")
  local set = config.get("performance.select_channel")
  check("the menus: changed", set ~= pcch, true)
  look()
  check("the menus: kept", kept().left["performance.select_channel"], set)
  start()
  check("the menus: the next start", config.get("performance.select_channel"), set)
  menu.go("/Performance/PCCH")
  menu.event("up")
  look()
  check("back as it was: nothing kept", next(kept().left), nil)
  config.set("performance.select_channel", 5)
  look()
  check("not by the menus: not kept", next(kept().left), nil)
  config.set("performance.select_channel", nil)

  -- One that the settings file has as false: false is what it had, and not "none"
  local notes = "controls.midi_notes"
  check("false in the settings file", config.given(notes), false)
  asleft.set(notes, true)
  look()
  check("... changed: kept beside it", kept().instead_of[notes], false)
  start()
  check("... the next start", config.get(notes), true)
  asleft.set(notes, false)
  look()
  check("... put back: nothing kept", next(kept().left), nil)

  -- The settings file changed since: it counts
  datafile.write(asleft.File, 'return { left = { ["sound.master_volume"] = 50, ["tempo.source"] = "midi" }, instead_of = { ["sound.master_volume"] = '
    .. given + 1 .. ', ["tempo.source"] = "' .. config.given("tempo.source") .. '" } }')
  start()
  check("the settings file changed since", synth.master_volume() .. " " .. config.get("tempo.source"), given .. " midi")
  asleft.set("tempo.source", config.given("tempo.source"))

  -- What is not a setting, or a value of it: left out, said, and the file kept
  datafile.write(asleft.File, 'return { left = { ["no.such"] = 1, ["sound.master_volume"] = 45 }, instead_of = { ["sound.master_volume"] = ' .. given .. " } }")
  start()
  check("what is not a setting: the rest", synth.master_volume(), 45)
  synth.set_master_volume(46)
  look()
  check("... and the file put aside", lfs.attributes(asleft.File .. ".bad") ~= nil and kept().left[Volume], 46)
  os.remove(asleft.File .. ".bad")

  -- A read-only card
  card.mode = function() return "readonly" end
  synth.set_master_volume(60)
  look()
  asleft.finish()
  check("read-only: not written", kept().left[Volume], 46)
  card.mode = mode
  asleft.finish()
  while jobs.busy() do jobs.tick() end  -- (the reboot waits for it: card.lua)
  check("a reboot: written", kept().left[Volume], 60)

  -- A performance saved: the volume is written with it, though it was moved just now and a note sounds
  local performance = require "performance"
  local from = performance.capture()
  asleft.SettledMs, asleft.QuietMs = 10000, 5000
  synth.set_master_volume(58)
  look()
  check("moved just now: not written", kept().left[Volume], 60)
  synth.note_on(1, 60, 100)
  performance.save_new("As Left")
  while performance.busy() do performance.tick() end
  check("a performance saved: the volume too", kept().left[Volume], 58)
  if performance.name():find("As Left", 1, true) then performance.delete(performance.current()) end
  require("midi").panic()
  wait_until(silent)
  performance.apply_table(from)
  while performance.busy() do performance.tick() end
  asleft.SettledMs, asleft.QuietMs = 0, 0

  -- A write that fails is done again: not at once, but later, or at a reboot
  local write_steps, retry, tries = jobs.write_steps, ownfile.RetryMs, 0
  local function fail(yes)
    jobs.write_steps = yes and function() tries = tries + 1 return nil, "meant" end or write_steps
  end
  fail(true)
  synth.set_master_volume(61)
  look() look() look()
  check("a write that fails: not again at once", tries, 1)
  fail(false)
  asleft.finish()
  while jobs.busy() do jobs.tick() end
  check("a write that failed, then a reboot", kept().left[Volume], 61)
  ownfile.RetryMs = 0
  fail(true)
  synth.set_master_volume(62)
  look()
  fail(false)
  look()
  check("a write that failed: again later", kept().left[Volume], 62)
  tries = 0
  fail(true)
  ownfile.save("SD:/test-own.txt", "one")       -- (as the venue EQ's and the learnt CCs')
  while jobs.busy() do jobs.tick() end
  fail(false)
  look()
  check("another's, too", tries .. " " .. tostring(datafile.read("SD:/test-own.txt")), "1 one")
  os.remove("SD:/test-own.txt")
  ownfile.RetryMs = retry

  -- A reboot, and another value, while a write is under way: the later one is there, and never two writes at once
  synth.set_master_volume(63)
  asleft.look() asleft.look()
  jobs.tick()                                   -- (the task has it, and has not put it in place)
  check("a write under way", jobs.doing ~= nil and kept().left[Volume] ~= 63, true)
  synth.set_master_volume(59)
  asleft.finish()
  while jobs.busy() do jobs.tick() end
  check("a reboot as it is written", kept().left[Volume], 59)
  check("nothing left of it", lfs.attributes(asleft.File .. datafile.Tmp), nil)

  os.remove(asleft.File)
  asleft.File, asleft.SettledMs, asleft.QuietMs = file, settled, quiet
  config.restore({})
  config.set("sound.start_limit", limit ~= config.given("sound.start_limit") and limit or nil)
  synth.set_master_volume(given)
  asleft.start()
  synth.set_master_volume(volume)
  ownfile.load(asleft.File)
  menu.event("home")
  return check.done()
end

return M
