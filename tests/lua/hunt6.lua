-- Test of the faults that the correctness review of 31 December 2026 found, each as it would have shown: run with the
-- console command "test hunt6".
--
--   owners         what MiniDexed does for a script (sched.own: a reboot that waits for a save, a save that waits)
--                  goes on once the script is unloaded; a script's own long work goes with it
--   library        the voice library opens after the script that opened it went while it was read
--   segments       the displays' refresh goes on through a System Reset
--   curves         a slot's curve moved to another target puts the first back
--   ownfile        a file sent over FTP is taken, or put aside, and not written over
--   performance    its file sent, renamed or half loaded: a save loses nothing
--   tempo, checkpoint, script settings, reset   what is the performance's own, or waits to be written, is not lost
--   scripts, .ini files   a script stopped as it loads gives way to the one before; only what was not converted is said
--   files known by their content, voices sent twice, the EQ, a load's error, a bank not there, a lost clock: the hunt of the same day
--   menu.go        a press that opens nothing on the way to a TG, whose group it goes through: an end, not a second of
--                  the same again until the watchdog (the fuzz of 2 January 2027)
--
-- Leaves TG 1 as the performance had it.

local events = require "events"
local hooks = require "hooks"
local performance = require "performance"
local pump = require "tests.pump"
local sched = require "sched"
local scripts = require "scripts"

local M = {}

