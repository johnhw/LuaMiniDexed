-- Test of the example scripts (examples/scripts/*.lua, which qemu/make-sd.sh
-- copies to SD:/examples/). Run with the console command "test examples".
--
-- Each example is loaded as a script, driven as a user would (its menu
-- items through menu.go and menu events, notes through MIDI), checked by
-- the notes TG 1 plays (synth.voice_info), and unloaded: nothing of it may
-- stay, and no handler of it may fail. The hash covers each check's name
-- and whether it passed, so it is the same on any card.

local config = require "config"
local midi = require "midi"
local ffi = require "ffi"
local native = require "native"
local events = require "events"
local hooks = require "hooks"
local scripts = require "scripts"
local synth = require "synth"
local menu = require "menu"
local actions = require "actions"
local patch = require "patch"
local sched = require "sched"
local tempo = require "tempo"
local fx = require "fx"
local performance = require "performance"
local util = require "util"
local voices = require "voices"

local M = {}

M.Dir = "SD:/examples"

local function wait_ms(ms)
  local t = native.md_clock_us()
  while native.md_clock_us() - t < ms * 1000 do end
end

-- Injects a message on umidi1 and handles it at once
local function inject(...)
  local bytes = { ... }
  local buf = ffi.new("uint8_t[?]", #bytes, bytes)
  assert(native.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
  events.drain()
  wait_ms(30)                   -- (the engine takes the keys in its next chunk)
end

-- Runs what the main loop would for ms (the test holds it up): the timed
-- tasks, the tasks in beats, a performance request, the tick hooks; each(),
-- if given, after every pass. until(), if given, ends it early when true.
local function pump(ms, each, until_)
  local t0 = native.md_clock_us()
  while native.md_clock_us() - t0 < ms * 1000 do
    native.md_watchdog_kick()           -- (the looper's are over 15 s together, in one pass: a Pi's hardware watchdog)
    events.drain()
    sched.run()
    tempo.run()
    performance.tick()
    hooks.run("tick", native.md_clock_us())
    if each then each() end
    if until_ and until_() then return true end
    wait_ms(2)
  end
  return until_ == nil
end

-- The notes TG 1 has down, in order, as "60 64 67"
local function down()
  local notes, i = {}, 1
  while true do
    local v = synth.voice_info(1, i)
    if not v then break end
    if v.down then notes[#notes + 1] = v.note end
    i = i + 1
  end
  table.sort(notes)
  return table.concat(notes, " ")
end

local function voice_of(note)
  local i = 1
  while true do
    local v = synth.voice_info(1, i)
    if not v then return nil end
    if v.down and v.note == note then return v end
    i = i + 1
  end
end

local function load(name)
  local f = io.open(M.Dir .. "/" .. name .. ".lua", "rb")
  if not f then return nil, "no " .. name .. ".lua" end
  local source = f:read("*a")
  f:close()
  return scripts.load(name, source)
end

-- Whatever of the script is left: its hooks and actions
local function left(name)
  local n = 0
  for _, list in pairs(hooks.list()) do
    for _, who in ipairs(list) do
      if who:sub(1, #name + 1) == name .. ":" then n = n + 1 end
    end
  end
  for _, a in ipairs(actions.list()) do
    if a:match("^knob_") or a:match("^morph") or a == "vary" or a:match("^scene")
       or a:match("^song") or a:match("^loop") or a == "chance" then n = n + 1 end
  end
  return n
end

-- A performance's table applied, as a load applies one
local function apply_performance(root)
  local ended = false
  performance.apply_table(root, nil, function() ended = true end)
  pump(60000, nil, function() return ended end)
end

local function go(path)
  local ok, err = menu.go(path)
  return ok or err
end

function M.run(log)
  local check = require("tests.check").new(log)

  -- The boot's problems message (the test card's bad banks) comes once the
  -- start-up performance plays: this test holds up the main loop, so it can
  -- come in the middle, and take a menu key. It is waited for and taken away.
  pump(3000, nil, function() return not performance.busy() end)
  pump(require("main").ProblemWait + 100)
  menu.event("home")

  -- TG 1 on channel 1, the rest off
  for tg = 1, synth.tg_count() do synth.set(tg, "channel", tg == 1 and 1 or "off") end
  local errors = hooks.errors

  local function each(name, body)
    local ok, err = load(name)
    check(name .. ": loads", ok, true)
    if not ok then log(name .. ": " .. tostring(err)) return end
    local run_ok, run_err = pcall(body)
    check(name .. ": runs", run_ok, true)
    if not run_ok then log(name .. ": " .. tostring(run_err)) end
    menu.event("home")
    check(name .. ": unloads", scripts.unload(name), true)
    check(name .. ": nothing left", left(name), 0)
    check(name .. ": no notes left", down(), "")
    check(name .. ": no handler failed", hooks.errors - errors, 0)
    errors = hooks.errors
  end

  each("transpose", function()
    check("transpose: menu", go("/Transpose"), true)
    menu.event("up") menu.event("up")
    inject(0x90, 60, 100)
    check("transpose: up 2", down(), "62")
    menu.event("down")          -- the note off goes to the note played
    inject(0x80, 60, 0)
    check("transpose: released", down(), "")
    inject(0x90, 60, 100)               -- struck twice with no note off between, moved between
    menu.event("up")
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)
    check("transpose: struck twice, released", down(), "")
    menu.event("down")
    scripts.unload("transpose")
    inject(0x90, 60, 100)               -- a key down as it loads: let go as it was
    load("transpose")
    go("/Transpose") menu.event("up")
    inject(0x80, 60, 0)
    check("transpose: a key held since before", down(), "")
  end)

  each("autochord", function()
    check("autochord: menu", go("/Chord"), true)
    menu.event("up")                    -- Major
    inject(0x90, 60, 100)
    check("autochord: major", down(), "60 64 67")
    inject(0x80, 60, 0)
    check("autochord: released", down(), "")
    inject(0x90, 60, 100)               -- a panic on another channel, and CC 121:
    inject(0xB1, 123, 0)                -- its notes still sound, and are let go
    inject(0xB0, 121, 0)
    check("autochord: others' panic, still down", down(), "60 64 67")
    inject(0x80, 60, 0)
    check("autochord: others' panic, released", down(), "")
    inject(0x90, 60, 100)               -- legato: the G is the first chord's and the next one's root
    inject(0x90, 67, 100)
    inject(0x80, 60, 0)
    check("autochord: legato, a note both have", down(), "67 71 74")
    inject(0x80, 67, 0)
    check("autochord: legato, released", down(), "")
    -- with a script after it that moves the notes: the chord moved, held and let go
    load("transpose")
    go("/Transpose") menu.event("up") menu.event("up")
    inject(0x90, 60, 100)
    check("autochord: transposed", down(), "62 66 69")
    inject(0x80, 60, 0)
    go("/Chord Hold") menu.event("up")
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)
    inject(0x90, 65, 100)
    inject(0x80, 65, 0)
    check("autochord: transposed, the next chord", down(), "67 71 74")
    menu.event("down")
    check("autochord: transposed, Hold off", down(), "")
    scripts.unload("transpose")
  end)

  each("chords", function()
    local function set(item, steps)     -- a menu item moved by steps
      check("chords: menu " .. item, go("/Chords/" .. item), true)
      for _ = 1, math.abs(steps) do menu.event(steps > 0 and "up" or "down") end
    end
    local function chord(note)          -- a key struck: the notes; let go
      inject(0x90, note, 100)
      local notes = down()
      inject(0x80, note, 0)
      return notes
    end
    check("chords: off", chord(60), "60")
    set("Mode", 1)                      -- Fixed, Major
    check("chords: major", chord(60), "60 64 67")
    check("chords: released", down(), "")
    set("Inversion", 1)
    check("chords: 1st inversion", chord(60), "64 67 72")
    set("Inversion", 1)
    check("chords: 2nd inversion", chord(60), "67 72 76")
    set("Inversion", -2)
    set("Chord", 9)                     -- Maj7
    check("chords: maj7", chord(60), "60 64 67 71")
    set("Voicing", 1)                   -- Drop 2: the G an octave down
    check("chords: drop 2", chord(60), "55 60 64 71")
    set("Voicing", -1)
    set("Chord", -9)
    set("Bass", 1)
    check("chords: bass", chord(60), "48 60 64 67")
    set("Bass", -1)
    set("Mode", 1)                      -- Diatonic, C major
    check("chords: diatonic ii", chord(62), "62 65 69")
    check("chords: diatonic vii", chord(71), "71 74 77")
    check("chords: not in the scale: the Chord", chord(70), "70 74 77")
    set("Size", 1)
    check("chords: diatonic V7", chord(67), "67 71 74 77")
    set("Size", -1)
    set("Key", 2)                       -- D major: the F# is in it
    check("chords: diatonic in D", chord(66), "66 69 73")
    set("Key", -2)
    set("Inversion", 4)                 -- Smooth: after D F# A, C as E G C; F as F A C
    check("chords: smooth, C", chord(60), "64 67 72")
    check("chords: smooth, F", chord(65), "65 69 72")
    check("chords: smooth, C again", chord(60), "64 67 72")
    inject(0x90, 60, 100)               -- legato: the C both have goes on
    inject(0x90, 65, 100)
    inject(0x80, 60, 0)
    check("chords: smooth legato", down(), "65 69 72")
    inject(0x80, 65, 0)
    set("Inversion", -4)
    set("Strum", 6)                     -- 30 ms, up
    inject(0x90, 60, 100)
    check("chords: strum, the first", down(), "60")
    pump(200)
    check("chords: strum, all", down(), "60 64 67")
    inject(0x80, 60, 0)
    inject(0x90, 60, 100)               -- let go in the strum: none left behind
    inject(0x80, 60, 0)
    pump(200)
    check("chords: strum cut short", down(), "")
    set("Strum", -6)
    set("Hold", 1)
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)
    check("chords: hold, kept", down(), "60 64 67")
    inject(0x90, 62, 100)
    inject(0x80, 62, 0)
    check("chords: hold, the next chord", down(), "62 65 69")
    inject(0x90, 60, 100)               -- a panic on its channel: all gone
    inject(0xB0, 123, 0)
    inject(0x80, 60, 0)
    check("chords: panic", down(), "")
    inject(0x90, 64, 100)               -- unloaded with a chord kept
    inject(0x80, 64, 0)
  end)

  -- What the notes fuzz found with the examples loaded (December 2026)
  each("arpeggio", function()
    go("/Arpeggio/Mode")
    check("arpeggio: on as it is loaded", select(3, menu.shown_text()), "Up")
    menu.event("down")                  -- Off
    inject(0x90, 60, 100)               -- a key down before it is on, on channel 1
    go("/Arpeggio/Mode") menu.event("up")       -- Up
    inject(0x91, 60, 100)               -- the same note on channel 2: the arpeggio's
    inject(0x80, 60, 0)                 -- channel 1's let go: it was taken for channel 2's
    pump(100)
    check("arpeggio: a note off on another channel", down(), "")
    inject(0x81, 60, 0)
    go("/Arpeggio/Mode") menu.event("down")
  end)
  each("chords", function()
    inject(0x90, 60, 100)               -- a key down before it is on, struck again since
    go("/Chords/Mode") menu.event("up")         -- Fixed, 1st inversion: E G C, not the key's C
    go("/Chords/Inversion") menu.event("up")
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)                 -- one note off: the first strike's note was left on
    check("chords: a key struck before it was on, and again", down(), "")
    go("/Chords/Mode") menu.event("down")
  end)
  each("autochord", function()          -- two chord scripts: the first takes the key whole
    go("/Chord") menu.event("up")               -- Major
    load("chords")
    go("/Chords/Mode") menu.event("up")         -- Fixed, 1st inversion
    go("/Chords/Inversion") menu.event("up")
    inject(0x90, 60, 100)
    check("autochord, then chords: autochord's", down(), "60 64 67")
    inject(0x80, 60, 0)
    check("autochord, then chords: let go", down(), "")
    scripts.unload("chords")
    go("/Chord") menu.event("down")
  end)

  each("arpeggio", function()
    check("arpeggio: menu", go("/Arpeggio/Mode"), true)
    inject(0x90, 60, 100)
    inject(0x90, 64, 100)
    check("arpeggio: first note at once", down(), "60")
    inject(0x80, 60, 0)
    inject(0x80, 64, 0)
    menu.event("down")                  -- Off: the note sounding ends
    check("arpeggio: off", down(), "")
    -- a performance's settings, held to their ranges; then one without
    local before = performance.capture()
    local with = performance.capture()
    with.scripts = { arpeggio = { mode = 2, octaves = 0, gate = 500 } }
    apply_performance(with)
    inject(0x90, 60, 100)
    check("arpeggio: settings out of range", down(), "60")
    inject(0x80, 60, 0)
    with.scripts.arpeggio.octaves = 2
    apply_performance(with)
    inject(0x90, 60, 100)
    pump(3000, nil, function() return down() == "72" end)
    inject(0xB1, 123, 0)                -- a panic on another channel: the note, not
    inject(0x80, 60, 0)                 -- the key's, still ends
    go("/Arpeggio/Mode")
    menu.event("down")
    check("arpeggio: others' panic, the note ends", down(), "")
    apply_performance(before)
    inject(0x90, 60, 100)
    inject(0x90, 64, 100)
    check("arpeggio: a performance saved with it off", down(), "60 64")
    inject(0x80, 60, 0)
    inject(0x80, 64, 0)

    -- a Stop with a key down: silent till a Start, or another key
    local without = performance.capture()
    without.scripts = nil
    apply_performance(without)
    inject(0x90, 60, 100)
    check("arpeggio: a performance that has nothing of it: on", down(), "60")
    inject(0xFC)
    pump(100)
    pump(1500, nil, function() return down() ~= "" end)
    check("arpeggio: stopped", down(), "")
    inject(0xFA)
    pump(1500, nil, function() return down() == "60" end)
    check("arpeggio: started", down(), "60")
    inject(0xFC)
    pump(100)
    inject(0x90, 64, 100)
    check("arpeggio: stopped, another key plays", down() ~= "", true)
    inject(0x80, 60, 0)
    inject(0x80, 64, 0)
    pump(600, nil, function() return down() == "" end)
    tempo.stop()

    -- the keys of one channel only: another's play as they are
    go("/Arpeggio/Channel") menu.event("up")    -- 1
    inject(0x91, 62, 100)
    synth.set(1, "channel", "omni")
    inject(0x91, 60, 100)
    inject(0x91, 67, 100)
    check("arpeggio: another channel's keys", down(), "60 67")
    inject(0x81, 60, 0)
    inject(0x81, 67, 0)
    inject(0x81, 62, 0)
    synth.set(1, "channel", 1)
    apply_performance(without)          -- (nothing of it left for the next)
  end)

  each("mpe", function()
    synth.set(1, "channel", "omni")
    inject(0x91, 60, 100)                       -- channel 2
    inject(0xE1, 0x7F, 0x7F)            -- its bend, full up
    local v = voice_of(60)
    check("mpe: the note bends", v ~= nil and v.pitch > 47 and v.pitch < 48, true)
    inject(0xD1, 127)                   -- its pressure
    v = voice_of(60)
    check("mpe: pressure", v ~= nil and v.gain > 1, true)
    inject(0x81, 60, 0)
    synth.set(1, "channel", 1)
  end)

  each("spread", function()
    local t = patch.get(1)
    t.ops[1].wave = "W5"
    patch.set(1, t)
    local before = performance.capture()
    check("spread: menu", go("/Spread/Copies"), true)
    local volume, channel = synth.get(2, "volume"), synth.get(2, "channel")
    local function copied() pump(3000, nil, function() return not performance.busy() end) end
    menu.event("up")                    -- one copy: TG 2
    copied()
    local copy = patch.get(2)
    check("spread: voice copied", copy.name, t.name)
    check("spread: waves copied", copy.ops[1].wave, "W5")
    check("spread: detuned", synth.get(1, "detune") .. " " .. synth.get(2, "detune"), "-10 10")
    check("spread: channel copied", synth.get(2, "channel"), 1)
    check("spread: saved", performance.capture().scripts.spread.copies, 1)
    menu.event("up") menu.event("up")   -- three, then none, faster than they are copied
    menu.event("down") menu.event("down") menu.event("down")
    copied()
    check("spread: none, the TG as it was", synth.get(2, "volume") .. " " .. synth.get(2, "channel"),
      volume .. " " .. channel)
    check("spread: none, the reference as it was", synth.get(1, "detune") .. " " .. synth.get(1, "pan"),
      (before.tg[1].detune or 0) .. " " .. (before.tg[1].pan or 64))
    menu.event("up")
    copied()
    synth.set(2, "volume", 61)          -- a copy changed since: as the file has it after a load
    apply_performance(performance.capture())
    check("spread: loaded, a copy's own volume", synth.get(2, "volume"), 61)
    go("/Spread/Copies") menu.event("down")
    copied()
    check("spread: loaded, a copy taken away", synth.get(2, "channel"), "off")
    apply_performance(before)           -- (one without it: no copies, and none saved)
    check("spread: a performance without it", performance.capture().scripts, nil)
    synth.set(2, "channel", "off")
  end)

  do
    -- what goes out: each CC, by its channel and number
    local out = {}
    hooks.on("midi.out", function(device, data, n)
      if device == "umidi1" and n == 3 and data[0] >= 0xB0 and data[0] < 0xC0 then
        out[("%d:%d"):format(data[0] - 0xB0 + 1, data[1])] = data[2]
      end
      return true
    end, { name = "test.feedback", owner = "test.feedback" })
    local channel, volume, pan = synth.get(1, "channel"), synth.get(1, "volume"), synth.get(1, "pan")
    synth.set(1, "channel", 1)
    synth.set(1, "volume", 40)
    each("feedback", function()
      pump(700)
      check("feedback: the values at first", out["1:7"], 40)
      out = {}
      pump(200)
      check("feedback: then nothing", next(out), nil)
      synth.set(1, "volume", 90)
      pump(200)
      check("feedback: one that changed", out["1:7"], 90)
      check("feedback: and only that", out["1:10"], nil)
      out = {}
      inject(0xB0, 10, 100)
      pump(200)
      check("feedback: not the knob's own", tostring(synth.get(1, "pan")) .. tostring(out["1:10"]), "100nil")
    end)
    hooks.off("midi.out", "test.feedback", "test.feedback")
    synth.set(1, "channel", channel)
    synth.set(1, "volume", volume)
    synth.set(1, "pan", pan)
  end

  each("twoknobs", function()
    local names = {}
    for _, a in ipairs(actions.list()) do
      if a:match("^knob_") then names[#names + 1] = a end
    end
    check("twoknobs: actions", table.concat(names, " "), "knob_move knob_value")
    menu.go("/TG1/Note Limits/Low")
    actions.run("knob_move", -1)                -- (past the first: the Back row, not chosen)
    check("twoknobs: on to Back", menu.path() .. " " .. tostring(menu.list().on_back), "/TG1/Note Limits true")
    actions.run("knob_value", 1)
    check("twoknobs: Back has no value", menu.path() .. " " .. tostring(menu.list().on_back), "/TG1/Note Limits true")
    menu.event("home")
  end)

  -- Hold (latch): the arpeggio goes on after the keys are let go
  local old_bpm = tempo.bpm()
  tempo.set_bpm(300)                    -- (a step every 0.1 s: steps 2)
  each("arpeggio", function()
    go("/Arpeggio/Mode") menu.event("up")       -- Up
    check("arpeggio hold: menu", go("/Arpeggio/Hold"), true)
    menu.event("up")                    -- On
    inject(0x90, 60, 100)
    inject(0x90, 64, 100)
    inject(0x80, 60, 0)
    inject(0x80, 64, 0)
    local seen = {}
    local function look()
      for n in down():gmatch("%d+") do seen[n] = true end
    end
    pump(600, look)
    check("arpeggio hold: plays on, keys up", seen["60"] and seen["64"] and true, true)
    inject(0x90, 67, 100)                       -- none held: a new set
    inject(0x80, 67, 0)
    pump(50)
    seen = {}
    pump(600, look)
    check("arpeggio hold: a new key alone", seen["67"] and not seen["60"] and not seen["64"], true)
    menu.event("down")                  -- Hold off: the keys up go
    pump(300)
    check("arpeggio hold: off", down(), "")
    go("/Arpeggio/Mode") menu.event("down")
  end)

  -- Chord Hold: the chord goes on until the next key
  each("autochord", function()
    go("/Chord") menu.event("up")               -- Major
    check("chord hold: menu", go("/Chord Hold"), true)
    menu.event("up")
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)
    check("chord hold: kept", down(), "60 64 67")
    inject(0x90, 65, 100)
    inject(0x80, 65, 0)
    check("chord hold: the next chord", down(), "65 69 72")
    inject(0x90, 60, 100)
    inject(0x90, 62, 100)
    inject(0x80, 60, 0)
    inject(0x80, 62, 0)
    check("chord hold: two keys", down(), "60 62 64 66 67 69")
    inject(0x90, 60, 100)                       -- kept, played again
    inject(0x80, 60, 0)
    check("chord hold: a kept key again", down(), "60 64 67")
    menu.event("down")                  -- Hold off
    check("chord hold: off", down(), "")
    go("/Chord") menu.event("down")
  end)

  -- morph: TG 1's voice from A to B, in place
  each("morph", function()
    local function level() return patch.get(1).ops[1].level end
    local function sig()                        -- the levels and rates
      local t, out = patch.get(1), {}
      for _, op in ipairs(t.ops) do
        out[#out + 1] = op.level .. ":" .. table.concat(op.rates, ",")
      end
      return table.concat(out, " ") .. " fb" .. t.feedback
    end
    patch.set(1, { name = "MORPH A", algorithm = 1,
      ops = { { level = 0, wave = "odd", amount = 10 } } })
    actions.run("morph_a")
    patch.set(1, { name = "MORPH B", algorithm = 5,
      ops = { { level = 98, wave = "odd", amount = 90 } } })
    actions.run("morph_b")
    inject(0x90, 60, 100)
    actions.run("morph:50") pump(10)
    local t = patch.get(1)
    check("morph 50: blended", t.ops[1].level, 49)
    check("morph 50: B's algorithm", t.algorithm, 5)
    check("morph 50: B's name", t.name:match("^MORPH B") ~= nil, true)
    check("morph 50: the wave's amount", t.ops[1].amount, 50)
    check("morph: the note plays on", down(), "60")
    inject(0x80, 60, 0)
    actions.run("morph:49") pump(10)
    t = patch.get(1)
    check("morph 49: A's algorithm and name", t.algorithm == 1 and t.name:match("^MORPH A") ~= nil, true)
    actions.run("morph:0") pump(10)
    check("morph 0: A", level(), 0)
    actions.run("morph:100") pump(10)
    check("morph 100: B", level(), 98)
    actions.run("morph:0") pump(10)
    local base = sig()
    check("morph: Vary menu", go("/Morph/Vary"), true)
    for _ = 1, 25 do menu.event("up") end
    pump(10)
    local v1 = sig()
    check("morph: varied", v1 ~= base, true)
    actions.run("vary") pump(10)                -- seed 2
    check("morph: another seed, another variation", sig() ~= v1, true)
    go("/Morph/Seed") menu.event("down") pump(10)
    check("morph: the same seed, the same variation", sig(), v1)
    go("/Morph/Vary")
    for _ = 1, 25 do menu.event("down") end
    pump(10)
    check("morph: Vary 0 is A again", sig(), base)
    check("morph: CC menu", go("/Morph/CC"), true)
    for _ = 1, 20 do menu.event("up") end       -- CC 20
    inject(0xB0, 20, 127) pump(10)
    check("morph: CC 127 is B", level(), 98)
    inject(0xB0, 20, 0) pump(10)
    check("morph: CC 0 is A", level(), 0)
    check("morph: saved", type(performance.capture().scripts.morph), "table")
    -- a key curve is one or the other, never one between; the voice's own fields blend
    for i, name in ipairs { "a", "b" } do
      patch.set(1, { name = "CURVE", random_pitch = i == 1 and 1 or 7,
        ops = { { key_curve = i == 1 and 1 or 9 }, { wave = i == 1 and "W2" or "W3" } } })
      actions.run("morph_" .. name)
    end
    actions.run("morph:49") pump(10)
    t = patch.get(1)
    check("morph: the key curve is A's", t.ops[1].key_curve, 1)
    check("morph: the random pitch is between", t.random_pitch, 4)
    -- as lua-1.5 saved them: 9 bytes an operator
    local p = performance.capture()
    local m = p.scripts.morph
    for _, s in pairs { m.a, m.b } do
      s.ext = s.ext:gsub("%s", ""):gsub(("%x"):rep(26), function(op) return op:sub(1, 18) end)
    end
    apply_performance(p)
    m = performance.capture().scripts.morph
    check("morph: a file of lua-1.5's: A and B kept", m ~= nil and m.a ~= nil and m.b ~= nil, true)
    actions.run("morph:100") pump(10)
    check("morph: a file of lua-1.5's: B plays", patch.get(1).ops[2].wave, "W3")
    p.scripts.morph.a.ext = "00"        -- (one this version cannot read: a save keeps it)
    apply_performance(p)
    check("morph: one it cannot read is kept", performance.capture().scripts.morph.a.ext, "00")
  end)

  -- scenes: the mix kept and glided to
  each("scenes", function()
    local size = fx.get("reverb", "size")
    synth.set(1, "cutoff", 20) fx.set("reverb", "size", 0.2)
    actions.run("scene_store:1")
    synth.set(1, "cutoff", 90) fx.set("reverb", "size", 0.9)
    actions.run("scene_store:2")
    check("scenes: Glide menu", go("/Scenes/Glide"), true)
    for _ = 1, 18 do menu.event("down") end     -- 2000 ms to 200
    actions.run("scene:1")
    local mid
    pump(100, nil, function() mid = synth.get(1, "cutoff") return mid < 90 end)
    pump(40)
    mid = synth.get(1, "cutoff")
    check("scenes: glides", mid > 20 and mid < 90, true)
    pump(400)
    check("scenes: at scene 1", synth.get(1, "cutoff"), 20)
    check("scenes: the effects too", math.abs(fx.get("reverb", "size") - 0.2) < 1e-6, true)
    go("/Scenes/Glide")
    for _ = 1, 2 do menu.event("down") end      -- 0: at once
    actions.run("scene:2")
    check("scenes: at once", synth.get(1, "cutoff"), 90)
    actions.run("scene:3")                      -- none kept: nothing moves
    check("scenes: an empty scene", synth.get(1, "cutoff"), 90)
    check("scenes: CC menu", go("/Scenes/CC"), true)
    for _ = 1, 21 do menu.event("up") end       -- CC 21
    inject(0xB0, 21, 0)
    check("scenes: CC 0 is scene 1", synth.get(1, "cutoff"), 20)
    inject(0xB0, 21, 64)
    check("scenes: CC 64 half-way", synth.get(1, "cutoff"), 55)
    check("scenes: saved", type(performance.capture().scripts.scenes), "table")
    synth.set(1, "cutoff", 99) fx.set("reverb", "size", size)
  end)

  -- looper: one bar at 300 bpm (0.8 s), recorded and played round
  each("looper", function()
    local heard = {}
    local function hear(_, note, _, m)
      if m and m.device == "looper" then heard[#heard + 1] = note end
    end
    hooks.on("midi.note_on", hear, { order = -200 })
    check("looper: Bars menu", go("/Looper/Bars"), true)
    menu.event("down")                  -- 1 bar
    actions.run("loop")
    local start = math.ceil(tempo.beat() / 4) * 4
    pump(2000, nil, function() return tempo.beat() >= start + 0.25 end)
    inject(0x90, 60, 100)
    pump(100)
    inject(0x80, 60, 0)
    pump(3000, nil, function() return tempo.beat() >= start + 4 + 0.05 end)
    pump(3000, nil, function() return tempo.beat() >= start + 8 + 0.05 end)
    check("looper: plays it back", table.concat(heard, " "), "60")
    heard = {}
    actions.run("loop")                 -- overdub
    inject(0x90, 64, 100)
    pump(100)
    inject(0x80, 64, 0)
    actions.run("loop")                 -- playing
    local now = tempo.beat()
    pump(3000, nil, function() return tempo.beat() >= now + 4.1 end)
    local n64 = 0
    for _, note in ipairs(heard) do if note == 64 then n64 = n64 + 1 end end
    table.sort(heard)
    check("looper: overdubbed", table.concat(heard, " "):match("60") ~= nil
      and table.concat(heard, " "):match("64") ~= nil, true)
    check("looper: an overdubbed note, once a round", n64, 1)
    actions.run("loop_stop")
    check("looper: stopped, silent", down(), "")
    heard = {}
    pump(1000)
    check("looper: stopped, nothing plays", #heard, 0)
    actions.run("loop_stop")                    -- plays again
    pump(1000)
    check("looper: plays again", #heard > 0, true)
    pump(2000, nil, function() return down() ~= "" end)
    inject(0xB1, 123, 0)                        -- another channel's: not for it
    heard = {}
    pump(1000)
    check("looper: another channel's All Notes Off, it goes on", #heard > 0, true)
    config.set("midi.notes_off_by_device", true)      -- (P24's visitor: nor one of a keyboard that is not in it)
    midi.input("visitor", 0xB0, 123, 0)
    heard = {}
    pump(1000)
    check("looper: another keyboard's All Notes Off, it goes on", #heard > 0, true)
    inject(0xB0, 123, 0)                        -- All Notes Off: it stops
    config.set("midi.notes_off_by_device", nil)
    heard = {}
    pump(1000)
    check("looper: a panic stops it", #heard .. " " .. down(), "0 ")
    actions.run("loop_clear")
    -- two, of 3 and 2 beats: each goes round by itself, and both are kept with the performance
    local set = function(what) return actions.run("set:script.looper." .. what) end
    local function record(track, beats, note)
      set("track=" .. track) set("beats=" .. beats)
      actions.run("loop")
      local from = math.ceil(tempo.beat() / 4) * 4
      pump(3000, nil, function() return tempo.beat() >= from + 0.1 end)
      inject(0x90, note, 100)
      pump(50)
      inject(0x80, note, 0)
      pump(3000, nil, function() return tempo.beat() >= from + beats + 0.05 end)
    end
    record(1, 3, 60)
    record(2, 2, 64)
    heard = {}
    local from = tempo.beat()
    pump(5000, nil, function() return tempo.beat() >= from + 12 end)
    local n = {}
    for _, note in ipairs(heard) do n[note] = (n[note] or 0) + 1 end
    check("looper: 3 beats and 2, in 12", ("%s %s"):format(n[60], n[64]), "4 6")
    local kept = performance.capture().scripts.looper.loops
    check("looper: kept", kept and #kept[1] .. " " .. kept[2][1], "3 2")
    -- stopped, and all played from their beginnings
    actions.run("loop_all")
    check("looper: all stopped", down(), "")
    heard = {}
    pump(600)
    check("looper: all stopped, nothing plays", #heard, 0)
    actions.run("loop_all")
    pump(400)
    table.sort(heard)
    check("looper: all play, together", table.concat(heard, " "), "60 64")
    -- Free: the clock starts again from somewhere else, and each goes on as it was
    local beat, off = tempo.beat, 0
    tempo.beat = function() return beat() + off end
    local function offbeats(free)       -- how far 60 comes from where its 3 beats have it, after a jump of 7.3
      set("free=" .. tostring(free))
      local at = {}
      local function wait()
        heard = {}
        pump(5000, nil, function() for _, x in ipairs(heard) do if x == 60 then return true end end end)
        at[#at + 1] = beat()
        pump(100)
      end
      wait()
      off = off - 7.3
      wait()
      local d = (at[2] - at[1]) % 3
      return math.min(d, 3 - d)
    end
    check("looper: Free keeps its place through a jump", offbeats(true) < 0.15, true)
    check("looper: not free, it goes by the beat", offbeats(false) > 0.5, true)
    -- a note sounds and the beat jumps: the note ends if its note off was passed over, or is far off now
    local scriptdata = require "scriptdata"
    local data = scriptdata.get()
    local function jumped(by, on, free) -- the notes down before, just after, and on beats later; notes struck
      scriptdata.set({ looper = { free = free, loops = { { 8, { 0, 67, 100, 1 }, { 4, 67, 0, 1 } } } } })
      scriptdata.apply()
      heard = {}
      actions.run("loop_all")
      local from = tempo.beat()
      pump(2000, nil, function() return tempo.beat() >= from + 2 end)
      wait_ms(30)
      local before = down()
      off = off + by
      from = tempo.beat()
      pump(20)
      wait_ms(30)
      local after = down()
      pump(2000, nil, function() return tempo.beat() >= from + on end)
      wait_ms(30)
      after = ("%s>%s>%s %d"):format(before, after, down(), #heard)
      actions.run("loop_all")
      return after
    end
    check("looper: a jump over its note off", jumped(4, 1), "67>> 1")
    check("looper: a jump back", jumped(-4, 1), "67>> 1")
    check("looper: a jump of its whole length", jumped(8, 2.5), "67>67> 1")
    check("looper: Free, a jump of any length", jumped(-3, 2.5, true), "67>67> 1")
    check("looper: no jump", jumped(0, 2.5), "67>67> 1")
    tempo.beat = beat
    -- a MIDI clock drives it, and stops with a note down: by its cable, or by a Stop with the clocks going on
    config.set("tempo.source", "midi")
    for _, how in ipairs { "cable", "Stop" } do
      local function clock() inject(0xF8) end
      inject(0xFA)
      actions.run("loop_all")
      check("looper: by a MIDI clock, " .. how, pump(5000, clock, function() return down() == "67" end), true)
      if how == "Stop" then inject(0xFC) end
      pump(tempo.ClockTimeout + 200, how == "Stop" and clock or nil)
      check("looper: the clock stopped, silent, " .. how, down(), "")
      actions.run("loop_all")
    end
    config.set("tempo.source", nil)
    -- what the performance has is there, stopped, when it comes back
    scriptdata.set({ looper = { loops = kept } })
    scriptdata.apply()
    heard = {}
    pump(600)
    check("looper: put back, stopped", #heard, 0)
    actions.run("loop_all")
    pump(400)
    table.sort(heard)
    check("looper: and played", table.concat(heard, " "), "60 64")
    scriptdata.set(data)
    for track = 1, 2 do set("track=" .. track) actions.run("loop_clear") end
    set("free=false") set("track=1") set("beats=0")
    check("looper: nothing kept", (performance.capture().scripts.looper or {}).loops, nil)
    -- stopped as it records: the phrase is there, silent
    local said
    local message = menu.message
    menu.message = function(_, state) said = state end
    actions.run("loop")
    pump(3000, nil, function() return said == "Recording" end)
    actions.run("loop_stop")
    check("looper: stopped as it records", said, "Stopped")
    actions.run("loop_clear")
    -- a DAW's start as it records, far on: it records from beat 0, and ends
    tempo.start()
    pump(8 * 200 + 100)
    actions.run("loop")
    pump(3000, nil, function() return said == "Recording" end)
    tempo.start()
    pump(3000, nil, function() return tempo.beat() >= 3 and tempo.beat() < 4 end)
    check("looper: a start as it records, going on", said, "Recording")
    pump(1500, nil, function() return said == "Playing" end)
    check("looper: a start as it records, it ends", said, "Playing")
    actions.run("loop_clear")
    menu.message = message
    hooks.off("midi.note_on", hear)
  end)
  tempo.set_bpm(old_bpm)

  -- setlist: SD:/setlist.lua, here the performance now and one not valid
  local SetList = "SD:/setlist.lua"
  local bank, current = performance.bank(), performance.current()
  local f = io.open(SetList, "wb")
  f:write(("return { { bank = %d, perf = %d, name = \"Here\" }, { perf = \"x\" } }\n")
    :format(bank, current))
  f:close()
  local problems = require("fault").problem_count
  each("setlist", function()
    check("setlist: the bad song warned", require("fault").problem_count - problems, 1)
    check("setlist: menu", go("/Set List"), true)
    actions.run("song_next")
    check("setlist: loads", performance.busy(), true)
    pump(5000, nil, function() return not performance.busy() end)
    check("setlist: the song's performance", performance.bank() .. " " .. performance.current(),
      bank .. " " .. current)
    actions.run("song_next")            -- past the end: stays, not loaded again
    check("setlist: past the end", performance.busy(), false)
  end)

  -- its place: kept on the card, found again by a load from elsewhere
  local Place = "SD:/setlist-place.lua"
  local there = {}
  for id = 1, performance.last() do
    if performance.valid(id) and id ~= current and #there < 2 then there[#there + 1] = id end
  end
  f = io.open(SetList, "wb")
  f:write(("return { { bank = %d, perf = %d }, { bank = %d, perf = %d }, { bank = %d, perf = %d } }\n")
    :format(bank, current, bank, there[1], bank, there[2]))
  f:close()
  local main = require "main"
  local settled = main.settled
  main.settled = true
  local function idle() pump(5000, nil, function() return not performance.busy() end) end
  local function shown() go("/Set List") return (select(3, menu.shown_text()):match("^%S+")) end
  each("setlist", function()
    check("setlist: the place before the list was changed", shown(), "1/3")
    performance.select(there[1])        -- (as a program change does)
    idle()
    check("setlist: follows a load from elsewhere", shown(), "2/3")
    actions.run("song_next")
    idle()
    check("setlist: goes on from there", performance.current(), there[2])
    idle()
  end)
  performance.select(current)
  idle()
  each("setlist", function()            -- (as after a restart: the start-up performance plays)
    check("setlist: its place kept", shown(), "3/3")
    actions.run("song_prev")
    idle()
    check("setlist: first the song that was on", performance.current(), there[2])
    actions.run("song_prev")
    idle()
    check("setlist: then the one before", performance.current(), there[1])
  end)
  main.settled = settled
  performance.select(current)
  idle()
  os.remove(SetList)
  os.remove(Place)
  -- (the performance loaded again: TG 1 on channel 1, the rest off)
  for tg = 1, synth.tg_count() do synth.set(tg, "channel", tg == 1 and 1 or "off") end

  -- hdmistatus: its layout, the status pane filled; the setting's layout
  -- after it
  local screen = require "screen"
  each("dx7eg", function()
    local ffi_ = require "ffi"
    local before = ffi_.string(synth.voice_bytes(1), 156)
    local before_hex = performance.capture().tg[1].voice_data
    synth.op_mask(1, 0x3e)              -- (OP1 off: kept through On and Off)
    check("dx7eg: menu", go("/DX7 EG/On"), true)
    menu.event("up")                    -- On
    local opened = true
    for op = 1, 6 do
      opened = opened and synth.voice_get(1, ("op%d.level2"):format(op)) == 99
    end
    check("dx7eg: EGs opened", opened, true)
    check("dx7eg: saved as it was", performance.capture().tg[1].voice_data, before_hex)
    inject(0x90, 60, 100)
    check("dx7eg: the note plays", down(), "60")
    pump(50)
    inject(0x80, 60, 0)
    check("dx7eg: released", down(), "")
    check("dx7eg: the operators on as they were", synth.tg_state(1).op_mask, 0x3e)
    -- the pedal is the script's: a note held by it, released by it
    inject(0xB0, 64, 127)
    inject(0x90, 62, 100)
    inject(0x80, 62, 0)
    pump(20)
    check("dx7eg: held by the pedal", down(), "62")
    inject(0xB0, 64, 0)
    check("dx7eg: the pedal up, released", down(), "")
    -- Reset All Controllers leaves the notes; a key no TG plays (below the
    -- note limits) takes no TG's note
    inject(0x90, 64, 100)
    inject(0xB0, 121, 0)
    check("dx7eg: Reset All Controllers, still down", down(), "64")
    synth.set(1, "note_low", 48)
    synth.set(1, "note_high", 96)
    inject(0x90, 30, 100)
    check("dx7eg: a key below the limits, the note kept", down(), "64")
    inject(0x80, 30, 0)
    synth.set(1, "note_low", 0)
    synth.set(1, "note_high", 127)
    -- a panic: the notes up
    require("midi").panic()
    check("dx7eg: a panic, released", down(), "")
    menu.event("down")                  -- Off
    check("dx7eg: the voice as it was", ffi_.string(synth.voice_bytes(1), 156) == before, true)
    check("dx7eg: the operators on as they were, off", synth.tg_state(1).op_mask, 0x3e)
    synth.op_mask(1, 0x3f)
    -- two TGs, waves in the first: a save has each TG's own
    synth.set_wave(1, 2, "W5")
    synth.set_wave(2, 3, "odd", { amount = 40 })
    local function own() return performance.capture().tg[2] end
    local as_it_was = own()
    check("dx7eg: two voices", go("/DX7 EG/Voices"), true)
    menu.event("up")
    go("/DX7 EG/On")
    menu.event("up")
    local v, t = synth.voice_ext(2), own()
    check("dx7eg: TG 2 plays the first's", v[2 * voices.ExtSize + voices.ExtWave] == 0 and v[voices.ExtSize + voices.ExtWave] ~= 0, true)
    check("dx7eg: TG 2 saved as it was, its waves too",
      util.same(t.ops, as_it_was.ops) and t.voice_data == as_it_was.voice_data and next(t.ops) ~= nil, true)
    menu.event("down")
    check("dx7eg: and back, off", util.same(own().ops, as_it_was.ops), true)
    for tg = 1, 2 do synth.voice_load(tg, synth.voice_bytes(tg)) end
  end)

  -- chance: a piece's number has its notes again, whoever else draws; Density leaves notes out and changes none
  each("chance", function()
    local midi = require "midi"
    local function play(density)
      local notes = {}
      local own = midi.note_on
      midi.note_on = function(ch, note, vel) notes[#notes + 1] = note return own(ch, note, vel) end
      for _, what in ipairs { "piece=668", "step=1/4", "density=" .. density } do actions.run("set:script.chance." .. what) end
      actions.run("chance")
      pump(9000, nil, function() math.random() return #notes >= 12 end)
      actions.run("chance")
      midi.note_on = own
      return notes
    end
    local a, b = play(100), play(100)
    local some = play(50)
    check("chance: it plays", #a >= 12 and #b >= 12, true)
    check("chance: the same piece", table.concat(a, " ", 1, 12), table.concat(b, " ", 1, 12))
    check("chance: stopped, silent", down(), "")
    local i = 1
    for _, note in ipairs(a) do if some[i] == note then i = i + 1 end end
    check("chance: fewer notes, none another", i > 3, true)
    -- a DAW stopped, whose clocks go on: the beat stands, and its last notes end
    config.set("tempo.source", "midi")
    actions.run("set:script.chance.density=100")
    local function clock() inject(0xF8) end
    inject(0xFA)
    actions.run("chance")
    check("chance: by a DAW's clock", pump(5000, clock, function() return down() ~= "" end), true)
    inject(0xFC)
    pump(2000, clock)
    check("chance: the DAW stopped, silent", down(), "")
    actions.run("chance")
    config.set("tempo.source", nil)
  end)

  each("lfos", function()
    local modmatrix = require "modmatrix"
    check("lfos: menu", go("/LFOs/On"), true)
    menu.event("up")                    -- On
    pump(100)
    local names = {}
    for _, t in ipairs(modmatrix.targets()) do names[#names + 1] = t[1] end
    check("lfos: the targets moved", table.concat(names, " "),
          "cutoff detune op2.gain op4.gain pan pitch_bend")
    menu.event("down")                  -- Off
    pump(50)
    check("lfos: off", #modmatrix.targets(), 0)
  end)

  each("hdmistatus", function()
    pump(300)
    local status = screen.pane("status")
    check("hdmistatus: a status pane", status ~= nil and status.kind, "text")
    check("hdmistatus: TG 1's row", status and (status:read(0, 5, 3)) or "", "1  ")
  end)
  check("hdmistatus: the setting's layout again", #screen.panes == 1 and screen.panes[1].name, "log")

  -- hdmilayout: the panels; a note in the MIDI log, a print in the Lua
  -- output; print and the setting's layout as they were after it
  local panels = require "panels"
  local function shows(name, text)            -- a row of the panel's log has text
    local panel = panels.get(name)
    local pane = panel and panel.log_pane
    if not pane then return false end
    native.test.md_test_screen_run(200, 0)        -- (a log's lines reach its cells in a frame)
    for row = 0, pane.h - 1 do
      local ok, cells = pcall(pane.read, pane, 0, row, 40)
      if ok and cells and cells:find(text, 1, true) then return true end
    end
    return false
  end
  local print_before = print
  each("hdmilayout", function()
    pump(300)
    for _, name in ipairs { "audio", "osc", "midi", "synth", "lua", "title", "menu", "stats",
                            "network", "configuration", "keyboard", "log" } do
      check("hdmilayout: panel " .. name, panels.get(name) ~= nil, true)
    end
    -- the synth's table: TG 1's row (its number, its channel)
    local synth_pane = panels.get("synth") and panels.get("synth").text_pane
    local tg1 = synth_pane and synth_pane:read(1, 4, 7) or ""
    check("hdmilayout: TG 1's row", tg1, (" 1 %4s"):format(require("channels").name(synth.get(1, "channel"))))
    local in_use = 0
    for tg = 1, synth.tg_count() do
      if synth.get(tg, "channel") ~= "off" then in_use = in_use + 1 end
    end
    local counts = synth_pane and synth_pane:read(0, 1, synth_pane.w) or ""
    check("hdmilayout: the TGs in use, of all", counts:find(("TGs %d/%d"):format(in_use,
          synth.tg_count()), 1, true) ~= nil, true)
    -- the heart: lit and unlit, beat by beat
    local stats = panels.get("stats") and panels.get("stats").text_pane
    local at, row                       -- (its square label_width 8 from the label)
    for y = 0, stats and stats.h - 1 or -1 do
      at = (stats:read(0, y, stats.w)):find("Heart", 1, true)
      if at then row = y break end
    end
    local seen, kinds = {}, 0
    if at then
      pump(4 * tempo.ms(1), function()      -- (four beats: a slow host skips frames)
        local _, a = stats:read(at + 7, row, 1)
        if not seen[a[1]] then seen[a[1]], kinds = true, kinds + 1 end
      end)
    end
    check("hdmilayout: the heart beats", kinds, 2)
    check("hdmilayout: it is a heart", at and (stats:read(at + 7, row, 1)), "\3")
    inject(0x90, 61, 67)
    inject(0xB0, 18, 29)
    inject(0x80, 61, 0)
    pump(300)
    check("hdmilayout: a note on in the MIDI log", shows("midi", "NtOn  1  C#4   67"), true)
    check("hdmilayout: a CC in the MIDI log", shows("midi", "CC18  1  29"), true)
    check("hdmilayout: the note off", shows("midi", "NtOf  1  C#4"), true)
    print("hdmilayout test")
    check("hdmilayout: print in the Lua output", shows("lua", "hdmilayout test"), true)
  end)
  -- (nothing wraps print now, logging owns it: this guards against a layout that would)
  check("hdmilayout: print as it was", print == print_before, true)
  check("hdmilayout: the setting's layout again", #screen.panes == 1 and screen.panes[1].name, "log")

  -- midi.note_on and the like take the channel 1-16
  local midi = require "midi"
  midi.note_on(1, 60, 100)
  wait_ms(30)
  check("note_on", down(), "60")
  midi.note_off(1, 60)
  wait_ms(30)
  check("note_off", down(), "")
  local _, err = midi.note_on(0, 60, 100)
  check("note_on: channel 0", err, "channel 0: not 1-16")
  _, err = midi.note_off(1, 128)
  check("note_off: note 128", err, "note 128: not 0-127")
  check("note_on: a velocity past the range", midi.note_on(1, 60, 256), true)  -- (it was a note off)
  wait_ms(30)
  check("... plays", down(), "60")
  midi.note_off(1, 60)
  wait_ms(30)

  return check.done()
end

return M
