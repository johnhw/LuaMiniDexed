-- Fuzz in QEMU (tests/run-fuzz.sh puts this on the card as
-- SD:/lua/tests/fuzz.lua): random menu keys, MIDI and actions, a few
-- every main-loop pass, from a timed task, so that the menus' timers, the
-- performance loads and saves and the redraws all run as they do in use.
-- Then the checks a player relies on: no errors caught, Home reached,
-- after a panic no note held, a note plays, the memory as it was.
--
--   fuzz.start(seconds, seed, per_tick)   from the console: lua require("tests.fuzz").start(60, 1)
--   fuzz.report()                         logs the results (after the run),
--                                         last "fuzz: verdict PASS" or
--                                         "fuzz: verdict FAIL (why)"
--
-- The keys also go anywhere in the menus now and then (menu.go), and the MIDI
-- has NRPNs and RPNs (tests/run-fuzz.sh --coverage showed them unreached).
-- System Reset is sent now and then (its task is sched.own's: it goes on). Not
-- sent: the reset, reboot and checkpoint actions (Lua or the kernel starts
-- again), and SysEx that writes to the card (bank dumps). The menus may save and delete performances: the card
-- is the test card.

local N = require "native"
local S = require "synth"
local midi = require "midi"
local actions = require "actions"
local fault = require "fault"
local sched = require "sched"
local fuzzlib = require "tests.fuzzlib"

local M = {}

local Keys = { "up", "up", "up", "down", "down", "down", "select", "select", "back", "back",
         "home", "press_up", "press_down", "program_up", "program_down", "bank_up",
         "bank_down", "tg_up", "tg_down" }
local Actions = { "mute", "mute", "volume_up", "volume_down", "tune_up", "tune_down", "tune_reset",
      "panic", "learn", "learn_mode", "save_log", "goto:/TG1/Voice", "goto:/Problems",
      "perf:1", "perf:2", "perf:999", "perf_bank:1", "set:tg1.volume+5", "set:tg2.cutoff=10",
      "set:reverb.level=0.4", "set:no.such=1", { "mute", "mute" }, "no_such_action" }

local stats = { keys = 0, midi = 0, actions = 0, resets = 0, slowest = 0, ticks = 0 }
local slow = {}                 -- [what] = the longest it took, us
local task, r, memory0, faults0, stop_at
local finished                  -- the task came to its end

local function pick(list) return list[r(1, #list)] end

local function timed(what, fn, ...)
  local t0 = fault.clock()
  fn(...)
  local us = fault.clock() - t0
  if us > (slow[what] or 0) then slow[what] = us end
end

-- A place anywhere in the menus, drawn by walking the tree (menu.menus): random keys seldom get deep
-- (tests/run-fuzz.sh --coverage found Library, Notes, Take, Text and Unison never opened)
local function anywhere()
  local menu = require "menu"
  local m, names = menu.menus and menu.menus.main, {}
  for _ = 1, r(1, 6) do
    if type(m) ~= "table" or #m == 0 then break end
    local it = m[r(1, #m)]
    if type(it) ~= "table" or type(it.name) ~= "string" then break end
    names[#names + 1] = it.name
    m = it.menu
  end
  return "/" .. table.concat(names, "/")
end

local function one()
  local x = r(1, 100)
  if x <= 6 then
    local path = anywhere()
    timed("go", function() require("menu").go(path) end)
    for _ = 1, r(0, 4) do require("ui").menu_event(pick(Keys)) end    -- (and about there)
    stats.keys = stats.keys + 1
  elseif x <= 45 then
    local key = pick(Keys)
    timed("key " .. key, require("ui").menu_event, key)
    stats.keys = stats.keys + 1
  elseif x <= 90 and r(1, 400) == 1 then  -- System Reset: what the scripts made goes, and the notes
    timed("system reset", midi.input, nil, 0xFF)
    stats.resets = stats.resets + 1
  elseif x <= 90 then
    local ch = r(0, 15)
    local y = r(1, 10)
    if y <= 4 then midi.input(nil, 0x90 + ch, r(0, 127), r(0, 127))
    elseif y <= 6 then midi.input(nil, 0x80 + ch, r(0, 127), r(0, 127))
    elseif y == 7 and r(1, 4) == 1 then        -- an NRPN or RPN: random CCs seldom make one
      local nrpn = r(1, 2) == 1
      -- (mostly those it knows: the RPNs MIDI defines, the NRPNs of midi.nrpn as start set it)
      local num = r(1, 4) == 1 and { r(0, 127), r(0, 127) }
                  or nrpn and pick({ { 1, 20 }, { 1, 21 }, { 2, 0 } }) or pick({ { 0, 0 }, { 0, 1 }, { 0, 2 }, { 127, 127 } })
      midi.input(nil, 0xB0 + ch, nrpn and 99 or 101, num[1])
      midi.input(nil, 0xB0 + ch, nrpn and 98 or 100, num[2])
      midi.input(nil, 0xB0 + ch, pick({ 6, 38, 96, 97 }), r(0, 127))
      if r(1, 2) == 1 then midi.input(nil, 0xB0 + ch, 38, r(0, 127)) end
    elseif y == 7 then
      local cc = r(0, 127)
      midi.input(nil, 0xB0 + ch, cc, r(0, 127))
    elseif y == 8 then midi.input(nil, 0xE0 + ch, r(0, 127), r(0, 127))
    elseif y == 9 then midi.input(nil, 0xC0 + ch, r(0, 127))
    elseif r(1, 4) > 1 then midi.input(nil, 0xD0 + ch, r(0, 127))
    else                                -- SysEx: a voice parameter, or bytes
      local bytes = { 0xF0, 0x43, 0x10 + r(0, 15), r(0, 3) == 0 and r(0, 127) or 0, r(0, 127), r(0, 127) }
      for _ = 1, r(0, 8) do bytes[#bytes + 1] = r(0, 127) end
      if bytes[4] == 0x09 then bytes[4] = 0 end -- (a bank dump is saved to the card)
      if r(1, 5) > 1 then bytes[#bytes + 1] = 0xF7 end
      timed("sysex", midi.input, nil, string.char(unpack(bytes)))
    end
    stats.midi = stats.midi + 1
  else
    local a = pick(Actions)
    timed("action " .. (type(a) == "table" and "list" or a), actions.run, a, r(-3, 3))
    stats.actions = stats.actions + 1
  end
end

-- What it makes go wrong on purpose, as run-fuzz.sh finds it in the log (plain text): none
M.Expected = {}

-- The failures that count: the errors caught
local function failures() return fuzzlib.faults() end

local steps, run                -- fuzzlib's: each step from a seed of its own

-- Steps played again, as the report gives them (a test of a failure)
function M.replay(list) run:replay(list) end

-- verbose: a step number, from which each is logged (true: from the first)
function M.start(seconds, seed, per_tick, verbose)
  steps = fuzzlib.steps(seed or 1)
  r = steps.r
  run = fuzzlib.runner("fuzz", steps, one, failures)
  fuzzlib.meant(M.Expected)
  run.verbose = verbose == true and 1 or verbose
  collectgarbage()
  memory0 = collectgarbage("count")
  faults0 = 0
  for _, n in pairs(fault.counts) do faults0 = faults0 + n end
  stop_at = sched.now() + (seconds or 60) * 1e6
  finished = false
  require("config").set("performance.select_to_load", r(0, 1) == 1)
  require("config").set("midi.nrpn", { ["1:20"] = "cutoff", ["1:21"] = "reverb.level", ["2:0"] = "volume" })
  task = sched.own.every(5, function()       -- (own: a System Reset does not cancel it)
    if sched.now() >= stop_at then finished = true return false end
    local t0 = fault.clock()
    run:tick(per_tick or 3)
    stats.slowest = math.max(stats.slowest, fault.clock() - t0)
    stats.ticks = stats.ticks + 1
  end)
end

local function down_notes()
  local n = 0
  for tg = 1, N.md_tg_count() do n = n + select(2, S.voice_count(tg)) end
  return n
end

function M.report(log)
  log = log or print
  local fails = {}
  local function need(ok, what) if not ok then fails[#fails + 1] = what end end
  local why = run:report(log)    -- (first: what it watched, and a failure made short)
  require("config").set("midi.nrpn", nil)       -- (as start set it)
  need(why == nil, why)
  need(stats.ticks < 1000 or stats.keys > 0 and stats.midi > 0 and stats.actions > 0, "a kind of step never played")
  -- (done: it came to its end; one that was cancelled, by a System Reset say, played on no more)
  local state = finished and "done" or sched.now() >= stop_at and "cancelled before its end" or "still running"
  need(finished, "the task " .. state)
  log(("fuzz: %d ticks, %d keys, %d MIDI, %d actions, %d System Resets; slowest tick %d us; task %s")
    :format(stats.ticks, stats.keys, stats.midi, stats.actions, stats.resets, stats.slowest,
      state))
  for where, n in pairs(fault.counts) do log(("fuzz: errors at %s: %d"):format(where, n)) end
  local faults = fuzzlib.faults()
  log(("fuzz: errors caught: %d (before: %d; made on purpose, by a fuzz beside it: %d)")
    :format(faults, faults0, fuzzlib.meant_count()))
  need(faults == 0, "errors caught")
  local kinds = {}
  for what in pairs(slow) do kinds[#kinds + 1] = what end
  table.sort(kinds, function(a, b) return slow[a] > slow[b] end)
  for i = 1, math.min(8, #kinds) do log(("fuzz: slowest %s: %d us"):format(kinds[i], slow[kinds[i]])) end
  log(("fuzz: problems: %d"):format(fault.problem_count))
  local seen = {}
  for _, p in ipairs(fault.problems) do
    local key = p.where .. ": " .. p.text
    if not seen[key] then seen[key] = true; log("fuzz: problem " .. key) end
  end
  -- back to normal
  N.md_mute_set(0)
  actions.run("panic")
  actions.run("tune_reset")
  require("menu").event("home")
  require("menu").event("home")
  local down = down_notes()
  log(("fuzz: notes down after panic: %d"):format(down))
  need(down == 0, "notes down after panic")
  collectgarbage()
  log(("fuzz: Lua memory %d KB, was %d KB"):format(collectgarbage("count"), memory0))
  log("fuzz: verdict " .. (#fails == 0 and "PASS" or "FAIL (" .. table.concat(fails, "; ") .. ")"))
end

return M