function M.run(log)
  local checks = require("tests.check").new(log)
  local check = checks.ok
  local function pass()
    events.drain()
    sched.run()
    performance.tick()
  end
  local function wait(ms) pump.wait(ms, pass) end
  -- A script that runs fn as it is loaded, and goes at once
  local function by_a_script(fn)
    rawset(_G, "hunt6_fn", fn)
    local ok, why = scripts.load("hunt6-script", "hunt6_fn()")
    check(ok, "the script loads: " .. tostring(why))
    scripts.unload("hunt6-script")
    rawset(_G, "hunt6_fn", nil)
  end

  -- owners
  local ran = {}
  by_a_script(function()
    sched.own.after(10, function() ran.own = tostring(hooks.owner_now() or "nobody's") end)
    sched.own.work(function(pause) for _ = 1, 3 do pause() end end, function(ok) ran.own_work = ok end, 0)
    sched.after(10, function() ran.its = true end)
    sched.work(function(pause) for _ = 1, 3 do pause() end end, function() ran.its_work = true end, 0)
  end)
  wait(100)
  check(ran.own == "nobody's", "sched.own: goes on, as nobody's")
  check(ran.own_work == true, "sched.own.work: goes on")
  check(not ran.its and not ran.its_work, "a script's own: gone with it")

  -- library
  do
    local L = require("synth").library()
    hooks.run("file.changed", "SD:/sysex/library/x.syx", "write")       -- (to be read again)
    by_a_script(function() L.open() end)
    for _ = 1, 40 do
      if L.ready() then break end
      wait(100)
    end
    check(L.ready(), "library: read, the script gone")
  end

  -- segments: the task that refreshes them (there is none here)
  do
    local config = require "config"
    local was = config.get "display.segments"
    local before = {}
    for _, t in ipairs(sched.list()) do before[t] = true end
    config.set("display.segments", { { mode = "tg" } })
    local task
    for _, t in ipairs(sched.list()) do if t.period and not before[t] then task = t end end
    check(task ~= nil, "segments: refreshed")
    require("midi").input("test", 0xFF)
    wait(50)
    check(task and not task.cancelled, "segments: after a System Reset too")
    config.set("display.segments", was)
  end

  -- curves
  do
    local curves, S = require "curves", require "synth"
    local volume = S.get(1, "volume")
    local setting = volume == 90 and 80 or 90
    S.set(1, "volume", setting)
    local slot = curves.play { target = "volume", tg = 1, points = { { 0, 10 } } }
    wait(100)
    check(math.abs(curves.applied("volume", 1) - 10) < 1, "curves: moves the volume")
    curves.play { slot = slot, target = "pan", tg = 1, points = { { 0, 20 } } }
    wait(100)
    check(math.abs(curves.applied("volume", 1) - setting) < 1, "curves: moved to another target, the first is as set")
    curves.stop(slot)
    wait(100)
    S.set(1, "volume", volume)
  end

  -- ownfile: a file that came over FTP while the box runs
  do
    local datafile, jobs, lfs, ownfile = require "datafile", require "jobs", require "lfs", require "ownfile"
    local path = "SD:/test-own6.lua"
    local function sent(text)
      datafile.write(path, text)
      hooks.run("file.changed", path, "write")
    end
    local function saved(text)
      ownfile.save(path, text)
      while jobs.busy() do pass() end
    end
    local again = 0
    datafile.write(path, "return { 1 }")
    ownfile.load(path, function() again = again + 1 end)
    sent("return { 2 }")
    check(again == 1, "a file sent: read again")
    ownfile.load(path)
    sent("return { 3 }")
    saved("return { 4 }")
    local kept = datafile.read(path .. ".bad")
    check(datafile.read(path) == "return { 4 }" and kept == "return { 3 }", "a file sent that is read at the start only: put aside")
    os.remove(path) os.remove(path .. ".bad")

    local learn = require "learn"
    local file = learn.File
    learn.File = path
    learn.start()
    datafile.write(path, 'return { { channel = 1, cc = 20, path = "tg1.volume" }, { channel = 1, cc = 21, path = "tg1.pan" } }')
    hooks.run("file.changed", path, "write")
    local all = #learn.list() + 0
    check(all == 2, "learnt CCs sent: taken")
    os.remove(path) os.remove(path .. ".bad")
    learn.File = file
    learn.start()

    local ownvoices = require "ownvoices"
    local dir = ownvoices.Dir
    ownvoices.Dir = "SD:/test-voices"
    lfs.mkdirs(ownvoices.Dir)
    local bank = ownvoices.open "x"
    ownvoices.store("x", bank, 1, { name = "One" })
    datafile.write(ownvoices.Dir .. "/x.lua", 'return { { name = "One" }, { name = "Sent" } }')
    hooks.run("file.changed", ownvoices.Dir .. "/x.lua", "write")
    ownvoices.keep("x", bank, { name = "Mine" })
    local now = ownvoices.open "x"
    check(#now.voices == 3 and now.voices[2].name == "Sent", "voices sent: kept beside those stored after")
    os.remove(ownvoices.Dir .. "/x.lua") os.remove(ownvoices.Dir)
    ownvoices.Dir = dir
  end

  -- the current performance's file: sent, renamed, half loaded
  do
    local datafile, lfs, S = require "datafile", require "lfs", require "synth"
    local cp = performance.capture()
    local from = performance.where()
    local done, why
    local function save() done = nil performance.save_as(false, function(ok, err) done, why = ok or false, err end) pump.settle(pass) end
    performance.save_new "Hunt Six"
    pump.settle(pass)
    local at = performance.where()
    if at.path ~= from.path then            -- (a card with performance banks)
      local text = datafile.read(at.path)
      datafile.write(at.path, text .. "-- sent\n")
      hooks.run("file.changed", at.path, "write")
      save()
      check(done == false and tostring(why):find("another", 1, true), "a performance sent over: a save does not lose it")
      performance.select(at.id)
      pump.settle(pass)
      save()
      check(done == true, "loaded: saved")

      local set_all, n = S.set_all, 0
      S.set_all = function(...) n = n + 1 if n == 2 then error("made up") end return set_all(...) end
      performance.select(at.id)
      pcall(pump.settle, pass)
      S.set_all = set_all
      pump.settle(pass)
      check(n >= 2, "a load that fails half way: failed")
      save()
      check(done == false, "a load that fails half way: a save is refused")
      performance.select(at.id)
      pump.settle(pass)

      local dir = at.path:match("^(.*)/")
      local renamed = at.path:gsub("Hunt Six", "Hunt Renamed")
      os.rename(at.path, renamed)
      hooks.run("file.changed", renamed, "write")
      wait(performance.ListWaitMs + 100)
      pump.settle(pass)
      save()
      local number, files = at.path:match("(%d+)_[^/]*$"), 0
      for name in lfs.dir(dir) do if name:sub(1, #number + 1) == number .. "_" then files = files + 1 end end
      check(done == true and files == 1, "renamed: saved there")
      check(performance.name() == "Hunt Renamed", "renamed: its name")
      performance.delete(at.id)
      pump.settle(pass)
    end
    performance.apply_table(cp, from)
    pump.settle(pass)
  end

  -- a performance's own tempo and time signature stay as the settings change
  do
    local config, tempo = require "config", require "tempo"
    local bpm, sig = config.get "tempo.bpm", config.get "tempo.time_signature"
    local was_bpm, was_sig = tempo.saved(), tempo.saved_signature()
    tempo.apply(91) tempo.apply_signature("3/4")
    config.set("tempo.bpm", 104) config.set("tempo.time_signature", "6/8")
    check(tempo.saved() == 91 and tempo.time_signature() == "3/4", "a performance's own tempo: stays")
    tempo.apply(0) tempo.apply_signature("settings")
    check(tempo.time_signature() == "6/8", "the settings': as they are now")
    config.set("tempo.bpm", 103)
    check(tempo.saved() == 0, "the settings' tempo: followed")
    config.set("tempo.bpm", bpm) config.set("tempo.time_signature", sig)
    tempo.apply(was_bpm) tempo.apply_signature(was_sig)
  end

  -- a checkpoint saved twice in a row, and restored: the second
  do
    local checkpoint, S = require "checkpoint", require "synth"
    local dir, volume = checkpoint.Dir, S.get(1, "volume")
    checkpoint.Dir = "SD:/test-checkpoints"
    local jobs = require "jobs"
    local step_us = jobs.StepUs
    jobs.StepUs = 0                     -- (a TG a pass)
    S.set(1, "volume", 11)
    checkpoint.save "hunt6"
    for _ = 1, 3 do performance.tick() end      -- (the first is being made)
    S.set(1, "volume", 22)
    checkpoint.save "hunt6"
    checkpoint.load "hunt6"
    pump.settle(pass)
    check(S.get(1, "volume") == 22, "a checkpoint saved twice: not the first restored")
    S.set(1, "volume", 33)
    checkpoint.load "hunt6"
    pump.settle(pass)
    check(S.get(1, "volume") == 22, "the second is what is kept")
    jobs.StepUs = step_us
    os.remove(checkpoint.Dir .. "/hunt6.lua") os.remove(checkpoint.Dir)
    checkpoint.Dir = dir
    S.set(1, "volume", volume)
  end

  -- a script's setting that this version of it does not know: saved again
  do
    local cp = performance.capture()
    local with = performance.capture()
    with.scripts = { ["hunt6-set"] = { bars = 16, track = 2 } }
    scripts.load("hunt6-set", [[
      local cfg = require("performance").script_settings("hunt6-set", { { "bars", "choice", 4, choices = { 2, 4, 8 } }, { "track", "number", 1, min = 1, max = 4 } })
    ]])
    performance.apply_table(with)
    pump.settle(pass)
    local own = (performance.capture().scripts or {})["hunt6-set"] or {}
    check(own.track == 2 and own.bars == 16, "a script's setting not understood: kept")
    scripts.unload "hunt6-set"
    performance.apply_table(cp)
    pump.settle(pass)
  end

  -- what waits to be written is, before a full reset
  do
    local card, datafile = require "card", require "datafile"
    local path = "SD:/test-reset6.lua"
    require("ownfile").save(path, "return {}")
    if card.reset_asked then card.reset_asked() end
    check(datafile.read(path) == "return {}", "a full reset: what waited is written first")
    os.remove(path)
    -- (and while an upload waits for the card, which goes no further until the reset)
    local N = require "native"
    local busy = N.md_card_busy
    N.md_card_busy = function() return 1 end
    require("ownfile").save(path, "return {}")
    card.reset_asked()
    N.md_card_busy = busy
    check(datafile.read(path) == "return {}", "a full reset in an upload: written too")
    os.remove(path)

    -- an empty settings file: what is added to it would be all that there is, and the last good one's next
    local config = require "config"
    local file = config.File
    config.File = path
    datafile.write(path, "")
    local added, why = config.append({ ["midi.program_change"] = false }, "a test")
    config.File = file
    check(not added and tostring(why):find "is empty", "an empty settings file is not added to")

    -- what a cut upload left in a folder of samples
    local lfs = require "lfs"
    lfs.mkdir "SD:/test-left6"
    datafile.write("SD:/test-left6/a.wav", "x")
    datafile.write("SD:/test-left6/big.wav" .. datafile.Tmp, "x")
    local list = require("filelist").read("SD:/test-left6", ".wav", "Samples")
    check(#list == 1 and not lfs.attributes("SD:/test-left6/big.wav" .. datafile.Tmp), "what a cut upload left is removed at a listing")
    os.remove "SD:/test-left6/a.wav" os.remove "SD:/test-left6" os.remove(path)
  end

  -- a script that the watchdog stops as it loads, in the place of one that ran: that one is back
  do
    local runs = { n = 0 }
    rawset(_G, "hunt6_runs", runs)
    scripts.load("hunt6-late", "hunt6_runs.n = hunt6_runs.n + 1")
    runs.stop = function() scripts.stopped "hunt6-late" runs.after = runs.n end         -- (as the watchdog does, M.load not ended)
    scripts.load("hunt6-late", "hunt6_runs.stop()")
    check(runs.after == 2, "a script stopped as it loads: the one before is back")
    scripts.unload "hunt6-late"
    rawset(_G, "hunt6_runs", nil)
  end

  -- .ini performances: said only of those that were not converted
  do
    local datafile, fault, lfs = require "datafile", require "fault", require "lfs"
    local perf = require "perffile"
    local dir = perf.Dir
    perf.Dir = "SD:/test-ini6"
    for b, both in ipairs { true, false } do
      local bank = ("%s/%03d_Old"):format(perf.Dir, b + 1)
      lfs.mkdirs(bank)
      datafile.write(bank .. "/000001_Pad.ini", "Volume1=100\n")
      if both then datafile.write(bank .. "/000001_Pad.lua", "return { tg = {} }\n") end
      local n = fault.problem_count
      perf.list_performances(perf.list_banks(), b + 1)
      check((fault.problem_count - n) == (both and 0 or 1), both and "converted: not said" or "an .ini not converted: said")
      os.remove(bank .. "/000001_Pad.ini") os.remove(bank .. "/000001_Pad.lua") os.remove(bank)
    end
    os.remove(perf.Dir)
    perf.Dir = dir
  end
  -- the file of what plays is known by what is in it: one that is another now is not written over
  do
    local datafile, lfs = require "datafile", require "lfs"
    local cp, from = performance.capture(), performance.where()
    local menu = require "menu"
    local done
    local function idle() pump.settle(pass) end
    local function save() done = nil performance.save_as(false, function(ok) done = ok or false end) idle() end
    local function changed(...) for _, path in ipairs { ... } do hooks.run("file.changed", path, "write") end wait(performance.ListWaitMs + 100) idle() end
    performance.save_new "Hunt A" idle()
    local a = performance.where()
    performance.save_new "Hunt B" idle()
    local b = performance.where()
    if a.path ~= from.path and a.path ~= b.path then      -- (a card with performance banks)
      local dir = a.path:match("^(.*)/")
      local function text(path) return datafile.read(path) end
      local own_b = text(b.path)
      -- sent while another plays, then the load undone
      performance.select(a.id) idle()
      performance.select(b.id) idle()
      datafile.write(a.path, text(a.path) .. "-- sent\n")
      changed(a.path)
      performance.apply_table(cp, a) idle()
      save()
      check(done == false and text(a.path):find("-- sent", 1, true) ~= nil, "sent while another played, undone, saved: not written over")
      -- the two change their numbers: B plays, and goes where its file went
      performance.select(b.id) idle()
      local na, nb = a.path:match("(%d+)_[^/]*$"), b.path:match("(%d+)_[^/]*$")
      local a2, b2 = dir .. "/" .. nb .. "_Hunt A.lua", dir .. "/" .. na .. "_Hunt B.lua"
      os.rename(a.path, a2) os.rename(b.path, b2)
      changed(a2, b2)
      save()
      check(done == true and text(a2):find("-- sent", 1, true) ~= nil and not lfs.attributes(b.path), "numbers changed: the other is not written over")
      check(performance.current() == a.id and performance.name() == "Hunt B", "numbers changed: B is where it went")
      -- another in its place
      os.remove(b2)
      local c = dir .. "/" .. na .. "_Hunt C.lua"
      datafile.write(c, own_b .. "-- C\n")
      changed(c)
      save()
      check(done == false and text(c):find("-- C", 1, true) ~= nil, "another in its place: not written over")
      os.remove(c)
      -- renamed after it was left, then undone
      os.rename(a2, a.path)
      changed(a.path)
      performance.select(a.id) idle()
      local at = performance.where()
      performance.select(1) idle()
      local renamed = dir .. "/" .. na .. "_Hunt D.lua"
      os.rename(a.path, renamed)
      changed(renamed)
      performance.apply_table(cp, at) idle()
      save()
      check(done == true and not lfs.attributes(a.path), "renamed since, undone, saved: to the new name")
      -- what the editor sent plays: Overwrite names the file that goes
      performance.select(a.id) idle()
      local sent = performance.capture()
      sent.name = "Warm Pad"
      performance.apply_table(sent) idle()
      menu.go("/Performance/Save/Overwrite")
      check(table.concat({ menu.shown_text() }, "|"):find("Warm", 1, true) == nil, "sent: Overwrite names the file")
      menu.event "home"
      performance.delete(a.id) idle()
    end
    performance.apply_table(cp, from) idle()
  end

  check(require("perffile").check("name", ("x"):rep(40)) == ("x"):rep(40), "a name as long as SysEx takes: kept")

  -- a synth's voices sent twice; the venue EQ before a full reset
  do
    local datafile, lfs, ownvoices = require "datafile", require "lfs", require "ownvoices"
    local dir = ownvoices.Dir
    ownvoices.Dir = "SD:/test-voices"
    lfs.mkdirs(ownvoices.Dir)
    local path = ownvoices.Dir .. "/x.lua"
    local bank = ownvoices.open "x"
    for n = 1, 2 do
      datafile.write(path, ('return { { name = "Sent %d" } }'):format(n))
      hooks.run("file.changed", path, "write")
    end
    check(bank.voices[1] and bank.voices[1].name == "Sent 2", "voices sent twice: the second")
    os.remove(path) os.remove(ownvoices.Dir)
    ownvoices.Dir = dir

    local venue, card = require "venue", require "card"
    local file, p = venue.File, venue.params[1]
    local was = venue.get(p.name)
    venue.File = "SD:/test-venue6.lua"
    venue.set(p.name, p.max)
    card.reset_asked()
    check(lfs.attributes(venue.File) ~= nil, "a full reset: the venue EQ is written first")
    os.remove(venue.File)
    venue.File = file
    venue.set(p.name, was)
    venue.finish()
  end

  -- a load by MIDI that ends in an error: undo is there again
  do
    local S, menu = require "synth", require "menu"
    local set_all = S.set_all
    S.set_all = function() error("made up") end
    performance.select(performance.current(), nil, nil, nil)
    pcall(pump.settle, pass)
    S.set_all = set_all
    pump.settle(pass)
    performance.select(performance.current())
    pump.settle(pass)
    local _, why = menu.undo()
    check(not tostring(why):find("loading", 1, true), "a load that ended in an error: undo works")
    pump.settle(pass)
    menu.undo_clear()
  end

  -- a bank that is not there, then one that is: a program change is heard again
  do
    local config = require "config"
    local was, bank = config.get "performance.select_channel", performance.bank()
    config.set("performance.select_channel", 16)
    local midi = require "midi"
    midi.input("test", 0xBF, 0, 0) midi.input("test", 0xBF, 32, 100)
    pump.settle(pass)
    check(performance.state.refused_bank == 101, "a bank that is not there: refused")
    performance.select(1, nil, nil, bank)
    pump.settle(pass)
    check(performance.state.refused_bank == nil, "another chosen since: forgotten")
    config.set("performance.select_channel", was)
  end

  -- after a lost MIDI clock: its tempo till another is asked for
  do
    local tempo, menu = require "tempo", require "menu"
    local clock, was, own = tempo.default, tempo.default.set, tempo.saved()
    clock.lost = 97
    tempo.apply(0)                      -- (a performance with none of its own)
    check(tempo.bpm() == 97, "a lost clock: a performance with no tempo leaves it")
    menu.go("/MIDI/Tempo")
    menu.event "up"
    check(tempo.bpm() == 98, "a lost clock: the menu steps on from there")
    clock.lost = 97
    tempo.apply(90)
    check(tempo.bpm() == 90, "a lost clock: a performance's own")
    clock:set_bpm(was)
    tempo.apply(own)
    menu.event "home"
    menu.undo_clear()
  end

  -- as-left.lua with a key that is no name: the rest is kept, and it goes on being written
  do
    local asleft, datafile = require "asleft", require "datafile"
    local file = asleft.File
    asleft.File = "SD:/test-asleft6.lua"
    datafile.write(asleft.File, "return { left = { [1] = 2 }, instead_of = {} }")
    check(pcall(asleft.start), "as-left.lua with a number for a name: no error")
    os.remove(asleft.File)
    asleft.File = file
    asleft.start()
  end

  -- the menus' review of 31 December
  do
    local display, menu, ui, synth = require "display", require "menu", require "ui", require "synth"
    local function lines() return table.concat({ menu.shown_text() }, "|") end
    local function names(m)
      local all = " "
      for _, it in ipairs(m) do all = all .. it.name .. " " end
      return all
    end
    local tone = menu.menus.tone or {}
    if require("native").md_tg_count() <= 8 then check(tone[1] and tone[1].name == "TG1", "Tone with few TGs: them, not one group of them") end
    if require("native").md_tg_count() > 1 then
      check(menu.go("/Tone/TG1-8/TG1/Volume"), "... and the way through the group still goes there")
    end
    -- a name: a press goes back
    if menu.go("/TG1/Edit Voice/Name") then
      menu.event("select")
      check(select(2, menu.current()) == false, "Name: a press goes back")
    end
    -- Undo says what is next, not what it has undone
    menu.undo_clear()
    local was = synth.get(1, "cutoff")
    menu.go("/TG1/Cutoff")
    menu.event(was > 50 and "down" or "up")
    menu.event("home")
    menu.go("/Undo")
    menu.dismiss()
    check(synth.get(1, "cutoff") == was and not lines():find("Cutoff", 1, true), "Undo: done, and no longer named: " .. lines())
    -- the algorithms there are
    if menu.go("/TG1/Edit Voice/Algorithm") then
      local r = menu.value()
      check(r and r.p.max == 32, "Algorithm: the DX7's 32 with no script's: " .. tostring(r and r.p.max))
    end
    -- no dashboard among a performance's scripts
    local list = {}
    menu.handlers.scripts_fill(list)
    check(not names(list):find(" hdmi", 1, true), "Performance > Scripts: no dashboards")
    check(display.marked("MUTED", "TG2") == "M:TG2", "muted: which TG stays")
    menu.event("home")
  end

  -- the second hunt of 31 December, A
  do
    local fault, keycodes, menu, pckeyboard, ui = require "fault", require "keycodes", require "menu", require "pckeyboard", require "ui"
    local actions, fx, synth = require "actions", require "fx", require "synth"
    local pump = require "tests.pump"
    -- 1: an amount is typed as it is shown
    local keys = require "menukeys"
    check(keys.parse("75%") == 75, "a number typed with its per cent")
    if menu.go("/Effects/Reverb/Level") then
      local p = menu.value().p
      check(p.shown_by == 100 and p.format(0.75) == "75%", "Reverb Level: the text is a hundred times the value")
    end
    -- 5 and 7: goto with an old name, and to an item not shown now
    check(menu.go("/All TGs/Reverb-Send") and menu.go("/All TGs/Delay-Send"), "All TGs: the sends by their old names")
    synth.set(1, "note_filter.every", 1)
    local problems = fault.problem_count
    actions.run("goto:/TG1/Note Limits/Filter Pos")
    check(fault.problem_count == problems and select(3, menu.message_text()) == "No use now", "goto an item not shown now: said, and no problem")
    -- 6: a script comes while an item that has just been hidden is shown
    synth.set(1, "note_filter.every", 3)
    menu.go("/TG1/Note Limits/Which Nth")
    synth.set(1, "note_filter.every", 1)
    scripts.load("hunt6_menu", 'require("hooks").on("menu.build", function() end)')
    check(menu.path():find("Note Limits", 1, true) ~= nil, "a script comes: still in the item's list: " .. menu.path())
    scripts.unload("hunt6_menu")
    -- 4: a list of voices made for one bank, or one TG, is not used on another
    menu.go("/TG1/Voice")
    local list, voice = menu.choices(), synth.get(1, "voice")
    if synth.set and list then
      local bank = synth.get(1, "bank")
      local other = synth.bank_next(bank, true, 1)
      if other ~= bank then
        synth.set(1, "bank", other)
        list.choose(voice == 5 and 6 or 5)
        check(synth.get(1, "voice") == voice, "a list of voices, its bank gone: nothing loaded")
        synth.set(1, "bank", bank)
      end
      if require("native").md_tg_count() > 1 then
        list = menu.choices()
        menu.event("press_up")
        list.choose(voice == 5 and 6 or 5)
        check(synth.get(1, "voice") == voice, "... and its TG gone: neither")
      end
    end
    -- 3: the panel locked: a PC keyboard's keys too, but for notes
    menu.event("home")
    local K, played = keycodes, 0
    local board = pckeyboard.new(function() played = played + 1 end)
    local volume = synth.master_volume()
    if ui.lock() then
      pump.press(board, K.KeypadMinus)
      check(synth.master_volume() == volume, "locked: a PC keyboard leaves the volume")
      pump.press(board, K.Down)
      check(menu.path() == "/" or menu.path():find("^/[^/]*$") ~= nil, "... and the menus")
      pump.press(board, K.letter "Z")
      check(played > 0, "... and plays")
      ui.unlock()
    else check(false, "the panel can be locked here") end
    menu.dismiss()
  end

  -- the second hunt of 31 December, B: a performance and a checkpoint, sent, renamed or renumbered over FTP
  do
    local checkpoint, config, datafile, lfs, synth = require "checkpoint", require "config", require "datafile", require "lfs", require "synth"
    local cp, from = performance.capture(), performance.where()
    local done, why
    local function idle() pump.settle(pass) end
    local function told(ok, err) done, why = ok or false, err end
    local function changed(...) for _, path in ipairs { ... } do hooks.run("file.changed", path, "write") end wait(performance.ListWaitMs + 100) idle() end
    performance.save_new "Hunt D" idle()
    local d = performance.where()
    performance.save_new "Hunt E" idle()
    local e = performance.where()
    if d.path ~= from.path and d.path ~= e.path then
      local dir = d.path:match("^(.*)/")
      -- the file of the one that plays is sent, and its program change comes
      local channel = config.get("performance.select_channel")
      local volume = synth.get(1, "volume")
      local other = volume == 77 and 78 or 77
      synth.set(1, "volume", other)
      performance.save_as(false, told) idle()
      local sent = datafile.read(e.path)
      synth.set(1, "volume", volume)
      performance.save_as(false, told) idle()
      datafile.write(e.path, sent)
      changed(e.path)
      config.set("performance.select_channel", 1)
      performance.program(e.id - 1) idle()
      check(synth.get(1, "volume") == other, "a file sent, then its program change: loaded")
      -- ... but one with changes made here is kept
      synth.set(1, "volume", 50)
      performance.program(e.id - 1) idle()
      check(synth.get(1, "volume") == 50, "its program change, with changes: they are kept")
      config.set("performance.select_channel", channel)
      synth.set(1, "volume", other)

      -- another number and another name at once: the save goes there
      local moved = dir .. "/000127_Hunt Moved.lua"
      os.rename(e.path, moved)
      changed(moved)
      performance.save_as(false, told) idle()
      check(done == true and not lfs.attributes(e.path) and performance.current() == 127, "another number and name: saved there: " .. table.concat({ tostring(done), tostring(why), tostring(performance.current()), tostring(lfs.attributes(e.path, "size")), tostring(performance.where().path) }, ", "))
      os.remove(moved)

      -- two change their numbers while "Delete?" is asked
      datafile.write(e.path, sent)
      changed(e.path)
      local asked = performance.listed_file(d.id)
      local swapped = ("%s/%06d_Hunt E.lua"):format(dir, d.id)
      os.remove(d.path)
      os.rename(e.path, swapped)
      changed(swapped)
      done = nil
      performance.delete(d.id, nil, told, asked) idle()
      check(done == false and lfs.attributes(swapped) ~= nil, "another file has the number by the answer: not deleted")
      os.remove(swapped)
      changed(swapped)
    end
    performance.apply_table(cp, from) idle()

    -- a second start-up file sent: the first that was put aside stays
    local perf = require "perffile"
    local own = datafile.read(perf.DefaultFile)
    local bad = {}
    lfs.each("SD:/", function(name) if name:find("^performance%.lua%.bad") then bad[name] = true end end)
    for i = 1, 2 do
      performance.save_as(true, told) idle()
      datafile.write(perf.DefaultFile, "return { name = 'Sent " .. i .. "' }")
      performance.save_as(true, told) idle()
    end
    local new = {}
    lfs.each("SD:/", function(name) if name:find("^performance%.lua%.bad") and not bad[name] then new[#new + 1] = name end end)
    check(#new == 2, "two start-up files sent: both kept, " .. #new)
    for _, name in ipairs(new) do os.remove("SD:/" .. name) end
    if own then datafile.write(perf.DefaultFile, own) else os.remove(perf.DefaultFile) end
    performance.apply_table(cp, from) idle()

    -- a checkpoint's file sent
    checkpoint.save "hunt6" idle()
    local file = checkpoint.Dir .. "/hunt6.lua"
    local text = datafile.read(file)
    if check(text ~= nil, "a checkpoint written") ~= false and text then
      local volume = synth.master_volume()
      datafile.write(file, (text:gsub("master_volume = %d+", "master_volume = 33")))
      hooks.run("file.changed", file, "write")
      checkpoint.load "hunt6" idle()
      check(synth.master_volume() == 33, "a checkpoint sent: that one is restored")
      synth.set_master_volume(volume)
      os.remove(file)
    end
  end

  -- the personas of 31 December: a default in another case, and the bank that a TG has already
  do
    local menu, S = require "menu", require "synth"
    rawset(_G, "hunt6_fn", function()
      local cfg = performance.script_settings("hunt6case", { { "mode", "choice", "random", choices = { "Up", "Random" } } })
      check(cfg.mode == "Random", "a default in another case is the choice's name: " .. tostring(cfg.mode))
    end)
    scripts.load("hunt6-case", "hunt6_fn()")
    scripts.unload("hunt6-case")
    rawset(_G, "hunt6_fn", nil)

    menu.event "home"
    S.set(1, "bank", 1)
    S.set(1, "voice", 5)
    S.set_voice_name(1, "MY OWN")
    menu.go("/TG1/Bank")
    menu.set_value(1)                   -- (as a turn does on a card with one bank)
    check(S.voice_name(1):find("MY OWN", 1, true) ~= nil, "the bank it has already, chosen: the voice stays: " .. S.voice_name(1))
    menu.event "home"
    -- a performance that MIDI loads is said over the welcome, which ends
    local display = require "display"
    wait(menu.EditQuiet + 100)
    menu.welcome "Hello"
    menu.other_loading(1)
    check(display.welcome_lines() == nil and display.message_text() ~= nil, "a performance by MIDI ends the welcome, and is said")
    menu.welcome(nil)
  end

  -- the second hunt of 31 December, B: voices kept beside those that came by FTP
  do
    local lfs, datafile, synth, voices = require "lfs", require "datafile", require "synth", require "voices"
    local dir = voices.Dir
    local bank, n = synth.keep_voice(1)
    check(bank and n, "a voice kept")
    if bank then
      local path
      lfs.each(dir, function(name) if tonumber(name:match("^%d+")) == bank and name:find("%.syx$") then path = dir .. "/" .. name end end)
      local f = io.open(path, "rb")
      local text = f:read("*a")
      f:close()
      -- another voice in the next place, as a librarian would send it
      local at = 6 + n * 128
      local voice = text:sub(at + 1, at + 118) .. "SENT SINCE"
      local all = text:sub(7, at) .. voice .. text:sub(at + 129, 6 + 4096)
      local sum = 0
      for i = 1, #all do sum = (sum + all:byte(i)) % 128 end
      datafile.write(path, text:sub(1, 6) .. all .. string.char((128 - sum) % 128, 0xF7))
      synth.set_voice_name(1, "ANOTHER")
      local _, place = synth.keep_voice(1)
      check(place == n + 2, "kept after the one that was sent: " .. tostring(place))
      f = io.open(path, "rb")
      check(f:read("*a"):find("SENT SINCE", 1, true) ~= nil, "... which is still there")
      f:close()
      os.remove(path)
    end
    -- (a card with no bank of that number when they were listed)
    local none = { file = {}, dir = {}, data = {}, highest = 1, count = 0, name = {} }
    local ok, why = voices.store(none, 1, 3, voices.get_voice(none, 1, 3, require("ffi").new("uint8_t[?]", voices.VoiceSize)))
    local first = {}
    lfs.each(dir, function(name) if name:match("^0*1_.*%.syx$") then first[#first + 1] = name end end)
    check(#first == 0 or ok == nil and not table.concat(first, " "):find("_user", 1, true), "no other bank 1 beside one that is there: " .. table.concat(first, " ") .. " " .. tostring(why))
    if ok then os.remove(dir .. "/000001_user.syx") end
  end

  -- menu.go
  do
    local menu = require "menu"
    menu.go("/")
    local pressed, event = 0, menu.event
    menu.event = function(what)           -- (a Select that is taken by something else: a question, a message)
      if what ~= "select" then return event(what) end
      pressed = pressed + 1
      if pressed > 50 then error("for ever", 0) end
    end
    local _, went, why = pcall(menu.go, "/TG1/Volume")
    menu.event = event
    check(not went and why ~= nil and pressed <= 50, "menu.go: a press that opens nothing: " .. tostring(went) .. ", " .. tostring(why))
    check(menu.go("/TG1/Volume") == true, "... and after it, it goes there")
    menu.go("/")
  end

  return checks.done()
end

return M
