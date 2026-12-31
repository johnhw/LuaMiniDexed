-- Test of sequence.lua. Run with the console command "test sequence".
--
-- On a clock of its own (tempo.new) and with midi.play caught: what is struck and ended, and at which beat: the look-ahead,
-- the bar, mute, transpose, what is changed, added and removed as it plays, loops, one that replaces another, the transport
-- (Stop, Continue, Start, Song Position, a tempo that changes, a clock that is lost), a panic, the script that goes; a file.
-- Then with the synth itself: when the engine began each note, with the main loop held up, against tempo.at's;
-- a player on the same key, a performance load, the cost of a pass and its garbage. After each, no note may be down.

local ffi = require "ffi"
local config = require "config"
local events = require "events"
local hooks = require "hooks"
local midi = require "midi"
local native = require "native"
local performance = require "performance"
local sched = require "sched"
local sequence = require "sequence"
local synth = require "synth"
local tempo = require "tempo"

local M = {}

local function clock_us() return tonumber(native.md_clock_us()) end

function M.run(log)
  local check = require("tests.check").new(log)

  ---------------------------------------------------------------------------
  -- 1. On a clock of its own

  local now, T, caught = 0, nil, {}
  local real_play, real_tempo = midi.play, sequence.Tempo
  local function fresh(bpm)
    now, caught = 1e6, {}
    T = tempo.new(function() return now end, function() end)
    T:set_bpm(bpm or 120)
    T:anchor(now, 0)
    sequence.Tempo = T
  end
  midi.play = function(status, d1, d2, delay)
    caught[#caught + 1] = { at = now + (delay or 0) * 1000, status = status, d1 = d1, d2 = d2 or 0, beat = T:beat(), early = delay or 0 }
  end
  -- Runs to a beat, a pass every ms (default 5); each(), if given, before every pass
  local function to(beat, ms, each)
    local guard = 0
    while T:beat() < beat - 1e-9 and guard < 100000 do
      now, guard = now + (ms or 5) * 1000, guard + 1
      if each then each() end
      T:run()
      sequence.run()
    end
  end
  -- What was caught, as the engine plays it (a key's end never before its start that waits): "60:0-1 64:1-2", the
  -- beats from beat 0 at the tempo set; other messages as "b0.7.100@2". Left on: "60:3-"
  -- (to a twentieth of a beat; exact: to a thousandth)
  local function heard(channel_too, exact)
    local grid = exact and 1000 or 20
    local per = 60e6 / T:bpm()
    local list, open = {}, {}
    local function beat(us) return ("%g"):format(math.floor((us - 1e6) / per * grid + 0.5) / grid) end
    for _, e in ipairs(caught) do
      local kind, key = bit.band(e.status, 0xF0), bit.band(e.status, 15) * 128 + e.d1
      if kind == 0x90 or kind == 0x80 then
        local before = open[key]
        if before then
          before.stop = math.max(e.at, before.at)
          open[key] = nil
        end
        if kind == 0x90 then
          local x = { at = e.at, name = (channel_too and bit.band(e.status, 15) + 1 .. "/" or "") .. e.d1 }
          open[key], list[#list + 1] = x, x
        end
      else
        list[#list + 1] = { at = e.at, other = ("%02x.%d.%d"):format(e.status, e.d1, e.d2) }
      end
    end
    for i, x in ipairs(list) do x.i = i end
    table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.i < b.i end)
    local out = {}
    for _, x in ipairs(list) do
      out[#out + 1] = x.other and x.other .. "@" .. beat(x.at) or x.name .. ":" .. beat(x.at) .. "-" .. (x.stop and beat(x.stop) or "")
    end
    caught = {}
    return table.concat(out, " ")
  end
  local function notes(seq, ...)                -- notes a beat apart, a beat long
    for i, note in ipairs { ... } do seq:add(i - 1, "note", 1, note) end
    return seq
  end

  -- on the bar, handed over early, exact at any pass
  fresh()
  to(1.3)
  local s = notes(sequence.new(), 60, 62, 64)
  check("play", s:play { at = "bar" }, true)
  check("waits", s:state(), "waiting")
  to(3.9)
  check("nothing before the look-ahead", #caught, 0)
  to(4.5, 17)
  check("handed over early", caught[1] ~= nil and caught[1].early > 10 and caught[1].early <= 30, true)
  check("playing", s:state() .. " " .. math.floor(s:beat() * 10) / 10, "playing 0.5")
  to(8, 17)
  check("on the bar", heard(false, true), "60:4-5 62:5-6 64:6-7")
  check("ended by itself", s:state(), "stopped")
  check("no tick hook left", hooks.lists.tick == nil or not table.concat(hooks.list().tick, " "):find("sequence", 1, true), true)
  fresh()
  s = notes(sequence.new { bar = 3 }, 60)
  to(1)
  s:play { at = "bar" }
  to(4.5)
  check("a bar of three", heard(), "60:3-4")
  s:play { at = "beat" }
  to(6.5)
  check("the next beat", heard(), "60:5-6")
  s:play()
  to(8)
  check("at once", heard(), "60:6.5-7.5")
  s:play { at = 10 }
  to(11.5)
  check("at a beat", heard(), "60:10-11")
  notes(s, 60, 61, 62, 63)
  s:clear() notes(s, 60, 61, 62, 63)
  s:play { at = 12, from = 2 }
  to(17)
  check("from its beat 2", heard(), "62:14-15 63:15-16")
  for _, bad in ipairs { { at = "later" }, { at = 0 / 0 }, { from = -1 }, { to = 5 }, { replace = {} } } do
    local ok, why = s:play(bad)
    check("play: refused", ok == nil and type(why), "string")
  end

  -- a loop, its notes cut at its end; the length; the same key again
  fresh()
  s = sequence.new()
  s:add(0, "note", 1, 60, 100, 2) s:add(3.5, "note", 1, 67, 100, 2) s:add(1, "note", 1, 60, 100, 0.5)
  s:play { loop = true }
  to(8.2)
  s:stop()
  check("a loop", heard(), "60:0-1 60:1-1.5 67:3.5-4 60:4-5 60:5-5.5 67:7.5-8 60:8-8.2")
  s.length = 2
  s:play { at = "bar", loop = true }
  to(15)
  s:stop()
  check("a loop of two beats", heard(), "60:12-13 60:13-13.5 60:14-15 60:15-15")

  -- mute and transpose, of a part and of all; under a held note
  fresh()
  s = sequence.new()
  for i = 0, 7 do s:add(i, "note", 1, 60, 100, 0.5) s:add(i, "note", 2, 40, 100, 0.75) end
  s:play {}
  to(1.2)
  s:mute(1)
  to(2.2)
  s:mute(1, false) s:transpose(5)
  to(3.2)
  s:transpose(-1, 2)
  to(4.2)
  s:transpose(nil, 2) s:mute()
  to(5.2)
  s:mute(nil, false) s:transpose(0)
  to(6)
  s:stop()
  check("mute and transpose", heard(true), "1/60:0-0.5 2/40:0-0.75 1/60:1-1.2 2/40:1-1.75 2/40:2-2.75 1/65:3-3.5 2/45:3-3.75 1/65:4-4.2 2/39:4-4.2 "
        .. "1/60:6-6 2/40:6-6")
  s = sequence.new()
  s:add(0, "note", 1, 120, 100, 3)
  s:play {}
  to(7) s:transpose(10) to(9.5)
  check("transposed under a held note", heard(), "120:6-9")
  s:play {}
  to(10.5)
  check("transposed off the keyboard", heard(), "")

  -- what is to come changed as it plays
  fresh()
  s = notes(sequence.new(), 60, 61, 62, 63, 64, 65, 66, 67)
  s:play {}
  to(1.5)
  for e in s:between(3, 5) do e.velocity, e.note, e.length = e.velocity * 0.5, e.note + 12, 0.25 end
  check("add", type(s:add(5.5, "note", 1, 90, 100, 0.25)), "table")
  local gone
  for e in s:between(6, 7) do gone = e end
  check("remove", s:remove(gone), true)
  check("remove: twice", (s:remove(gone)), nil)
  for e in s:between(7, 8) do s:move(e, 2.5) end
  to(3.5)
  local changed
  for _, e in ipairs(caught) do if e.status == 0x90 and e.d1 == 75 then changed = e.d2 end end
  check("changed: velocity", changed, 50)
  s:clear(5.2, 5.4)
  to(9)
  check("changed", heard(), "60:0-1 61:1-2 62:2-3 67:2.5-3.5 75:3-3.25 76:4-4.25 65:5-6 90:5.5-5.75")
  s:clear()
  check("cleared", s:between(0, math.huge)(), nil)
  for _, bad in ipairs { { -1, "note", 1, 60 }, { 0, "note", 17, 60 }, { 0, "note", 1, 128 }, { 0, "note", 1 }, { 0, "tone", 1 }, { 0, "cc", 1, 7 },
                         { 0, "bend", 1, 9000 }, { 0, "sysex", "x" }, { "x", "note", 1, 60 }, { 0, "note", 1, 60, 0 / 0 } } do
    local ok, why = s:add(unpack(bad, 1, 5))
    check("add: refused", ok == nil and type(why), "string")
  end
  -- many, in any order: in order, and none lost
  local r, sum = require("rng").new(5), 0
  for _ = 1, 3000 do local b = r(0, 4000) / 8 sum = sum + b s:add(b, "note", 1, 60) end
  local last, n, got = -1, 0, 0
  for e in s:between(0, 1000) do if e.beat < last then last = 1e9 end last = math.max(last, e.beat) n, got = n + 1, got + e.beat end
  check("in order", last <= 500 and n == 3000 and got == sum, true)

  -- a function: the next bar written as this one plays
  fresh()
  s = sequence.new()
  local function bar(b, seq)
    seq:clear(0, b)
    for i = 0, 1 do seq:add(b + i * 2, "note", 1, 60 + b + i) end
    if b < 8 then seq:add(b + 3, function() bar(b + 4, seq) end) end
  end
  bar(0, s)
  s:play {}
  to(13)
  check("a bar at a time", heard(), "60:0-1 61:2-3 64:4-5 65:6-7 68:8-9 69:10-11")
  -- ... one that stops it, and plays it again
  s = notes(sequence.new(), 60, 61)
  s:add(1, function(_, seq) seq:stop() end)
  s:play {}
  to(16)
  check("stopped from inside", heard() .. s:state(), "60:13-14 61:14-14stopped")

  -- a twin: the same events, by itself
  fresh()
  s = notes(sequence.new(), 60, 61)
  s:play { loop = true }
  to(1.2)
  local other = s:twin()
  other:transpose(12)
  other:play { at = "bar", replace = s }
  s:add(2, "note", 1, 65)
  to(8)
  check("a twin", heard(), "60:0-1 61:1-2 65:2-3 72:4-5 73:5-6 77:6-7")
  check("a twin: the first has ended", s:state() .. other:state(), "stoppedstopped")

  -- to the hooks, as if it came in; to a device
  fresh()
  s = notes(sequence.new(), 60)
  s:add(0.5, "sysex", "\240\125\1\247")
  local came, sent = {}, {}
  hooks.on("midi.note_on", function(ch, note, vel, msg) came[#came + 1] = ("%s %d %d"):format(tostring(msg.device), ch, note) return false end,
           { name = "t_seq", order = -1000 })
  s:play { to = "hooks" }
  to(2)
  hooks.off("midi.note_on", "t_seq")
  check("to the hooks", table.concat(came, ",") .. #caught, "sequence 1 600")
  local real_send = midi.send
  midi.send = function(device, data, length)
    local bytes = {}
    for k = 0, length - 1 do bytes[#bytes + 1] = ("%02X"):format(data[k]) end
    sent[#sent + 1] = device .. " " .. table.concat(bytes) .. (T:beat() - 2 < -0.01 and " early" or "")
  end
  s:play { at = "beat", to = "ttyS1" }
  to(3.5)
  midi.send = real_send
  check("to a device", table.concat(sent, ","), "ttyS1 903C64,ttyS1 F07D01F7,ttyS1 803C00")

  -- what is no note: a program change and a volume ahead of their note, the pedal and the bend on time, and at rest after
  fresh()
  s = sequence.new()
  s:add(1, "program", 1, 5) s:add(1, "cc", 1, 7, 90) s:add(1, "note", 1, 60) s:add(1, "cc", 1, 64, 127) s:add(1, "bend", 1, 100)
  s:add(1.5, "cc", 1, 1, 30) s:add(1.6, "aftertouch", 1, 20) s:add(1.7, "poly_aftertouch", 1, 60, 21)
  s:play {}
  to(0.99)
  check("ahead of the note", #caught >= 3 and caught[1].status == 0xC0 and caught[2].status == 0xB0 and caught[3].status == 0x90, true)
  to(2.5)
  check("the others", heard(), "c0.5.0@0.95 b0.7.90@0.95 60:1-2 b0.64.127@1 e0.100.64@1 b0.1.30@1.5 d0.20.0@1.6 a0.60.21@1.7 e0.0.64@2 b0.64.0@2")

  -- one in the place of another, at the bar: that one goes on till then
  fresh()
  local a = sequence.new()
  for i = 0, 7 do a:add(i / 2, "note", 1, 60, 100, 1) end
  a:play { loop = true }
  to(2.2)
  local b = notes(sequence.new(), 60, 62)
  b:play { at = "bar", replace = a }
  to(3)
  check("both", a:state() .. " " .. b:state(), "playing waiting")
  to(7)
  check("replaced", heard(), "60:0-0.5 60:0.5-1 60:1-1.5 60:1.5-2 60:2-2.5 60:2.5-3 60:3-3.5 60:3.5-4 60:4-5 62:5-6")
  check("... and stopped", a:state(), "stopped")
  a:play { loop = true, at = "bar" }
  to(8.7)
  b:play { at = "bar", replace = a }
  b:stop()                              -- (thought better of it)
  to(12.6)
  check("taken back: the other goes on", a:state(), "playing")
  a:stop() heard()

  -- the transport, on a MIDI clock at 120
  local period = 60e6 / 120 / 24
  local next_clock, clocking
  local function follow(source)
    fresh()
    T.source_set = source or "midi"
    next_clock, clocking = now + period, true
    T:midi(0xFA, now, nil, nil, "ttyS1") T:midi(0xF8, now, nil, nil, "ttyS1")
  end
  local function clock()
    while next_clock <= now do
      if clocking then T:midi(0xF8, next_clock, nil, nil, "ttyS1") end
      next_clock = next_clock + period
    end
  end
  local function wait(ms) for _ = 1, ms / 5 do now = now + 5000 clock() T:run() sequence.run() end end
  local function down()                 -- the keys left down
    local held, list = {}, {}
    for _, e in ipairs(caught) do
      local kind = bit.band(e.status, 0xF0)
      if kind == 0x90 then held[e.d1] = true elseif kind == 0x80 then held[e.d1] = nil end
    end
    for k in pairs(held) do list[#list + 1] = k end
    table.sort(list)
    return table.concat(list, " ")
  end
  local function struck()               -- the notes struck since, and forgets them
    local list = {}
    for _, e in ipairs(caught) do if bit.band(e.status, 0xF0) == 0x90 then list[#list + 1] = e.d1 end end
    caught = {}
    return table.concat(list, " ")
  end
  -- "auto", and a sequencer whose clock goes with its Stop: what it held stays so, till a Continue; one begun since plays
  follow("auto")
  s = notes(sequence.new(), 60, 61, 62, 63)
  s:play { at = "bar", loop = true }
  to(1.5, 5, clock)
  T:midi(0xFC, now, nil, nil, "ttyS1")
  clocking = false
  struck()
  wait(2300)
  check("Stop, its clock gone: silent", T:moving() and struck() .. down(), "")
  local late = notes(sequence.new(), 70, 71, 72, 73)
  late:play { at = "beat" }
  wait(700)
  check("... one begun since plays", struck():match("^%d+"), "70")
  late:stop()
  struck()
  T:midi(0xFB, now, nil, nil, "ttyS1")
  wait(15)                              -- (the first clock comes a few passes after)
  next_clock, clocking = now, true
  wait(700)
  check("... Continue: from where it stood", struck():match("^%d+"), "62")
  s:stop()

  -- a loop whose length changes between the two readers of its end: they stay together
  fresh()
  s = notes(sequence.new(), 60, 61, 62, 63)
  s.length = 4
  s:play { at = "bar", loop = true }
  to(3.97, 1)
  s.length = 3
  to(4.5, 1)
  check("a length changed at the end of a round: one start", s.now.start, s.ahead.start)
  s:stop()
  check("a beat too far", (s:add(2e6, "note", 1, 60, 100, 1)), nil)

  for _, loop in ipairs { false, true } do
    local name = loop and "looped: " or ""
    follow()
    s = notes(sequence.new(), 60, 61, 62, 63)
    s:play { at = "bar", loop = loop }
    to(1.5, 5, clock)
    check(name .. "it plays", down(), "61")
    T:midi(0xFC, now, nil, nil, "ttyS1")
    wait(300)
    check(name .. "Stop: silent", down() .. "," .. struck(), ",60 61")
    T:midi(0xFB, now, nil, nil, "ttyS1")
    to(2.5, 5, clock)
    check(name .. "Continue: from there", down() .. "," .. struck(), "62,62")
    T:midi(0xFA, now, nil, nil, "ttyS1")
    to(0.5, 5, clock)
    check(name .. "Start: from its top", down() .. "," .. struck(), "60,60")
    T:midi(0xFC, now, nil, nil, "ttyS1")
    T:midi(0xF2, now, 12, 0, "ttyS1")           -- (sixteenth 12: beat 3)
    T:midi(0xFB, now, nil, nil, "ttyS1")
    now = now + 5000
    to(3.5, 5, clock)
    check(name .. "Song Position on", down() .. "," .. struck(), "63,63")
    T:midi(0xF2, now, 4, 0, "ttyS1")
    now = now + 5000
    to(1.5, 5, clock)
    check(name .. "Song Position back", down() .. "," .. struck(), "61,61")
    clocking = false
    wait(700)
    check(name .. "the clock lost: silent", down() .. "," .. struck(), ",")
    clocking = true
    to(2.5, 5, clock)
    check(name .. "... and back", down() .. "," .. struck(), "62,62")
    T:midi(0xF2, now, 96, 0, "ttyS1")           -- (beat 24)
    now = now + 5000
    to(24.5, 5, clock)
    check(name .. "far on", struck(), loop and "60" or "")
    s:stop()
    check(name .. "nothing left", down(), "")
  end
  -- one that waits: the bar after a jump; one at a number keeps its place
  follow()
  to(5, 5, clock)
  s = notes(sequence.new(), 60)
  s:play { at = "bar" }
  local fixed = notes(sequence.new(), 70)
  fixed:play { at = 3 }
  struck()
  T:midi(0xFA, now, nil, nil, "ttyS1")
  now = now + 5000
  to(0.5, 5, clock)
  check("waiting at a Start: with it", struck(), "60")
  to(3.5, 5, clock)
  check("placed at a number: there", struck(), "70")
  s:stop() fixed:stop() caught = {}
  -- Start under one that began at the second bar: from its top; one placed at a number, after it: again in its place
  follow()
  to(3, 5, clock)
  s = notes(sequence.new(), 60, 61, 62)
  s.length = 3
  s:play { at = "bar", loop = true }
  fixed = notes(sequence.new(), 70)
  fixed:play { at = 5, loop = true }
  to(7.5, 5, clock)
  check("two at once", struck(), "60 61 70 62 60")
  T:midi(0xFA, now, nil, nil, "ttyS1")
  now = now + 5000
  to(1.5, 5, clock)
  check("Start: from the top, wherever it began", struck(), "60 61")
  to(5.5, 5, clock)
  check("Start: a number is a place", struck(), "62 60 61 62 70")
  -- one that replaces another as Start comes: the other is not heard again
  a = notes(sequence.new(), 80, 81, 82, 83)
  s:stop() fixed:stop()
  to(8.5, 5, clock)
  a:play { loop = true, at = "bar" }
  to(13.5, 5, clock)
  b = notes(sequence.new(), 80)
  b:play { at = "bar", replace = a }
  struck()
  T:midi(0xFA, now, nil, nil, "ttyS1")
  now = now + 5000
  to(0.5, 5, clock)
  check("replaced at a Start", struck() .. a:state() .. b:state(), "80stoppedplaying")
  b:stop() caught = {}
  -- the internal tempo's Start under a held note
  fresh()
  s = sequence.new()
  s:add(0, "note", 1, 60) s:add(1, "note", 1, 61, 100, 9)
  s:play {}
  to(2)
  check("held", down(), "61")
  T:control("start")
  to(0.5)
  check("... let go by a Start", down(), "60")
  s:stop()
  -- "auto": the clock lost, the internal tempo goes on, and the sequence with it
  follow("auto")
  s = notes(sequence.new(), 60, 61, 62, 63, 64)
  s:play {}
  to(1.5, 5, clock)
  clocking = false
  to(6, 5, clock)
  check("auto: on with the internal tempo", down() .. "," .. struck(), ",60 61 62 63 64")
  -- the tempo changed as it plays: every note on its beat
  fresh(120)
  s = notes(sequence.new(), 60, 61, 62, 63, 64, 65, 66, 67)
  s:play {}
  local worst = 0
  to(9, 7, function()
    T:set_bpm(80 + 60 * math.sin(now / 3e5))
  end)
  local i = 0
  for _, e in ipairs(caught) do
    if e.status == 0x90 then
      local beat = e.beat + e.early / T:ms(1)
      worst, i = math.max(worst, math.abs(e.d1 - 60 - e.beat)), i + 1
      check("a changing tempo: no note late", beat > e.d1 - 60 - 0.03, true)
    end
  end
  check("a changing tempo: all there", i == 8 and worst < 0.08 and down(), "")

  -- the main loop held up: late a little is played at once, late a lot not at all, its end always sent
  fresh()
  s = notes(sequence.new(), 60, 61, 62)
  s:play {}
  to(0.5) to(1.1, 300) to(1.2) to(2.4, 700) to(4)
  local late = struck()
  check("held up", late, "60 61")

  -- a panic, one of another channel, the script that goes, one that fails
  fresh()
  s = notes(sequence.new(), 60, 61, 62)
  s:play {}
  to(0.5)
  hooks.run("midi.panic", 2, 123, "test")
  check("another channel's All Notes Off", down() .. s:state(), "60playing")
  hooks.run("midi.panic", 1, 123, "test")
  check("its own", down() .. s:state(), "playing")
  to(1.5)
  hooks.run("midi.panic")
  check("a panic", down() .. s:state(), "stopped")
  hooks.as("t_seq", function()
    s = notes(sequence.new(), 60, 61, 62)
    s:add(1, function() error("on purpose") end)
  end)
  s:play {}
  to(T:beat() + 0.5)
  check("a script's", down(), "60")
  hooks.release("t_seq")
  check("... goes with it", down() .. s:state(), "stopped")
  midi.play, sequence.Tempo = real_play, real_tempo

  ---------------------------------------------------------------------------
  -- 2. A file

  local function var(v) return v < 128 and string.char(v) or string.char(128 + math.floor(v / 128), v % 128) end
  local function be(v, n) local t = {} for k = n, 1, -1 do t[k] = string.char(v % 256) v = math.floor(v / 256) end return table.concat(t) end
  local function track(...) local body = table.concat({ ... }) .. "\0\255\47\0" return "MTrk" .. be(#body, 4) .. body end
  local function song(format, ...) local t = { ... } return "MThd" .. be(6, 4) .. be(format, 2) .. be(#t, 2) .. be(96, 2) .. table.concat(t) end
  local Path = "SD:/t_seq.mid"
  local function write(bytes) local f = assert(io.open(Path, "wb")) f:write(bytes) f:close() end
  local conductor = track("\0\255\3\4Time", "\0\255\81\3" .. be(600000, 3), var(96) .. "\255\81\3" .. be(300000, 3))      -- 100 bpm, 200 from beat 1
  write(song(1, conductor,
    track("\0\255\3\4Bass", "\0\192\5", "\0\144\36\100", "\48\128\36\0", "\48\144\38\90", "\48\144\38\0", "\0\224\0\96", "\0\176\64\127"),
    track("\0\255\3\4Lead", "\0\145\72\80", var(192) .. "\145\72\0")))
  local function all(seq)
    local list = {}
    for e in seq:between(0, math.huge) do
      list[#list + 1] = ("%g %s p%s c%s %s"):format(e.beat, e.kind, tostring(e.part), tostring(e.channel),
        e.kind == "note" and ("%d %d %g"):format(e.note, e.velocity, e.length) or tostring(e.program or e.value))
    end
    return table.concat(list, "; ")
  end
  s = assert(sequence.load(Path))
  check("a file", all(s), "0 program p2 c1 5; 0 note p2 c1 36 100 0.5; 0 note p3 c2 72 80 2; 1 note p2 c1 38 90 0.5; 1.5 bend p2 c1 4096; 1.5 cc p2 c1 127")
  check("a file: its bar, tempo and name", ("%g %g %s"):format(s.length, s.bpm, s.name), "4 100 t_seq")
  local parts = {}
  for _, p in ipairs(s:parts()) do parts[#parts + 1] = ("%d %s %d %d"):format(p.part, p.name, p.channel, p.notes) end
  check("a file: its parts", table.concat(parts, ", "), "2 Bass 1 2, 3 Lead 2 1")
  s = assert(sequence.load(Path, { tracks = { 3 }, timing = "file" }))
  check("a file: a track, its own time", all(s), "0 note p3 c2 72 80 1.5")
  check("a file: no such track", (sequence.load(Path, { tracks = { 9 } })), nil)
  s = assert(sequence.load(Path, { tracks = "all" }))
  check("a file: all its tracks", #s:parts(), 2)
  check("no file", (sequence.load("SD:/t_none.mid")), nil)
  write(song(0, track("\0\153\36\100", "\24\137\36\0", "\0\144\60\100")))
  s = assert(sequence.load(Path))
  check("one track: parts by channel, a note with no end", all(s), "0 note p10 c10 36 100 0.25; 0.25 note p1 c1 60 100 0")
  -- the last event just on a bar's line: a note takes the next bar in, anything else is just before the line
  local bar = var(384)
  local function looped(seq, control)
    local got, real = {}, midi.play
    midi.play = function(status, d1, d2) if status < 0x90 or status >= 0xB0 ~= control then return end got[#got + 1] = ("%02X %d %d"):format(status, d1, d2 or 0) end
    local clock, was = { now = 0 }, sequence.Tempo
    sequence.Tempo = require("tempo").new(function() return clock.now end, function() end)
    seq:play { loop = true }
    for _ = 1, 2 * seq.length * 100 - 10 do
      sequence.run()
      clock.now = clock.now + 60e6 / sequence.Tempo:bpm() / 100
    end
    seq:stop()
    midi.play, sequence.Tempo = real, was
    return table.concat(got, ", ")
  end
  write(song(0, track("\0\144\60\100", "\24\128\60\0", var(360) .. "\144\62\100")))         -- (a drum's, with no end)
  s = assert(sequence.load(Path))
  check("a note on the last bar's line: its length", s.length, 8)
  check("... and it plays each time", looped(s, false), "90 60 100, 90 62 100, 90 60 100, 90 62 100")
  write(song(0, track("\0\176\64\127", "\0\144\60\100", bar .. "\128\60\0", "\0\176\64\0")))
  s = assert(sequence.load(Path))
  check("a pedal let go on the last bar's line: its length", s.length, 4)
  check("... and it is let go each time", looped(s, true), "B0 64 127, B0 64 0, B0 64 127, B0 64 0")
  -- the time signature: a file's own, else the music's; and the bar line to start on is the music's
  local notes = "\0\144\60\100\24\128\60\0"
  local waltz = "\0\255\88\4\3\2\24\8"
  write(song(0, track(waltz, notes)))
  check("a file in 3/4", assert(sequence.load(Path)).length, 3)
  check("... told otherwise", assert(sequence.load(Path, { bar = 4 })).length, 4)
  write(song(0, track(notes)))
  tempo.set_time_signature("7/8")
  check("a file that does not say, in 7/8", assert(sequence.load(Path)).length, 3.5)
  s = sequence.new()
  s:add(0, "note", 1, 60)
  now = now + 0.1e6
  s:play { at = "bar" }
  check("the next bar line, in 7/8", s:state() == "waiting" and s.start % 3.5, 0)
  s:stop()
  tempo.set_time_signature("4/4")
  write("not a file at all")
  local ok, why = sequence.load(Path)
  check("not a MIDI file", ok == nil and why:find("not a MIDI file", 1, true) ~= nil, true)
  -- a big one: read in the background, and what was asked done then; no part of it holds the main loop up
  local big = {}
  for k = 1, 20000 do big[k] = "\12\144" .. string.char(40 + k % 40) .. "\100\12\128" .. string.char(40 + k % 40) .. "\0" end
  write(song(0, track(table.concat(big))))
  local called
  s = sequence.load(Path, function(seq) called = seq end)
  check("a big file: loading", s and s:state(), "loading")
  s:mute()
  check("a big file: play", s:play { at = "bar", loop = true }, true)
  local longest, t0 = 0, clock_us()
  while s:state() == "loading" and clock_us() - t0 < 60e6 do
    local t = clock_us()
    sched.run()
    longest = math.max(longest, clock_us() - t)
    native.md_watchdog_kick()
  end
  log(("a file of 20,000 notes: %.0f ms, the longest pass %.1f ms"):format((clock_us() - t0) / 1000, longest / 1000))
  check("a big file: read", called == s and s:parts()[1].notes, 20000)
  check("a big file: waits for its bar", s:state(), "waiting")
  local t = clock_us()
  for k = 1, 1000 do s:add(2500 + k % 7, "note", 1, 60) end
  log(("add, among 20,000: %.1f us"):format((clock_us() - t) / 1000))
  s:stop()
  s = nil
  called = nil
  os.remove(Path)
  collectgarbage()

  ---------------------------------------------------------------------------
  -- 3. The synth itself

  for tg = 1, synth.tg_count() do synth.set(tg, "channel", tg == 1 and 1 or "off") end
  local function busy(ms)
    local from = clock_us()
    while clock_us() - from < ms * 1000 do native.md_watchdog_kick() end
  end
  local function pump(ms, block)
    local from, turn = clock_us(), 0
    while clock_us() - from < ms * 1000 do
      native.md_watchdog_kick()
      events.drain()
      sched.run()
      tempo.run()
      performance.tick()
      hooks.run("tick", 0)
      turn = turn + 1
      busy(block and turn % 7 == 0 and block or 1)
    end
  end
  local function keys_down()
    local n = 0
    for tg = 1, synth.tg_count() do n = n + select(2, synth.voice_count and synth.voice_count(tg) or 0, 0) end
    for k = 1, 64 do
      local v = synth.voice_info(1, k)
      if not v then break end
      if v.down then n = n + 1 end
    end
    return n
  end
  -- When the engine began each note: the distances from the grid, in ms (the least taken off)
  local applied = ffi.new("uint32_t[64]")
  local rate = config.current.sound.sample_rate
  local function spread(play)
    local count = native.test.md_test_tg_applied(1, applied, 0)
    play()
    local total = native.test.md_test_tg_applied(1, applied, 64)
    local n = math.min(total, 32)
    local first, k, least, most = nil, 0, math.huge, -math.huge
    for j = 0, n - 1 do
      if total - n + j >= count and bit.rshift(applied[2 * j], 16) == 0 then
        first = first or applied[2 * j + 1]
        local off = (applied[2 * j + 1] - first) / rate * 1000 - k * tempo.ms(0.25)
        least, most, k = math.min(least, off), math.max(most, off), k + 1
      end
    end
    return most - least, k
  end
  -- How fast the sound runs against the clock, 1 on a Pi: the engine's time between two notes half a second apart. In
  -- QEMU it can be half of that (its processor is a program), and then no note is on the beat, whoever sends it
  local function pace()
    local from = clock_us()
    midi.note_on(1, 60, 1)
    busy(500)
    local took = (clock_us() - from) / 1e6
    midi.note_on(1, 62, 1)
    busy(100)
    local n = math.min(native.test.md_test_tg_applied(1, applied, 64), 32)
    midi.note_off(1, 60)
    midi.note_off(1, 62)
    pump(50)
    return (applied[2 * n - 1] - applied[2 * n - 3]) / rate / took
  end
  local bpm = tempo.bpm()
  tempo.set_bpm(150)                    -- (a sixteenth: 100 ms)
  local function by_sequence(block)
    return function()
      local q = sequence.new()
      for k = 0, 11 do q:add(k / 4, "note", 1, 60 + k, 100, 0.125) end
      q:play { at = "beat" }
      pump(1700, block)
      check("played out", q:state(), "stopped")
    end
  end
  local function by_tasks(block)
    return function()
      local from = math.ceil(tempo.beat())
      for k = 0, 11 do
        tempo.at(from + k / 4, function() midi.note_on(1, 60 + k, 100) end)
        tempo.at(from + k / 4 + 0.125, function() midi.note_off(1, 60 + k) end)
      end
      pump(1700, block)
    end
  end
  for _, block in ipairs { 0, 25 } do
    local before = pace()
    local mine, n1 = spread(by_sequence(block > 0 and block))
    local theirs, n2 = spread(by_tasks(block > 0 and block))
    local slow = math.min(before, pace())
    log(("12 notes, the main loop held up for %d ms now and then: off the beat by %.2f ms at most; tempo.at's %.2f ms"):format(block, mine, theirs))
    check(("the engine's notes, held up %d ms: all"):format(block), n1 .. " " .. n2, "12 12")
    -- (a chunk's start, not the moment, is what a delay counts from)
    local chunk = config.current.sound.chunk_size / 2 / rate * 1000
    if slow < 0.97 then
      log(("... the sound runs at %.0f%% of its speed (QEMU): on the beat or not is not looked at"):format(slow * 100))
    else
      check(("... on the beat, held up %d ms"):format(block), mine <= chunk + 2.7, true)
      if block > 0 then check("... and it matters", theirs > mine + 5, true) end
    end
  end
  check("no key down", keys_down(), 0)

  -- a player holds a key that the sequence strikes too: it ends with either, and none hangs; a stop as notes wait in the engine
  for _, when in ipairs { 0, 3, 11, 20, 29 } do
    s = sequence.new()
    s:add(0.1, "note", 1, 60, 100, 0.1)         -- (at 40 ms)
    s:play {}
    pump(20)
    midi.input("umidi1", 0x90, 60, 90)
    pump(when)
    s:stop()
    pump(5)
    midi.input("umidi1", 0x80, 60, 0)
    pump(60)
    check(("a player on the same key, stopped after %d ms"):format(when), keys_down(), 0)
  end
  -- a performance is loaded under it, its channel another
  s = sequence.new()
  for k = 0, 15 do s:add(k / 4, "note", 1, 60 + k, 100, 0.5) end
  s:play { loop = true }
  pump(300)
  for _, channel in ipairs { 2, 1 } do
    performance.apply_table { tg = { { channel = channel } } }
    pump(700)
    check("a performance load: it plays on", s:state(), "playing")
  end
  s:stop()
  pump(60)
  check("a performance load: no key down", keys_down(), 0)

  -- several at once: a pass's cost, and its garbage
  local list = {}
  for k = 1, 8 do
    local q = sequence.new()
    for j = 0, 4095 do q:add(j / 32, "note", 1 + k, 40 + j % 32, 100, 1 / 32) q:add(j / 32, "cc", 1 + k, 1, j % 128) end
    q:play { loop = true }
    list[k] = q
  end
  local function passes(count)
    local spent = 0
    for _ = 1, count do
      busy(1)
      local from = clock_us()
      sequence.run()
      spent = spent + clock_us() - from
    end
    return spent / count
  end
  local cost
  local least = require("tests.pump").garbage(function() cost = passes(1000) end)
  log(("8 sequences of 8192 events, 1280 of them a second: %.0f us a pass of 1 ms, %.1f KB of garbage a second"):format(cost, least))
  check("no garbage for each event", least < 8, true)
  for _, q in ipairs(list) do q:stop() end
  tempo.set_bpm(bpm)
  pump(50)
  return check.done()
end

return M
