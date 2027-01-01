-- Test of tempo.lua. Run with the console command "test tempo".
--
-- A tempo on a fake clock: the internal beat and a tempo change (the beat
-- goes on from where it was), tasks on the grid (every, at, after), swing,
-- a task that stops itself, one that fails, owners; the MIDI clock: the
-- tempo measured, the beat between clocks, Start, Stop, Continue and Song
-- Position, "auto" going back to the internal clock when the clock stops,
-- "internal" ignoring it; clock out (24 a beat, Start). The steady tempo: clocks 5 ms early or
-- late, or in steps of 5 ms, at many tempos: near the true one, and hardly ever moved; a real
-- change followed; kept when the clock stops. Each step is
-- checked, and the hash covers what ran when.

local tempo = require "tempo"
local hooks = require "hooks"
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
  local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-6) end

  local now = 0
  local sent = {}
  local t = tempo.new(function() return now end, function(s) sent[#sent + 1] = s end)
  local ran = {}
  local function note(name) return function(beat) ran[#ran + 1] = ("%s@%g"):format(name, beat) end end
  local function step(us) now = us t:run() end
  local function take()
    local r = table.concat(ran, " ")
    ran = {}
    h:add(r)
    return r
  end

  -- tapped: two taps are a tempo, the mean of the last four times between them, and a pause begins again
  do
    local at = 0
    local p = tempo.new(function() return at end, function() end)
    local function taps(...)
      local bpm, n
      for _, ms in ipairs { ... } do at = at + ms * 1000 bpm, n = p:tap() end
      return bpm, n
    end
    local bpm, n = taps(0)
    check(bpm == 120 and n == 1, "the first tap changes nothing")
    local beat = p:beat()
    check(taps(600) == 100, "two taps")
    check(near(p:beat(), beat + 1.2), "the beat goes on from where it was")
    check(taps(500, 480, 520, 500) == 120, "the last four count")
    check(taps(490) == 121, "a whole bpm")
    bpm, n = taps(2500)
    check(bpm == 121 and n == 1, "after a pause: the first again")
    check(taps(1000) == 60, "and a tempo of its own")
    check(taps(1) == 120 and taps(1, 1, 1, 1) == 300, "no more than the range")
    p.lost = 97
    taps(5000)
    check(p:bpm() == 97 and taps(500) == 120, "after a lost clock")
    p:midi(0xF8, at, 0, 0, "a")
    bpm, n = p:tap()
    check(bpm == nil and type(n) == "string" and p.set == 120, "a MIDI clock drives: refused, and why")
  end

  -- early: called so long before, and told how long it still is; nothing is called early while the beat stands
  do
    local at, calls = 0, {}
    local p = tempo.new(function() return at end, function() end)
    local function go(ms) at = ms * 1000 p:run() end
    local function called()
      local r = table.concat(calls, " ")
      calls = {}
      h:add(r)
      return r
    end
    local task = p:every(1, function(beat, delay, more) calls[#calls + 1] = ("%g:%.0f%s"):format(beat, delay, more) end, "x"):early(30)
    p:at(2.5, function(beat, delay) calls[#calls + 1] = ("at %g:%.0f"):format(beat, delay) end):early(30)
    go(0) go(469) go(471) go(480) go(975) go(1225) go(1550)
    check(called() == "0:0x 1:29x 2:25x at 2.5:25 3:0x", "early, each once")
    p.swing = 75
    task:cancel()
    p:every(0.5, function(beat, delay) calls[#calls + 1] = ("%g:%.0f"):format(beat, delay) end):early(30)
    go(1850) go(1975) go(2340) go(2350)
    check(called() == "3.5:25 4:25 4.5:25", "early, and swung")
    p:midi(0xF8, at, 0, 0, "a") p:midi(0xFC, at, 0, 0, "a")         -- (a clock that has stopped)
    go(2480)
    check(called() == "", "the beat stands: nothing early")
  end

  -- internal: 120 bpm, half a second a beat
  check(t:bpm() == 120 and t:source() == "internal", "120 internal")
  check(near(t:beat(), 0), "beat 0 at the start")
  now = 1e6
  check(near(t:beat(), 2), "2 beats in a second")
  t:set_bpm(60)
  now = 2e6
  check(near(t:beat(), 3), "on from beat 2 at 60 bpm")
  check(t:set_bpm(1000) == 300 and t:set_bpm(1) == 20, "kept to 20-300")
  t:set_bpm(120)
  check(near(t:ms(1), 500), "a beat is 500 ms")

  -- tasks on the grid
  now = 0
  t = tempo.new(function() return now end, function(s) sent[#sent + 1] = s end)
  now = 100000                  -- beat 0.2: the next quarter of a beat is 0.25
  local q = t:every(0.25, note("q"))
  t:at(1, note("at"))
  t:after(0.5, note("after"))   -- at 0.7
  step(124000) check(take() == "", "nothing before 0.25")
  step(125000) check(take() == "q@0.25", "q at 0.25: " .. table.concat(ran, " "))
  step(350000) check(take() == "q@0.5 after@0.7", "q 0.5, after 0.7")
  step(500000) check(take() == "q@0.75 at@1", "a pass late: q 0.75, at 1")
  step(500000) check(take() == "q@1", "then q 1, on the next pass")
  -- a pass late by more than a step: the steps missed are dropped
  step(1000000) check(take() == "q@1.25", "q 1.25 late")
  step(1000000) check(take() == "q@2", "then on from 2 (1.5, 1.75 dropped)")
  q:cancel()
  check(#t:list() == 0, "all done or cancelled")

  -- in order, then the grid: a fresh one
  now = 0
  t = tempo.new(function() return now end, function() end)
  t:every(0.5, note("e"))
  t:every(1, note("b"))
  step(0) local r0 = take() check(r0 == "e@0 b@0", "both at 0, in the order made: " .. r0)
  step(250000) check(take() == "e@0.5", "e at 0.5")
  step(500000) check(take() == "e@1 b@1", "e and b at 1")
  t:cancel_all()

  -- swing: 75%, the second of each pair of eighths is a quarter of a beat late
  now = 0
  t = tempo.new(function() return now end, function() end)
  t.swing = 75
  t:every(0.5, note("s"))
  step(0) local r1 = take() check(r1 == "s@0", "s at 0: " .. r1)
  step(250000) check(take() == "", "the offbeat is late")
  step(375000) check(take() == "s@0.5", "the offbeat at 0.75")
  step(500000) check(take() == "s@1", "the downbeat on time")
  t:cancel_all()

  -- stopping, failing, owners
  now = 0
  t = tempo.new(function() return now end, function() end)
  local n = 0
  t:every(1, function() n = n + 1 if n == 2 then return false end end)
  t:every(1, function() error("on purpose") end)
  hooks.current = "someone"
  t:every(1, note("mine"))
  hooks.current = nil
  step(0)
  check(t.errors == 1, "the failing task counted")
  check(#t:list() == 2, "and cancelled")
  step(500000)
  check(n == 2 and #t:list() == 1, "false stops it")
  check(t:release("someone") == 1 and #t:list() == 0, "a script's tasks")
  take()

  -- MIDI clock: 120 bpm is a clock every 20833 us
  now = 0
  t = tempo.new(function() return now end, function() end)
  t.source_set = "auto"
  local period = 60e6 / 120 / 24
  local transport = {}
  hooks.on("tempo.start", function() transport[#transport + 1] = "start" end, "test")
  hooks.on("tempo.stop", function() transport[#transport + 1] = "stop" end, "test")
  hooks.on("tempo.continue", function() transport[#transport + 1] = "continue" end, "test")
  local function clock(k) now = k * period t:midi(0xF8, now) end
  t:midi(0xFE, 0)
  check(t:source() == "internal", "Active Sensing is not a clock")
  t:midi(0xFA, 0)
  check(t:source() == "internal" and t:running(), "Start: running, and no clock yet")
  check(near(t:beat(), 0), "beat 0 before the first clock")
  now = 15000                           -- (a DAW's first clock comes a moment later)
  t:midi(0xF8, now)
  check(t:source() == "midi" and near(t:beat(), 0), "its first clock: MIDI drives, from beat 0")
  t = tempo.new(function() return now end, function() end)
  now, transport = 0, {}
  t:midi(0xFA, 0)
  for k = 0, 24 do clock(k) end
  check(near(t:bpm(), 120, 0.01), ("120 bpm measured: %g"):format(t:bpm()))
  check(near(t:beat(), 1), "24 clocks: a beat")
  now = now + period / 2
  check(near(t:beat(), 1 + 0.5 / 24), "half way to the next clock")
  now = now + period * 3
  check(near(t:beat(), 1 + 1 / 24), "not past the next clock")
  clock(25)
  t:midi(0xFC, now)
  now = now + period * 5
  check(near(t:beat(), 25 / 24) and not t:running(), "Stop holds the beat")
  clock(26) clock(27)
  check(near(t:beat(), 25 / 24), "clocks while stopped do not move it")
  t:midi(0xFB, now)
  clock(28)
  check(near(t:beat(), 26 / 24), "Continue: on from there")
  t:midi(0xFC, now)
  t:midi(0xF2, now, 8, 0)               -- sixteenth 8: beat 2
  t:midi(0xFB, now)
  clock(29)
  check(near(t:beat(), 2), "Song Position: beat 2 at the next clock")
  check(table.concat(transport, " ") == "start stop continue stop continue",
        "the transport hooks: " .. table.concat(transport, " "))
  hooks.off("tempo.start", "test") hooks.off("tempo.stop", "test")
  hooks.off("tempo.continue", "test")

  -- auto: the clock stops; the internal tempo goes on from the same beat, as fast as that was
  t:set_bpm(60)
  now = now + tempo.ClockTimeout * 1000 + 1
  t:run()
  check(t:source() == "internal", "auto: internal after the timeout")
  local b = t:beat()
  check(near(b, 2 + 1 / 24), "where the MIDI beat had got to")
  now = now + 1e6
  check(near(t:beat(), b + 2, 0.01) and near(t:bpm(), 120, 0.1), "on at the clock's tempo from where it was")
  t:set_bpm(60)
  b, now = t:beat(), now + 1e6
  check(near(t:beat(), b + 1) and t:bpm() == 60, "at 60 bpm once that is set")
  -- internal: the clock is ignored
  t.source_set = "internal"
  t:midi(0xF8, now)
  check(t:source() == "internal", "internal ignores the clock")

  -- a DAW that sends its clock to two ports: the first is followed, until it falls silent
  local function fresh()
    now = 1e6
    t = tempo.new(function() return now end, function(s) sent[#sent + 1] = s end)
    t.source_set = "auto"
  end
  fresh()
  local starts = 0
  hooks.on("tempo.start", function() starts = starts + 1 end, "test")
  for k = 0, 48 do
    now = 1e6 + k * period
    t:midi(0xF8, now, nil, nil, "umidi1")
    now = now + 3000
    if k == 4 then t:midi(0xFA, now, nil, nil, "ttyS1") end
    t:midi(0xF8, now, nil, nil, "ttyS1")
  end
  check(near(t:bpm(), 120, 0.01) and starts == 0, ("two devices' clocks: the tempo of one: %g"):format(t:bpm()))
  now = now + tempo.ClockTimeout * 1000
  t:midi(0xFA, now, nil, nil, "ttyS1")
  check(starts == 1, "the first silent: the other is heard")
  hooks.off("tempo.start", "test")

  -- whose clock is followed, and whether it still comes: asked, and told once by the hook
  for _, source in ipairs { "auto", "midi" } do
    fresh()
    t.source_set = source
    local told = {}
    local function took() local r = table.concat(told, "; ") told = {} return r end
    hooks.on("tempo.clock", function(state, device, before)
      told[#told + 1] = ("%s %s %s"):format(state, tostring(device), tostring(before))
    end, "test")
    local function clocks(n, device)
      for _ = 1, n do now = now + period t:run() t:midi(0xF8, now, nil, nil, device) end
    end
    local function state() return ("%s %s"):format(tostring((t:follows())), tostring(select(2, t:follows()))) end
    check(state() == "nil false", source .. ": no clock yet")
    t:midi(0xFA, now, nil, nil, "ttyS1")
    clocks(48, "ttyS1")
    check(state() == "ttyS1 true" and took() == "coming ttyS1 nil", source .. ": a clock comes, told once")
    now = now + tempo.ClockTimeout * 1000 - 1000
    t:run()
    check(state() == "ttyS1 true" and took() == "", source .. ": a clock late, not lost")
    now = now + 2000
    t:run() t:run()
    local lost = took()
    check(state() == "ttyS1 false" and lost == "lost ttyS1 nil", source .. ": lost, told once: " .. lost)
    check(t:running() and t:moving() == (source == "auto"), source .. ": ... still running, by its last word")
    check(t:source() == (source == "auto" and "internal" or "midi"), source .. ": ... what drives then")
    now = now + 3e6
    t:run()
    check(select(3, t:follows()) >= 3500, source .. ": ... for how long")
    clocks(2, "ttyS1")
    check(state() == "ttyS1 true" and took() == "coming ttyS1 nil", source .. ": back")
    clocks(3, "udp")
    now = now + tempo.ClockTimeout * 1000 + 1
    t:midi(0xF8, now, nil, nil, "udp")
    local other = took()
    check(state() == "udp true" and other == "coming udp ttyS1", source .. ": another device takes over: " .. other)
    t.source_set = "internal"
    t:run()
    check(state() == "nil false" and took() == "lost udp nil", source .. ": set to internal")
    hooks.off("tempo.clock", "test")
  end
  -- (no garbage for a clock that is followed)
  fresh()
  local kb = require("tests.pump").garbage(function()
    for _ = 1, 2000 do now = now + period t:midi(0xF8, now, nil, nil, "ttyS1") t:run() t:follows() end
  end)
  check(kb < 4, "no garbage for each clock")
  if kb >= 4 then log(("%.1f KB for 2000 clocks"):format(kb)) end

  -- a keyboard's Play and Stop buttons, with no clock: on the internal beat, with no gap in it
  fresh()
  sent = {}
  t.out = "test"
  local hits = {}
  t:every(0.25, function() hits[#hits + 1] = math.floor((now - 2e6) / 1000 + 0.5) end)
  while now < 2e6 do step(now + 1000) end
  hits, sent = {}, {}
  now = now + 60000                     -- (between two steps)
  t:midi(0xFA, now, nil, nil, "umidi1")
  while now < 2.7e6 do step(now + 1000) end
  local after_start = table.concat(hits, " ")
  check(after_start == "61 185 310 435 560 685", "Start with no clock: from beat 0 at once: " .. after_start)
  local only_clocks = true
  for _, s in ipairs(sent) do only_clocks = only_clocks and s == 0xF8 end
  check(only_clocks and #sent >= 30, "... and the clock out goes on, no Start in it")
  hits = {}
  t:midi(0xFC, now, nil, nil, "umidi1")
  while now < 3.2e6 do step(now + 1000) end
  check(#hits == 4 and not t:running() and t:source() == "internal", "Stop with no clock: the beat goes on")
  t:midi(0xF2, now, 16, 0, "umidi1")
  now = now + 2e6
  t:midi(0xFB, now, nil, nil, "umidi1")
  check(near(t:beat(), 4) and t:running(), "Continue: from the Song Position before it")
  now = now + 20000
  t:midi(0xF8, now, nil, nil, "umidi1")
  check(near(t:beat(), 4) and t:source() == "midi", "... and a clock then: at that position")

  -- whether the beat moves: with clocks and no Start too (we were switched on after the DAW)
  fresh()
  check(t:moving(), "moving: internal")
  for _ = 1, 10 do now = now + period t:midi(0xF8, now, nil, nil, "umidi1") end
  check(t:moving() and not t:running(), "moving: a clock with no Start")
  t:midi(0xFC, now, nil, nil, "umidi1")
  check(not t:moving(), "moving: not once stopped")
  t.source_set = "midi"
  t:midi(0xFB, now, nil, nil, "umidi1")
  t:midi(0xF8, now, nil, nil, "umidi1")
  local moved = t:moving()
  now = now + 1e6
  t:run()
  check(moved and not t:moving(), "moving: not when the clock has vanished with no Stop")

  -- clock out: 24 a beat, Start first
  now = 0
  sent = {}
  t = tempo.new(function() return now end, function(s) sent[#sent + 1] = s end)
  t.out = "test"
  t:control("start")
  for us = 0, 500000, 1000 do step(us) end
  local clocks = 0
  for _, s in ipairs(sent) do if s == 0xF8 then clocks = clocks + 1 end end
  check(sent[1] == 0xFA and sent[2] == 0xF8, "Start, then the first clock")
  check(clocks == 25, ("a beat and its end: 25 clocks (%d)"):format(clocks))
  t:control("stop")
  check(sent[#sent] == 0xFC and not t:running(), "Stop sent")

  -- the steady tempo, with clocks that are early and late
  local seed = 1
  local function random() seed = (seed * 16807) % 2147483647 return seed / 2147483647 end
  local kinds = {
    { "+-2.5 ms", function(us) return us + (random() - 0.5) * 5000 end },
    { "+-5 ms", function(us) return us + (random() - 0.5) * 10000 end },
    { "in steps of 5 ms", function(us) return math.floor(us / 5000) * 5000 end },
  }
  -- clocks for secs at bpm (a number, or a function of the time), from us on: when each was, the moves
  -- of the steady tempo after 6 s and how far it was from the true one then
  local function clocks_for(tt, us, secs, bpm, jitter)
    local to, last, moves, worst = us + secs * 1e6, nil, 0, 0
    local from = us + 6e6
    while us < to do
      us = us + 60e6 / (bpm * 24)
      now = jitter(us)
      tt:midi(0xF8, now)
      if us > from then
        if last and tt:steady() ~= last then moves = moves + 1 end
        last = tt:steady()
        worst = math.max(worst, math.abs(last / bpm - 1))
      end
    end
    return us, moves, worst
  end
  for _, k in ipairs(kinds) do
    for _, bpm in ipairs { 40, 97, 120, 174, 240 } do
      now = 0
      local tt = tempo.new(function() return now end, function() end)
      tt.source_set = "auto"
      local us, moves, worst = clocks_for(tt, 1e6, 40, bpm, k[2])
      check(moves == 0 and worst < 0.003, ("steady: %s at %d"):format(k[1], bpm))
      us, moves, worst = clocks_for(tt, us, 12, bpm * 1.05, k[2])
      check(worst < 0.003, ("steady: %s from %d, 5%% up"):format(k[1], bpm))
      us, moves, worst = clocks_for(tt, us, 14, bpm * 1.05 * 1.008, k[2])
      check(worst < 0.0055, ("steady: %s, less than 1%% up"):format(k[1]))
      local held = tt:steady()
      us = us + 0.4e6                   -- (a pause: no slower tempo)
      local moved = false
      for _ = 1, 24 do
        us = us + 60e6 / (held * 24)
        now = us
        tt:midi(0xF8, us)
        if math.abs(tt:steady() / held - 1) > 0.01 then moved = true end
      end
      check(not moved, "steady: a pause of the clock is no tempo")
      held = tt:steady()
      now = us + 2e6
      tt:run()
      check(tt:source() == "internal" and tt:steady() == held, "steady: kept as the clock stops")
      tt:set_bpm(100)
      check(tt:steady() == 100, "steady: the internal tempo set")
    end
  end

  -- another setting changed: the performance's tempo stays
  local config = require "config"
  local set, swing = tempo.default.set, config.get("tempo.swing")
  tempo.apply(90)
  config.set("tempo.swing", swing == 60 and 55 or 60)
  check(tempo.default.set == 90 and tempo.saved() == 90, "a change of swing keeps the performance's tempo")
  config.set("tempo.swing", swing)
  tempo.set_bpm(set)

  -- the time signature: a bar's length, the next bar line, and which one a performance saves
  local was = tempo.time_signature()
  for _, x in ipairs { { "3/4", 3 }, { "6/8", 3 }, { "7/8", 3.5 }, { "4/4", 4 } } do
    check(tempo.set_time_signature(x[1]) and tempo.bar() == x[2] and tempo.time_signature() == x[1], "signature: " .. x[1])
  end
  check(tempo.set_time_signature("4/5") == nil and tempo.set_time_signature(3) == nil and tempo.bar() == 4, "signature: none such")
  tempo.set_time_signature("3/4")
  local line, beat = tempo.next(), tempo.beat()
  check(line % 3 == 0 and line - beat > -0.01 and line - beat <= 3, "signature: the next bar line")
  check(tempo.saved_signature() == "3/4", "signature: saved")
  tempo.apply_signature("settings")
  check(tempo.bar() == 4 and tempo.saved_signature() == "settings", "signature: as the settings")
  tempo.apply_signature("6/8")
  config.set("tempo.swing", swing == 60 and 55 or 60)
  check(tempo.time_signature() == "6/8", "signature: a change of swing keeps the performance's")
  config.set("tempo.swing", swing)
  tempo.apply_signature("settings")     -- (a performance's own stays: hunt6)
  config.set("tempo.time_signature", "5/4")
  check(tempo.bar() == 5, "signature: the settings changed")
  config.set("tempo.time_signature", nil)
  tempo.set_time_signature(was)

  log(("hash %s"):format(h:hex()))
  return failed == 0
end

return M
