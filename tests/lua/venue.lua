-- Test of the venue EQ (venue.lua, audio/venue_eq.h). Run with the console command "test venue".
--
-- Its values: ranges, what is refused, switched off and on; heard: a low note lower with the low shelf down, as
-- it was with it flat or switched off; no performance changes it or has it, no route may move it, a
-- CC's target and the menus do; kept in its file and read again, a wrong file said. All put back.

local datafile = require "datafile"
local fault = require "fault"
local menu = require "menu"
local midi = require "midi"
local modmatrix = require "modmatrix"
local N = require "native"
local performance = require "performance"
local sched = require "sched"
local synth = require "synth"
local targets = require "targets"
local venue = require "venue"
local hash = require "tests.hash"
local jobs = require "jobs"

local M = {}

local function wait(ms)
  local limit = N.md_clock_us() + ms * 1000
  while N.md_clock_us() < limit do N.md_watchdog_kick() end
end

function M.run(log)
  local h, failed = hash.new(), 0
  local function check(ok, what, more)
    h:add(what .. (ok and " ok" or " FAILED"))
    if not ok then
      failed = failed + 1
      log(("FAILED %s: %s"):format(what, tostring(more)))
    end
  end
  local file, saved, problems = venue.File, {}, fault.problem_count
  for _, p in ipairs(venue.params) do saved[p.name] = venue.get(p.name) end
  venue.File = "SD:/test-venue.txt"         -- (a Lua error in a .lua is a failure to run-qemu.sh)
  os.remove(venue.File)
  venue.start()
  check(#venue.params == 14 and venue.get("low_gain") == 0 and venue.get("enabled") == 1, "flat with no file")
  check(venue.set("low_gain", -99) == -24 and not venue.set("low_gain", "x") and not venue.set("bass", 1)
        and not venue.set("low_gain", 0/0) and venue.get("low_gain") == -24, "kept to the range, and refused")

  -- heard: one sine at a low note, the output's peak (nothing above the shelf, and no beating)
  local voice = synth.voice_copy(1)
  synth.voice_init(1)                   -- (whatever the card's voice was)
  local function peak()
    wait(250)
    N.md_audio_peak(1, 1)
    wait(300)
    return N.md_audio_peak(1, 1)
  end
  venue.set("low_gain", 0)
  venue.set("low_freq", 400)
  wait(50)
  synth.note_on(1, 36, 100)             -- (TG 1 alone: others may play the card's voices to the same key)
  local flat = peak()
  venue.set("low_gain", -18)
  local cut = peak()
  venue.set("enabled", 0)
  local off = peak()
  venue.set("enabled", 1)
  local again = peak()
  venue.flat()
  local flat2 = peak()
  synth.note_off(1, 36)
  midi.input("virtual", 0xB0, 120, 0)
  log(("peaks: flat %.4f, cut %.4f, off %.4f, on %.4f, flat %.4f"):format(flat, cut, off, again, flat2))
  check(flat > 0.002 and cut < flat * 0.3 and cut > flat * 0.05, "a low note, cut")
  check(off > flat * 0.7 and again < flat * 0.3 and flat2 > flat * 0.7, "switched off, on, and flat")
  synth.voice_paste(1, voice)

  -- the unit's: no performance's
  venue.set("mid1_gain", 5)
  local cp = performance.capture()
  check(cp.venue_eq == nil and not (cp.effects and cp.effects.venue_eq), "not in a performance")
  performance.apply_table(cp)
  local limit = N.md_clock_us() + 5000000
  while performance.busy() and N.md_clock_us() < limit do N.md_watchdog_kick() performance.tick() end
  check(venue.get("mid1_gain") == 5, "a performance leaves it")
  check(not modmatrix.route { source = "lfo1", target = "venue_eq.low_gain" }, "no route moves it")
  targets.cc(targets.find("venue_eq.high_gain"))(127)
  check(venue.get("high_gain") == 24, "a CC does")
  check(menu.go("/Venue EQ/Low gain") and menu.value() and menu.value().value == 0, "in the menus", menu.path())
  menu.set_value(-6)
  check(venue.get("low_gain") == -6 and menu.undo() and venue.get("low_gain") == 0, "set there, and undone")
  menu.event("home")

  -- its file
  local save = venue.SaveMs
  venue.SaveMs = 20
  venue.set("low_gain", -4.5)
  venue.set("enabled", false)
  limit = N.md_clock_us() + 2000000
  while not datafile.read(venue.File) and N.md_clock_us() < limit do N.md_watchdog_kick() sched.run() jobs.tick() end
  local text = datafile.read(venue.File) or ""
  h:add(text)
  venue.SaveMs = save
  venue.start()
  check(venue.get("low_gain") == -4.5 and venue.get("enabled") == 0 and venue.get("mid1_gain") == 5, "read again", text)
  check(fault.problem_count == problems, "no problems")
  datafile.write(venue.File, "return { low_gain = 'x', mid1_gain = 3 }")
  venue.start()
  check(venue.get("low_gain") == 0 and venue.get("mid1_gain") == 3 and fault.problem_count == problems + 1, "a wrong value: said")
  datafile.write(venue.File, "return {")
  venue.start()
  check(venue.get("mid1_gain") == 0 and fault.problem_count == problems + 2, "a wrong file: flat, and said")

  -- (and not written over by the next change)
  venue.SaveMs = 20
  venue.set("low_gain", -2)
  limit = N.md_clock_us() + 2000000
  while not datafile.read(venue.File .. ".bad") and N.md_clock_us() < limit do N.md_watchdog_kick() sched.run() jobs.tick() end
  venue.SaveMs = save
  while jobs.busy() do N.md_watchdog_kick() jobs.tick() end
  check(datafile.read(venue.File .. ".bad") == "return {", "a wrong file: kept aside")
  venue.start()
  check(venue.get("low_gain") == -2, "... and a new one begun")

  -- A reboot (card.lua) just after a change: it is saved, and not again later
  venue.set("low_gain", -3)
  venue.finish()
  while jobs.busy() do N.md_watchdog_kick() jobs.tick() end
  venue.start()
  check(venue.get("low_gain") == -3, "a reboot soon after a change", venue.get("low_gain"))
  os.remove(venue.File .. ".bad")

  os.remove(venue.File)
  venue.File = file
  venue.start()
  menu.undo_clear()
  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
