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

local wait_ms = require("tests.pump").wait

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
       or a:match("^song") or a:match("^loop") or a == "chance" or a:match("^slide")
       or a == "metronome" or a == "euclid" or a == "phasing" then n = n + 1 end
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
  for name in path:gmatch("[^/]+") do   -- (16 columns, with the marker: as menuwalk asks of the menus' own)
    if #name > 14 then return name .. ": more than 14 letters" end
  end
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

  do                                    -- (a converter that answers, then does not)
    local i2c, fault, modmatrix = require "i2c", require "fault", require "modmatrix"
    local read, write, volts = i2c.write_read, i2c.write, 0x4000
    i2c.write_read = function(address) if address == 0x48 and volts then return { math.floor(volts / 256), volts % 256 } end return nil, "no answer" end
    i2c.write = function() return true end
    each("sensor", function()
      pump(700)
      check("sensor: half", math.abs(modmatrix.value "sensor1" - 0.5) < 0.01, true)
      volts = nil
      local n = fault.problem_count
      pump(150)
      check("sensor: gone, said once", fault.problem_count - n, 1)
    end)
    i2c.write_read, i2c.write = read, write
  end

  each("transpose", function()
    check("transpose: menu", go("/Transpose"), true)
    menu.event("up") menu.event("up")
    inject(0x90, 60, 100)
    check("transpose: up 2", down(), "62")
    check("transpose: saved with the performance", (performance.capture().scripts or {}).transpose.transpose, 2)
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
    check("autochord: menu", go("/Auto Chord"), true)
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
    go("/Chord Hold") menu.event("up")
    inject(0x90, 60, 100)
    inject(0x80, 60, 0)
    check("autochord: held", down() ~= "", true)
    go("/Auto Chord") menu.event("down")        -- (Off: its keys are not held)
    check("autochord: Off, with Hold on: let go", down(), "")
    menu.event("up")
    go("/Chord Hold") menu.event("down")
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
  each("autochord", function()
    go("/Auto Chord") menu.event("up")  -- Major
    inject(0x90, 60, 100)
    load("arpeggio")                    -- (on as it is loaded)
    inject(0x90, 60, 100)               -- struck again, not let go before: the arpeggio's now
    inject(0x80, 60, 0)                 -- let go as the arpeggio sounds it
    pump(400)
    check("arpeggio over autochord: a key struck before it was on, and again", down(), "")
    scripts.unload("arpeggio")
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
    go("/Auto Chord") menu.event("up")               -- Major
    load("chords")
    go("/Chords/Mode") menu.event("up")         -- Fixed, 1st inversion
    go("/Chords/Inversion") menu.event("up")
    inject(0x90, 60, 100)
    check("autochord, then chords: autochord's", down(), "60 64 67")
    inject(0x80, 60, 0)
    check("autochord, then chords: let go", down(), "")
    scripts.unload("chords")
    go("/Auto Chord") menu.event("down")
  end)

  each("arpeggio", function()           -- the chord itself, on a channel of its own: TG 1 moved there, which then plays that alone
    local function set(key, v) return assert(require("targets").find("script.arpeggio." .. key)).set(nil, v) end
    local channel = synth.get(1, "channel")
    set("chord_channel", 9)
    synth.set(1, "channel", 9)
    inject(0x90, 60, 100)
    inject(0x90, 64, 100)
    check("arpeggio: the chord on its channel", down(), "60 64")
    inject(0x80, 60, 0)
    check("arpeggio: a key of it let go", down(), "64")
    set("hold", true)
    inject(0x80, 64, 0)
    check("arpeggio: held", down(), "64")
    inject(0x90, 67, 100)
    check("arpeggio: the next chord in its place", down(), "67")
    set("mode", "Off")
    check("arpeggio: off, and no chord", down(), "")
    inject(0x80, 67, 0)
    set("hold", false) set("chord_channel", 0) set("mode", "Up")
    synth.set(1, "channel", channel)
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

  -- Its pitches are read from the engine's voices, as they change
  each("chiptune", function()
    local function set(key, v)          -- as its menu item sets it
      check("chiptune: set " .. key, actions.set("script.chiptune." .. key, v), true)
    end
    local function near(a, b) return math.abs(a - b) < 0.01 end
    local function text(p) return ("%g"):format(math.floor(p * 100 + 0.5) / 100) end
    local function voice(tg, note, any)         -- (any: also one let go)
      for i = 1, native.md_tg_voices(tg) do
        local v = synth.voice_info(tg, i)
        if v and v.note == note and (v.down or any and v.sounding) then return v end
      end
    end
    -- The pitches of TG tg's voice of note over some ms, each once as it comes, up to most of them
    local function pitches(tg, note, ms, most, any)
      local list = {}
      pump(ms, function()
        local v = voice(tg, note, any)
        local p = v and text(v.pitch)
        if p and p ~= list[#list] and #list < (most or 99) then list[#list + 1] = p end
      end, function() return #list >= (most or 99) end)
      return table.concat(list, " ")
    end
    local function pitch(note, tg) local v = voice(tg or 1, note, true) return v and text(v.pitch) end
    local function all_off() inject(0xB0, 120, 0) pump(20) end
    local function key(note, velocity)          -- (inject holds the script up for 30 ms, more than a frame)
      assert(native.md_midi_inject("umidi1", ffi.new("uint8_t[3]", 0x90, note, velocity), 3, 0) ~= 0)
      events.drain()
    end
    local before = performance.capture()

    -- 1. the arpeggio. Keys held: one voice, the first key's
    check("chiptune: menu", go("/Chiptune/Arpeggio/Chord"), true)
    check("chiptune: on as it is loaded", select(3, menu.shown_text()), "Held")
    inject(0x90, 60, 90)
    inject(0x90, 67, 90)
    inject(0x90, 64, 90)
    check("chiptune: one voice", down(), "60")
    local round = pitches(1, 60, 300, 7)
    check("chiptune: through the chord", ("0 4 7 0 4 7 0 4 7"):find(round, 1, true) ~= nil and #round >= 13, true)
    set("order", "Up/Down")
    round = pitches(1, 60, 300, 7)
    check("chiptune: and back", ("0 4 7 4 0 4 7 4 0 4 7"):find(round, 1, true) ~= nil and #round >= 13, true)
    set("order", "Up")
    -- its rate: a note a frame, or every third
    local function changes(ms)
      local n, last = 0, nil
      pump(ms, function()
        local v = voice(1, 60)
        if v and v.pitch ~= last then n, last = n + 1, v.pitch end
      end)
      return n
    end
    local n = changes(1000)
    check("chiptune: 50 a second", n >= 48 and n <= 52, true)
    set("step", 3)
    n = changes(1000)
    check("chiptune: a third of that", n >= 15 and n <= 19, true)
    set("step", 1)
    inject(0x80, 60, 0)                 -- the first key let go: the note goes on, with those left
    pump(100)
    check("chiptune: the first key let go", down(), "60")
    round = pitches(1, 60, 300, 5)
    check("chiptune: ... the chord without it", round == "4 7 4 7 4" or round == "7 4 7 4 7", true)
    inject(0xB0, 64, 127)               -- the pedal: it goes on with no key, and then stops
    inject(0x80, 67, 0)
    inject(0x80, 64, 0)
    check("chiptune: no key", down(), "")
    round = pitches(1, 60, 300, 5, true)
    check("chiptune: held by the pedal, both let go together", round == "4 7 4 7 4" or round == "7 4 7 4 7", true)
    inject(0xB0, 64, 0)
    all_off()
    inject(0x90, 60, 90)                -- a new chord has nothing of the last
    inject(0x90, 64, 90)
    key(60, 0)                          -- (velocity 0: let go)
    key(64, 0)
    key(62, 90)
    check("chiptune: a new chord", pitches(1, 62, 200), "0")
    inject(0x80, 62, 0)
    inject(0x90, 60, 90)                -- the same key twice, one note off
    inject(0x80, 60, 0)
    check("chiptune: the same key twice", down(), "")
    inject(0x90, 60, 90)                -- panics: another channel's, then its own
    inject(0x90, 64, 90)
    inject(0xB1, 123, 0)
    check("chiptune: another's panic", down(), "60")
    inject(0xB0, 123, 0)
    check("chiptune: All Notes Off", down(), "")
    pump(100)
    check("chiptune: ... no pitch left", pitch(60) or "0", "0")
    inject(0x80, 64, 0)
    inject(0x90, 62, 90)                -- (the keys still down are forgotten)
    check("chiptune: ... the next key alone", pitches(1, 62, 200), "0")
    inject(0x90, 65, 90)
    midi.panic()
    check("chiptune: the panic", down(), "")
    inject(0x80, 62, 0)
    inject(0x80, 65, 0)
    set("chord", "Off")
    inject(0x90, 60, 90)                -- a key from before Held, and joining since: its note off ends it
    set("chord", "Held")
    inject(0x90, 55, 90)
    inject(0x90, 60, 90)
    inject(0x80, 60, 0)
    check("chiptune: a key from before", down(), "55")
    set("chord", "Off")                 -- off with a chord held
    check("chiptune: off, held", down(), "")
    inject(0x80, 55, 0)
    set("chord", "Held")
    inject(0x90, 60, 90)
    inject(0x90, 64, 90)
    pump(30)
    apply_performance({ tg = { { channel = 1 }, { channel = "off" }, { channel = "off" }, { channel = "off" } } })
    check("chiptune: a performance is loaded", down(), "")
    inject(0x90, 62, 90)                -- (the keys still down are forgotten)
    check("chiptune: ... the next key alone", pitches(1, 62, 200), "0")
    inject(0x80, 62, 0)
    inject(0x80, 60, 0)
    inject(0x80, 64, 0)
    check("chiptune: ... let go", down(), "")
    apply_performance({ tg = { { channel = 1 }, { channel = "off" }, { channel = "off" }, { channel = "off" } },
                        scripts = { chiptune = { chord = "Minor" } } })
    inject(0x90, 60, 90)                -- one finger: each key its own, on every TG that plays it
    synth.set(2, "channel", 1)
    inject(0x90, 70, 90)
    check("chiptune: one finger", down(), "60 70")
    round = pitches(1, 60, 300, 7)
    check("chiptune: minor", ("0 3 7 0 3 7 0 3 7"):find(round, 1, true) ~= nil and #round >= 13, true)
    round = pitches(2, 70, 300, 7)
    check("chiptune: the second TG too", ("0 3 7 0 3 7 0 3 7"):find(round, 1, true) ~= nil and #round >= 13, true)
    synth.set(2, "channel", "off")
    set("chord_channel", 2)             -- another channel's keys only
    inject(0x90, 64, 90)
    check("chiptune: Channel", pitches(1, 64, 100), "0")
    all_off()
    set("chord_channel", 0)
    -- a TG with a tuning: the keys' own pitches (the third 14 cents flat, as 5/4)
    local tuning = require "tuning"
    local hz = tuning.equal()
    for k = 4, 127, 12 do hz[k] = hz[k] * 2 ^ (-14 / 1200) end
    pump(1100)                          -- (tunings are looked at once a second)
    tuning.set(1, hz)
    set("chord", "Major")
    inject(0x90, 60, 90)
    round = pitches(1, 60, 300, 7)
    check("chiptune: the tuning's third", round:find("3.86", 1, true) ~= nil and not round:find("4", 1, true), true)
    tuning.clear(1)
    all_off()
    pump(1100)
    set("chord", "Off")

    -- 2. ornaments: hard notes have Accent's, and a note off in the middle of one ends the note
    inject(0x90, 60, 99)
    check("chiptune: a soft note", pitches(1, 60, 200), "0")
    inject(0x80, 60, 0)
    all_off()
    key(60, 100)
    check("chiptune: a hard one", pitches(1, 60, 200), "12 -12 -5 0")
    inject(0x80, 60, 0)
    all_off()
    set("shape", "Fifth")
    key(60, 50)
    check("chiptune: Shape", pitches(1, 60, 200), "7 0")
    key(60, 50)                -- struck again: again
    check("chiptune: struck again", voice_of(60) ~= nil and pitches(1, 60, 200):sub(-3), "7 0")
    inject(0x80, 60, 0)
    all_off()
    key(60, 110)
    inject(0x80, 60, 0)
    check("chiptune: let go in an ornament", down(), "")
    pump(200)
    check("chiptune: ... no pitch left", pitch(60) or "0", "0")
    set("shape_channel", 2)
    inject(0x90, 60, 110)
    check("chiptune: another channel's ornaments", pitches(1, 60, 100), "0")
    inject(0x80, 60, 0)
    all_off()
    set("shape_channel", 0)
    set("shape", "Off")
    set("accent", "Off")
    inject(0x90, 60, 127)
    check("chiptune: no accent", pitches(1, 60, 100), "0")

    -- 3. slides, by their actions, on the notes held: linear, and the end is exact
    local function run(name, ms)        -- the first pitch, the last, and whether it went one way
      actions.run(name)
      local first, last, up, down_ = nil, nil, true, true
      pump(ms, function()
        local v = voice(1, 60, true)
        if not v then return end
        first = first or v.pitch
        if last and v.pitch < last then up = false end
        if last and v.pitch > last then down_ = false end
        last = v.pitch
      end)
      return first, last, up, down_
    end
    local first, last, up, falls = run("slide_up", 300)
    check("chiptune: slide_up", near(first, -12) and near(last, 0) and up, true)
    set("range", 7)
    first, last, up, falls = run("slide_down", 300)
    check("chiptune: slide_down", near(first, 7) and near(last, 0) and falls, true)
    set("time", 400)
    run("slide_up", 200)
    n = voice(1, 60).pitch
    check("chiptune: Time, half way", n > -4.5 and n < -2.5, true)
    set("time", 200)
    pump(300)
    first, last, up, falls = run("slide_fall", 100)
    check("chiptune: slide_fall, half way it is still held", down(), "60")
    pump(150)
    check("chiptune: slide_fall lets it go", down(), "")
    check("chiptune: slide_fall, down", falls and (pitch(60) == nil or near(tonumber(pitch(60)), -7)), true)
    inject(0x80, 60, 0)
    all_off()
    check("chiptune: a fall of nothing", (actions.run("slide_fall")), false)
    actions.run("slide_up")             -- with none held: the next note
    key(60, 90)
    check("chiptune: armed", pitches(1, 60, 300):match("^%-%d+") ~= nil, true)
    check("chiptune: ... and there", pitch(60), "0")
    inject(0x80, 60, 0)
    inject(0x90, 60, 90)
    check("chiptune: armed once", pitches(1, 60, 100), "0")
    actions.run("slide_fall")           -- let go as it falls
    pump(40)
    inject(0x80, 60, 0)
    check("chiptune: let go in a fall", down(), "")
    pump(300)
    set("chord", "Held")                -- a fall takes the chord with it; the next key begins another
    inject(0x90, 60, 90)
    inject(0x90, 64, 90)
    actions.run("slide_fall")
    pump(300)
    check("chiptune: a chord falls", down(), "")
    inject(0x90, 67, 90)
    check("chiptune: ... the next key", down(), "67")
    inject(0x80, 60, 0) inject(0x80, 64, 0) inject(0x80, 67, 0)
    check("chiptune: ... let go", down(), "")
    all_off()

    -- 4. the arpeggio over octaves
    set("chord", "Major")
    set("octaves", 2)
    key(60, 90)
    check("chiptune: two octaves", pitches(1, 60, 400, 8), "0 4 7 12 16 19 0 4")
    set("octaves", 3)
    set("order", "Down")
    all_off()
    key(60, 90)
    check("chiptune: three, down", pitches(1, 60, 400, 10), "31 28 24 19 16 12 7 4 0 31")
    set("octaves", 1)
    set("order", "Up")
    set("chord", "Off")
    all_off()

    -- 5. vibrato: straight for Delay, then up and down, Speed times a second
    set("vibrato", 100)
    set("vibrato_delay", 200)
    set("vibrato_speed", 5)
    key(60, 90)
    check("chiptune: vibrato, straight at first", pitches(1, 60, 180), "0")
    pump(40)
    local function wobble(ms)           -- the lowest and highest pitch, and how often it went up through 0
      local low, high, ups, was = 0, 0, 0, 0
      pump(ms, function()
        local v = voice(1, 60, true)
        if not v then return end
        low, high = math.min(low, v.pitch), math.max(high, v.pitch)
        if v.pitch > 0.01 and was < -0.01 then ups = ups + 1 end
        if math.abs(v.pitch) > 0.01 then was = v.pitch end
      end)
      return low, high, ups
    end
    local low, high, ups = wobble(1000)
    check("chiptune: vibrato, Depth", low >= -1 and low < -0.7 and high <= 1 and high > 0.7, true)
    check("chiptune: vibrato, Speed", ups >= 4 and ups <= 6, true)
    set("time", 100)
    actions.run("slide_up")             -- a slide, and straight again after it
    pump(130)
    check("chiptune: vibrato, straight after a slide", pitches(1, 60, 140), "0")
    low, high = wobble(400)
    check("chiptune: vibrato, and on", low < -0.7 and high > 0.7, true)
    set("vibrato", 0)
    pump(30)
    check("chiptune: vibrato off", pitch(60), "0")
    set("time", 200)
    set("chord", "Octave")              -- over an arpeggio
    set("vibrato", 100)
    pump(300)
    low, high = wobble(600)
    check("chiptune: vibrato over an arpeggio", low < -0.5 and high > 12.5 and high <= 13, true)
    set("vibrato_channel", 2)
    pump(30)
    check("chiptune: vibrato, Channel", ("0 12 0 12"):find(pitches(1, 60, 100, 3), 1, true) ~= nil, true)
    set("vibrato_channel", 0)
    set("vibrato", 0)
    set("chord", "Off")
    all_off()

    -- 6. stutter. The gains of the note as they change ("-": it is let go), and when the first came (ms)
    local function gains(note, ms)
      local list, t0, first = {}, sched.now(), nil
      pump(ms, function()
        local v = voice(1, note)
        local g = v and text(v.gain) or "-"
        if g ~= list[#list] then list[#list + 1] = g end
        if v and not first then first = (sched.now() - t0) / 1000 end
      end)
      return table.concat(list, " "), first
    end
    set("stutter", "Half")
    key(60, 90)
    check("chiptune: stutter", gains(60, 150), "1 0 1 0")
    set("stutter", "Off")               -- (in the middle of a silence)
    pump(30)
    check("chiptune: stutter off, as loud as it was", gains(60, 100), "1")
    set("stutter", "Half")
    pump(30)
    pump(200, nil, function() return voice(1, 60).gain == 0 end)
    inject(0xB0, 64, 127)               -- let go in a silence, held by the pedal: it goes round
    key(60, 0)
    local heard = {}
    pump(200, function() local v = voice(1, 60, true) if v then heard[text(v.gain)] = true end end)
    check("chiptune: stutter, held by the pedal", heard["1"] and heard["0"], true)
    set("stutter", "Off")
    pump(30)
    check("chiptune: stutter off, held by the pedal", voice(1, 60, true).gain, 1)
    inject(0xB0, 64, 0)
    all_off()
    set("stutter", "Half")
    key(60, 90)
    pump(200, nil, function() return voice(1, 60).gain == 0 end)
    set("chord", "Held")                -- (all that is followed is left: so in a silence too)
    check("chiptune: stutter, left in a silence", voice(1, 60).gain, 1)
    set("chord", "Off")
    set("stutter_channel", 2)
    all_off()
    key(60, 90)
    check("chiptune: stutter, Channel", gains(60, 100), "1")
    set("stutter_channel", 0)
    set("stutter", "Off")
    all_off()

    -- 7. echoes: notes of the script's own, so every way that one could hang
    set("echo", 2)
    set("echo_time", 100)
    set("accent", "Kabloop")
    local function short(note)          -- a note of 60 ms
      key(note, 110)
      pump(60)
      key(note, 0)
    end
    local function sounding(gain)       -- until the echo that loud sounds
      return pump(400, nil, function() local v = voice(1, 60) return v ~= nil and near(v.gain, gain) end)
    end
    short(60)
    local got, first = gains(60, 500)
    check("chiptune: two echoes", got, "- 0.5 - 0.25 -")
    check("chiptune: ... Time after the note", first ~= nil and first > 30 and first < 55, true)
    short(60)
    sounding(0.5)
    check("chiptune: an echo has no ornament", pitches(1, 60, 50), "0")
    all_off()
    key(60, 90)                         -- a long note: none while it is down, then the last of it
    check("chiptune: a long note", gains(60, 300), "1")
    key(60, 0)
    got = gains(60, 130)
    check("chiptune: ... let go", got == "0.5 0.25" or got == "- 0.5 0.25", true)
    check("chiptune: ... and its end", gains(60, 200), "0.25 -")
    short(60)                           -- struck again with an echo due
    key(60, 90)
    check("chiptune: struck with an echo due", gains(60, 400), "1")
    key(60, 0)
    all_off()
    for _, gain in ipairs { 0.5, 0.25 } do      -- struck again as one sounds
      short(60)
      check("chiptune: echo " .. gain, sounding(gain), true)
      key(60, 90)
      check("chiptune: struck as it sounds", gains(60, 400), "1")
      key(60, 0)
      set("echo", 0)
      check("chiptune: ... let go", gains(60, 200), "-")
      set("echo", 2)
    end
    short(60)                           -- a stray note off as one sounds
    sounding(0.5)
    key(60, 0)
    check("chiptune: a stray note off", gains(60, 400), "- 0.25 -")
    local ways = {                      -- what ends them, due or sounding
      { "All Notes Off", function() inject(0xB0, 123, 0) end },
      { "the panic", function() midi.panic() end },
      { "turned off", function() set("echo", 0) end },
      { "another Channel", function() set("echo_channel", 2) end },
      { "a performance", function()
        apply_performance({ tg = { { channel = 1 }, { channel = "off" }, { channel = "off" }, { channel = "off" } },
          scripts = { chiptune = { chord = "Off", echo = 2, echo_time = 100 } } })
      end },
    }
    for _, way in ipairs(ways) do
      for _, sounds in ipairs { false, true } do
        short(60)
        if sounds then sounding(0.5) end
        way[2]()
        check("chiptune: echoes, " .. way[1] .. (sounds and ", sounding" or ", due"), gains(60, 400), "-")
        set("echo", 2)
        set("echo_channel", 0)
      end
    end
    set("echo_channel", 2)
    short(60)
    check("chiptune: echoes, Channel", gains(60, 300), "-")
    set("echo_channel", 0)
    short(60)                           -- the TG goes to another channel as one sounds
    sounding(0.5)
    synth.set(1, "channel", 3)
    check("chiptune: echoes, the TG's channel", gains(60, 400), "-")
    synth.set(1, "channel", 1)
    inject(0xB0, 64, 127)               -- the pedal holds them as it holds notes, no longer
    short(60)
    pump(400)
    inject(0xB0, 64, 0)
    local kept = 0
    for i = 1, native.md_tg_voices(1) do
      local v = synth.voice_info(1, i)
      if v.down or v.sustained then kept = kept + 1 end
    end
    check("chiptune: echoes and the pedal", kept, 0)
    set("chord", "Held")                -- a chord's echo is the chord, and a new chord leaves it
    key(60, 90)
    key(64, 90)
    key(67, 90)
    pump(100)
    key(60, 0) key(64, 0) key(67, 0)
    sounding(0.5)
    round = pitches(1, 60, 80, 3)
    check("chiptune: a chord's echo", round == "0 4 7" or round == "4 7 0" or round == "7 0 4", true)
    key(50, 90)
    check("chiptune: ... a new chord meanwhile", pitches(1, 50, 300), "0")
    key(50, 0)
    pump(400)
    check("chiptune: ... all let go", down(), "")
    actions.run("slide_fall")
    short(60)                           -- a slide is for keys, not for echoes
    sounding(0.5)
    check("chiptune: a fall of an echo alone", (actions.run("slide_fall")), false)
    all_off()
    set("chord", "Off")

    -- no garbage: a chord's steps, and notes with an ornament, a slide, vibrato, stutter and an echo
    set("accent", "Kabloop")
    set("each_note", "Up")
    set("frames", 200)
    set("octaves", 2)
    set("vibrato", 50)
    set("vibrato_delay", 0)
    set("stutter", "Tremolo")
    set("echo", 1)
    set("echo_time", 60)
    local on, off = ffi.new("uint8_t[3]", 0x90, 60, 110), ffi.new("uint8_t[3]", 0x80, 60, 0)
    local function own(point)
      for _, e in ipairs(hooks.lists[point]) do if e.owner == "chiptune" then return e.fn end end
    end
    local after, tick = own "midi.after", own "tick"
    local real, now = sched.now, sched.now()    -- (time by the test's own count: the clock's number is made anew
    sched.now = function() return now end       -- each time it is read)
    local function steps()
      for i = 1, 6400 do
        if i % 64 == 1 then after("umidi1", on, 3, 0) elseif i % 64 == 40 then after("umidi1", off, 3, 0) end
        now = now + 5000
        tick()
      end
    end
    set("chord", "Major")
    local made = require("tests.pump").garbage(steps)
    sched.now = real
    log(("chiptune: 6400 steps, 100 notes: %.1f KB of garbage"):format(made))
    check("chiptune: no garbage", made < 8, true)
    after("umidi1", off, 3, 0)
    all_off()
    set("each_note", "Off")
    set("chord", "Held")
    apply_performance(before)
    set("echo", 1)
    set("echo_time", 1000)
    key(72, 90)                         -- unloaded with an echo sounding, and a chord held
    pump(1000)
    key(72, 0)
    pump(100)
    check("chiptune: an echo as it goes", down(), "72")
    inject(0x90, 60, 90)
    inject(0x90, 64, 90)
  end)
  inject(0x80, 60, 0)
  inject(0x80, 64, 0)

  -- Chord Hold: the chord goes on until the next key
  each("autochord", function()
    go("/Auto Chord") menu.event("up")               -- Major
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
    go("/Auto Chord") menu.event("down")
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

  -- looper and chance with a sequencer whose clock goes with its Stop, and comes a little after its Start
  each("looper", function()
    local struck = {}
    hooks.on("midi.note_on", function(_, note, _, m)
      if m and m.device == "looper" then struck[#struck + 1] = ("%d@%.0f"):format(note, tempo.beat()) end
    end, { order = -200 })
    local function heard()
      local s = table.concat(struck, " ")
      struck = {}
      return s
    end
    local next_clock
    local function send(status, d1, d2) tempo.midi_in(status, tonumber(native.md_clock_us()) % 2 ^ 32, d1, d2, "daw") end
    local function clock()
      local now = tonumber(native.md_clock_us())
      if next_clock and now >= next_clock then
        next_clock = math.max(next_clock + 60e6 / 300 / 24, now - 20000)
        send(0xF8)
      end
    end
    local function goes(status)
      send(status)
      pump(15)
      next_clock = tonumber(native.md_clock_us())
    end
    local function stops()
      next_clock = nil
      send(0xFC)
    end
    local function to_beat(b) return pump(20000, clock, function() return tempo.beat() >= b end) end
    local function press(note) inject(0x90, note, 100) inject(0x80, note, 0) end
    config.set("tempo.source", "auto")
    go("/Looper/Bars") menu.event("down")       -- 1 bar
    goes(0xFA)
    to_beat(1)
    actions.run("loop")
    to_beat(3.9)
    press(60)                                   -- (a little early: on the 1)
    to_beat(6)
    press(62)
    to_beat(9.3)
    heard()
    -- Stop: silent, though the beat goes on; Start: from the top, its first note too, once
    stops()
    pump(1200)
    check("looper: a sequencer's Stop holds it", heard(), "")
    goes(0xFA)
    to_beat(3)
    check("looper: Start: its first note too, once", heard(), "60@0 62@2")
    -- Song Position and Continue: on the bar
    to_beat(5.3)
    stops()
    pump(700)
    heard()
    send(0xF2, 32, 0)                           -- (sixteenth 32: beat 8)
    goes(0xFB)
    to_beat(11)
    check("looper: Song Position and Continue: on the bar", heard(), "60@8 62@10")
    -- what is played while it stands is not in it; a recording waits
    actions.run("loop")                         -- (overdub)
    stops()
    press(70)
    pump(100)
    local layer = false
    for _, e in ipairs(performance.capture().scripts.looper.loops[1]) do layer = layer or type(e) == "table" and e[2] == 70 end
    check("looper: a key while it stands is not in it", layer, false)
    goes(0xFB)
    pump(100, clock)
    actions.run("loop_clear")
    actions.run("loop")
    to_beat(tempo.next() + 0.1)
    press(64)
    stops()
    heard()
    pump(2000)
    check("looper: a recording stands too", heard(), "")
    actions.run("loop_clear")
    config.set("tempo.source", nil)
    pump(600)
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
    -- (another track cleared while it is overdubbed, a key down: a save has the loop still, and the key let go)
    inject(0x90, 67, 100)
    actions.run("loop_next") actions.run("loop_clear")
    for _ = 1, 3 do actions.run("loop_next") end
    local kept = (performance.capture().scripts.looper or {}).loops
    local offs = 0
    for i, e in ipairs(kept and kept[1] or {}) do if i > 1 and e[2] == 67 and e[3] == 0 then offs = offs + 1 end end
    check("looper: saved while overdubbing", offs, 1)
    inject(0x80, 67, 0)
    inject(0x80, 64, 0)
    actions.run("loop")                 -- playing
    local now = tempo.beat()
    pump(3000, nil, function() return tempo.beat() >= now + 4.1 end)
    local n64 = 0
    for _, note in ipairs(heard) do if note == 64 then n64 = n64 + 1 end end
    table.sort(heard)
    actions.run("loop")                 -- (overdub again: a save has what was played in it so far)
    inject(0x90, 65, 100) inject(0x80, 65, 0)
    local layer = false
    for _, e in ipairs(performance.capture().scripts.looper.loops[1]) do layer = layer or type(e) == "table" and e[2] == 65 end
    check("looper: a layer still being overdubbed is saved", layer, true)
    actions.run("loop")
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
    tempo.set_time_signature("3/4")             -- (a bar of 3 beats, from a line of those)
    actions.run("loop")
    start = tempo.next()
    pump(2000, nil, function() return tempo.beat() >= start + 0.25 end)
    inject(0x90, 60, 100)
    pump(100)
    inject(0x80, 60, 0)
    pump(3000, nil, function() return tempo.beat() >= start + 3 + 0.05 end)
    local waltz = performance.capture().scripts.looper.loops
    check("looper: a bar of 3/4", waltz and waltz[1][1], 3)
    actions.run("loop_clear")
    tempo.set_time_signature("4/4")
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
    local function offbeats(free, by)   -- how far 60 comes from where its 3 beats have it, after a jump of 7.3 back (or by)
      set("free=" .. tostring(free))
      local at = {}
      local function wait()
        heard = {}
        pump(5000, nil, function() for _, x in ipairs(heard) do if x == 60 then return true end end end)
        at[#at + 1] = beat()
        pump(100)
      end
      wait()
      off = off + (by or -7.3)
      wait()
      local d = (at[2] - at[1]) % 3
      return math.min(d, 3 - d)
    end
    check("looper: Free keeps its place through a jump", offbeats(true) < 0.15, true)
    check("looper: not free, it goes by the beat", offbeats(false) > 0.5, true)
    check("looper: Free, the main loop held up for 1.3 beats: no jump", offbeats(true, 1.3) > 0.5, true)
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
    -- as the settings come ("auto"), a sequencer whose clock goes with its Stop: still silent, though the beat goes on
    pump(tempo.ClockTimeout + 200)
    config.set("tempo.source", "auto")
    inject(0xFA)
    actions.run("loop_all")
    pump(5000, function() inject(0xF8) end, function() return down() == "67" end)
    inject(0xFC)
    pump(100)
    local after = #heard
    pump(tempo.ClockTimeout + 1500)
    check("looper: a Stop and its clock gone: silent", #heard - after .. " " .. down(), "0 ")
    actions.run("loop")
    check("looper: ... till Loop is pressed", pump(5000, nil, function() return down() == "67" end), true)
    actions.run("loop_all")
    config.set("tempo.source", nil)
    -- two players, each with a TG for their own keyboard: the loop plays what each played on it, and nothing on the other's
    scriptdata.set({})
    scriptdata.apply()
    for track = 1, 2 do set("track=" .. track) actions.run("loop_clear") end
    local was = {}
    for tg = 1, 3 do was[tg] = { synth.get(tg, "channel"), synth.get(tg, "device") } synth.set(tg, "channel", 1) end
    synth.set(1, "device", "left") synth.set(2, "device", "right") synth.set(3, "device", "umidi9")
    local native = require "native"
    local keys, pedals = require("ffi").new("unsigned[1]"), require("ffi").new("unsigned[1]")
    local function held(all)
      local t = {}
      for tg = 1, 3 do native.md_tg_voice_count(tg, keys, pedals) t[tg] = keys[0] end
      return table.concat(t, " ")
    end
    local function round() -- the most keys that are down on each in a round
      local most = { 0, 0, 0 }
      local from = tempo.beat()
      pump(3000, nil, function()
        for tg = 1, 3 do native.md_tg_voice_count(tg, keys, pedals) most[tg] = math.max(most[tg], keys[0]) end
        return tempo.beat() >= from + 4.5
      end)
      return table.concat(most, " ")
    end
    set("track=1") set("beats=4")
    actions.run("loop")
    local bar = math.ceil(tempo.beat() / 4) * 4
    pump(3000, nil, function() return tempo.beat() >= bar + 0.5 end)
    midi.input("left", 0x90, 60, 100) midi.input("right", 0x90, 60, 90) midi.input("right", 0x90, 67, 90)
    pump(60)
    midi.input("right", 0x80, 60, 0)
    check("looper: two keyboards' keys", held(), "1 1 0")
    pump(60)
    midi.input("left", 0x80, 60, 0) midi.input("right", 0x80, 67, 0)
    pump(3000, nil, function() return tempo.beat() >= bar + 4.05 end)
    check("looper: two keyboards, each its own TG", round(), "1 2 0")
    local both = performance.capture().scripts.looper.loops
    check("looper: and kept so", table.concat(both[1].from or {}, " "), "left right")
    pump(3000, nil, function() return held() ~= "0 0 0" end)
    actions.run("loop_stop")
    check("looper: two keyboards, stopped", held(), "0 0 0")
    scriptdata.set({ looper = { loops = both } })
    scriptdata.apply()
    actions.run("loop_all")
    check("looper: two keyboards, loaded", round(), "1 2 0")
    config.set("midi.notes_off_by_device", true)
    midi.input("umidi9", 0xB0, 123, 0)
    check("looper: another's All Notes Off, loaded", round(), "1 2 0")
    midi.input("left", 0xB0, 123, 0)
    config.set("midi.notes_off_by_device", nil)
    check("looper: its own, loaded", round(), "0 0 0")
    -- (one saved before loops had their inputs: as it was, for the TGs that hear any)
    both = { { 4, { 0.5, 60, 100, 1 }, { 1, 60, 0, 1 }, { 2, 64, 100, 1, 1 }, { 3, 64, 0, 1, "left" } } }
    scriptdata.set({ looper = { loops = both } })
    scriptdata.apply()
    synth.set(2, "device", "")
    actions.run("loop_all")
    check("looper: one saved without its inputs", round(), "0 1 0")
    actions.run("loop_all")
    for tg = 1, 3 do synth.set(tg, "channel", was[tg][1]) synth.set(tg, "device", was[tg][2]) end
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
    -- a performance without loops, loaded as they play: they stop, and are not saved with it; undone (its
    -- capture before put back), they are there
    local before, without = performance.capture(), performance.capture()
    without.scripts.looper.loops = nil
    local function idle() pump(5000, nil, function() return not performance.busy() end) end
    performance.apply_table(without)
    idle()
    heard = {}
    pump(1000)
    check("looper: a performance with no loops: silent", #heard .. " " .. down(), "0 ")
    check("looper: and none saved with it", (performance.capture().scripts.looper or {}).loops, nil)
    performance.apply_table(before)
    idle()
    local back = (performance.capture().scripts.looper or {}).loops
    check("looper: undone, they are there", back and #back, 2)
    actions.run("loop_all")
    scriptdata.set(data)
    for track = 1, 2 do set("track=" .. track) actions.run("loop_clear") end
    set("free=false") set("track=1") set("beats=0")
    check("looper: nothing kept", (performance.capture().scripts.looper or {}).loops, nil)
    -- Clear in the menu asks, for a loop that is there
    local function shows(path)
      menu.dismiss()
      if path then go(path) end
      return table.concat({ select(2, menu.shown_text()) }, " ")
    end
    actions.run("loop")
    go("/Looper/Clear") menu.event("select")
    check("looper: Clear asks", shows():match("Clear loop 1%?.*"), "Clear loop 1? No")
    menu.event("select")
    check("looper: Clear, No: kept", shows("/Looper/Loop"):match("Empty"), nil)
    go("/Looper/Clear") menu.event("select") menu.event("up") menu.event("select")
    check("looper: Clear, Yes: gone", shows("/Looper/Loop"):match("Empty"), "Empty")
    go("/Looper/Clear") menu.event("select")
    check("looper: Clear, with none: nothing to ask", shows():match("Clear loop"), nil)
    menu.event("home")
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
    actions.run("song_prev") idle()
    actions.run("song_prev") idle()
    go("/Set List")
    menu.event "up" menu.event "up"     -- (two clicks at once: the second is not the message's)
    idle()
    check("setlist: two clicks, two songs on", performance.current(), there[2])
    -- a list that is there and cannot be read is not written over
    local datafile = require "datafile"
    local before, read_file = datafile.read(SetList), datafile.read
    datafile.read = function(path) if path == SetList then return nil, "made up" end return read_file(path) end
    actions.run("song_prev") idle()
    actions.run("song_add")
    pump(300)
    datafile.read = read_file
    check("setlist: one that cannot be read is left alone", datafile.read(SetList), before)
    actions.run("song_next") idle()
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
    -- a list with a song more is sent while one is on; a song that does not load, then another load
    f = io.open(SetList, "wb")
    f:write(("return { { bank = %d, perf = %d }, { bank = %d, perf = %d }, { bank = %d, perf = %d }, { bank = %d, perf = %d } }\n")
      :format(bank, there[2], bank, current, bank, there[1], bank, there[2]))
    f:close()
    hooks.run("file.changed", SetList, "write")
    check("setlist: a list sent: the song that is on", shown(), "3/4")
    local select = performance.select
    performance.select = function(_, done) if done then done(nil, "made up") end return true end
    actions.run("song_next")
    performance.select = select
    performance.select(current)
    idle()
    check("setlist: a song that did not load, then another: where that is", shown(), "2/4")
  end)
  -- the performance that plays put at the end of the list: the file as it was, and a line more
  local datafile = require "datafile"
  performance.select(there[1])
  idle()
  local ours = ("{ bank = %d, perf = %d, name = %q }"):format(bank, there[1], performance.name())
  local function add(text)
    os.remove(SetList)
    if text then
      local file = io.open(SetList, "wb")
      file:write(text)
      file:close()
    end
    hooks.run("file.changed", SetList, "write")
    local said
    local message = menu.message
    menu.message = function(...) said = table.concat({ ... }, "|", 1, 3) end
    actions.run("song_add")
    pump(5000, nil, function() return said end)
    menu.message = message
    return datafile.read(SetList), said
  end
  each("setlist", function()
    local text, said = add(nil)
    check("setlist: added, with no list yet", text, "return {\n  " .. ours .. ",\n}\n")
    check("setlist: and said", said, "Set List|Added|1: " .. performance.name())
    text, said = add(text)
    check("setlist: the last song again: refused", said, "|Not added|Is the last")
    local first = ("{ bank = %d, perf = %d }"):format(bank, current)
    text = add("return { " .. first .. " }")
    check("setlist: added to a list on one line", text, "return { " .. first .. ", " .. ours .. " }")
    check("setlist: the one before beside it", datafile.read(SetList .. ".bak"), "return { " .. first .. " }")
    text = add("-- the gig {x}\nreturn {\n  " .. first .. ", -- loud!\n}\n-- end }\n")
    check("setlist: comments stay", text, "-- the gig {x}\nreturn {\n  " .. first .. ", -- loud!\n  " .. ours .. ",\n}\n-- end }\n")
    text = add("-- the gig {x}\nreturn {\n  " .. first .. ", -- loud!\n}\n")
    check("setlist: a comment after the last song", text and text:find("-- the gig {x}\nreturn {\n  " .. first .. ", -- loud!", 1, true) ~= nil
          and #datafile.run(text, "list", {}), 2)
    local code = "local t = {}\nfor i = 1, 3 do t[i] = " .. first .. " end\nreturn t\n"
    text, said = add(code)
    check("setlist: a list made by code: refused", said, "|Not added|File has code")
    check("setlist: and as it was", text, code)
    check("setlist: in the Performance menu", go("/Performance/Add to Setlist"), true)
  end)
  os.remove(SetList .. ".bak")
  main.settled = settled
  performance.select(current)
  idle()
  os.remove(SetList)
  os.remove(Place)

  -- Performance > Scripts, Always: there whatever performance plays, and the performance's own as before
  do
    local scripts, config = require "scripts", require "config"
    local name
    for _, x in ipairs(scripts.library()) do if x == "transpose" or x == "setlist" then name = name or x end end
    local was, need = config.get("lua.always_load"), performance.load_scripts
    local asleft = require "asleft"             -- (what the menus keep, in a file of the test's: the next test starts without)
    local file = asleft.File
    asleft.File = "SD:/test-examples-asleft.lua"
    os.remove(asleft.File)
    asleft.start()
    check("always: one in the library", name ~= nil, true)
    if name then
      check("always: its item", go("/Performance/Scripts/" .. name), true)
      menu.event("up")
      check("always: On", select(3, menu.shown_text()) .. tostring(scripts.is_loaded(name)), "Ontrue")
      performance.select(there[1])
      idle()
      check("always: On goes with the performance", scripts.is_loaded(name), false)
      go("/Performance/Scripts/" .. name)
      menu.event("up")
      local on = scripts.loaded[name]
      menu.event("up")
      check("always: Always", select(3, menu.shown_text()) .. tostring(scripts.loaded[name] == on), "Alwaystrue")
      check("always: not the performance's", performance.load_scripts, "")
      performance.select(current)
      idle()
      check("always: there with the next performance", scripts.loaded[name] == on, true)
      go("/Performance/Scripts/" .. name)
      menu.event("down")
      menu.event("down")
      check("always: Off", select(3, menu.shown_text()) .. tostring(scripts.is_loaded(name)), "Offfalse")
      config.set("lua.always_load", was)
      performance.set_load_scripts(need)
    end
    os.remove(asleft.File)
    asleft.File = file
    asleft.start()
  end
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
    -- a TG that plays another synth keeps its voice, here and in a save
    local other
    for _, c in ipairs(require("cores").list) do if c.Name ~= "dexed" then other = other or c.Name end end
    if other then synth.play_synth(2, other) end
    local theirs = own().voice_data
    menu.event("up")
    check("dx7eg: another synth's voice saved as it was", util.same(own().voice_data, theirs), true)
    menu.event("down")
    if other then
      synth.play_synth(2, "dexed")
      check("dx7eg: and not its own TG", (function()
        synth.play_synth(1, other)
        local is = util.copy(performance.capture().tg[1].core)
        menu.event("up")
        local same = util.same(is, performance.capture().tg[1].core)
        menu.event("down")
        synth.play_synth(1, "dexed")
        return same
      end)(), true)
    end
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
    -- (one of its own choosing, kept: Keep puts the number that played into Piece)
    local cfg = require("scriptdata").find("chance")
    actions.run("set:script.chance.piece=0")
    actions.run("chance")
    local played = select(3, menu.message_text()):match("%d+")
    check("chance: a new one leaves Piece at New", cfg.piece, 0)
    check("chance: Keep is there", go("/Chance/Keep"), true)
    menu.event("select")
    check("chance: Keep", tostring(cfg.piece), played)
    actions.run("chance")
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

  -- chance: its note's end is not a player's, who holds the same key once it is stopped
  each("chance", function()
    for _, what in ipairs { "low=60", "high=60", "density=100", "step=4", "piece=7" } do actions.run("set:script.chance." .. what) end
    actions.run("chance")
    pump(9000, nil, function() return down() == "60" end)
    actions.run("chance")
    inject(0x90, 60, 100)
    local from = tempo.beat()
    pump(20000, nil, function() return down() == "" or tempo.beat() > from + 16.5 end)
    check("chance: stopped, a player's key stays", down(), "60")
    inject(0x80, 60, 0)
  end)

  -- The scripts that play in time, at 300 bpm: what they struck, by the beat it is due
  local scriptdata = require "scriptdata"
  local function put(name, t)
    local cfg = scriptdata.find(name)
    for key, v in pairs(t) do check(name .. ": " .. key, scriptdata.put(cfg, key, v), true) end
    return cfg
  end
  local struck = {}
  local function listening(body)
    local on = midi.note_on
    midi.note_on = function(ch, note, vel, delay)
      struck[#struck + 1] = { beat = tempo.beat() + (delay or 0) / tempo.ms(1), ch = ch, note = note, vel = vel }
      return on(ch, note, vel, delay)
    end
    struck = {}
    tempo.set_bpm(300)
    local ok, err = pcall(body)
    midi.note_on = on
    tempo.stop()
    tempo.set_bpm(120)
    if not ok then error(err, 0) end
  end
  -- (on the grid, to 4 ms: the two clocks looked at are not one, and QEMU on a busy computer was 2.1 off)
  local function on_grid(step, from)
    for i = from or 1, #struck do
      local k = struck[i].beat / step
      if math.abs(k - math.floor(k + 0.5)) * tempo.ms(step) > 4 then return ("%d: %.4f"):format(i, struck[i].beat) end
    end
    return true
  end

  local click = require "click"
  each("metronome", function()
    local play, clicks = click.play, {}
    click.play = function(hz, db, ms, delay)
      clicks[#clicks + 1] = { beat = tempo.beat() + delay / tempo.ms(1), hz = hz, db = db }
      return play(hz, db, ms, delay)
    end
    local ok, err = pcall(function()
      tempo.set_bpm(300)
      put("metronome", { count_in = 2, clicks = 2, level = -12 })
      tempo.start()
      pump(300)                         -- (into the first bar: it begins with the next)
      actions.run("metronome")
      check("metronome: the menu", go("/Metronome/Play"), true)
      check("metronome: on", select(3, menu.shown_text()), "Press: stop")
      native.md_audio_peak(1, 1)
      pump(4000, nil, function() return tempo.beat() > 13 end)
      check("metronome: heard, with no TG", native.md_audio_peak(1, 1) > 0.1, true)
      check("metronome: two bars, then off", #clicks, 16)
      go("/Metronome/Play")
      check("metronome: off", select(3, menu.shown_text()), "Press: play")
      local good = true
      for i, c in ipairs(clicks) do
        good = good and math.abs(c.beat - (4 + (i - 1) / 2)) < 0.02 and c.hz == ((i % 8 == 1) and 2000 or 1200)
          and c.db == (i % 2 == 1 and -12 or -21)
      end
      check("metronome: on the beat, the bar's first higher", good, true)
    end)
    click.play = play
    tempo.stop()
    tempo.set_bpm(120)
    if not ok then error(err, 0) end
    put("metronome", { count_in = 0, clicks = 1, level = -18 })
  end)
  check("click: refused", click.play(5) == nil and click.play(1000, 0, 0) == nil and click.play(0 / 0) == nil, true)
  do
    local n = 0
    while click.play(3000, -60, 20, 200) and n < 100 do n = n + 1 end
    check("click: 16 at once", n, 16)
    pump(500)
    check("click: and free again", click.play(3000, -60, 1), true)
  end

  each("euclid", function() listening(function()
    put("euclid", { step = "1/4", hits2 = 2, steps2 = 5, note2 = 50, channel2 = 1, rotate2 = 1 })
    actions.run("euclid")
    tempo.start()
    struck = {}
    pump(5000, nil, function() return tempo.beat() > 8 end)
    actions.run("euclid")
    local line = { {}, {} }
    for _, e in ipairs(struck) do
      local k = math.floor(e.beat * 4 + 0.5)
      if k < 24 then table.insert(line[e.note == 48 and 1 or 2], k) end
    end
    check("euclid: 3 over 8", table.concat(line[1], " "), "0 3 6 8 11 14 16 19 22")
    check("euclid: 2 over 5, rotated", table.concat(line[2], " "), "1 4 6 9 11 14 16 19 21")
    check("euclid: in time", on_grid(0.25, 3), true)
    pump(200)
    check("euclid: stopped, silent", down(), "")
    put("euclid", { hits1 = 32, steps1 = 4, hits2 = 0 })
    struck = {}
    actions.run("euclid")
    pump(300)
    check("euclid: more hits than steps", #struck >= 4, true)
    actions.run("euclid")
    pump(200)
  end) end)

  each("phasing", function() listening(function()
    synth.set(1, "channel", 1)
    put("phasing", { turns = 1, step = "1/4", channel2 = 3 })
    go("/Phasing/Enter") menu.event("select")
    for _, note in ipairs { 60, 62 } do inject(0x90, note, 100) inject(0x80, note, 0) end
    inject(0xB0, 64, 127) inject(0xB0, 64, 0)           -- a rest
    menu.event("select")
    check("phasing: the phrase", #scriptdata.find("phasing").phrase, 3)
    local function parts()
      local a = { {}, {} }
      for _, e in ipairs(struck) do
        local p = a[e.ch == 1 and 1 or 2]
        p[#p + 1] = ("%.0f:%d"):format(e.beat * 4, e.note)
      end
      return table.concat(a[1], " ", 1, 6), table.concat(a[2], " ", 1, 6)
    end
    struck = {}
    actions.run("phasing")
    tempo.start()
    struck = {}
    pump(5000, nil, function() return tempo.beat() > 3.5 end)
    local a, b = parts()
    check("phasing: the first", a, "0:60 1:62 3:60 4:62 6:60 7:62")
    check("phasing: the second, a step on each turn", b, "0:60 1:62 3:62 5:60 7:60 8:62")
    actions.run("phasing")
    put("phasing", { mode = "Drift", drift = 10 })
    actions.run("phasing")
    tempo.start()
    struck = {}
    pump(5000, nil, function() return tempo.beat() > 6 end)
    local n, last = 0, nil
    for _, e in ipairs(struck) do if e.ch == 3 then n, last = n + 1, e.beat end end
    -- (the n-th struck is step i: two of each three)
    local i = math.floor((n - 1) / 2) * 3 + (n - 1) % 2
    check("phasing: drifts by a tenth", math.abs(last - i * 0.25 / 1.1) * tempo.ms(1) < 3, true)
    actions.run("phasing")
    pump(200)
    check("phasing: stopped, silent", down(), "")
  end) end)

  each("scale", function()
    local function key(note, vel) inject(vel and 0x90 or 0x80, note, vel or 0) end
    key(61, 100)
    check("scale: C# is C", down(), "60")
    key(60, 100) key(61)
    check("scale: the other key holds it", down(), "60")
    key(60)
    check("scale: let go", down(), "")
    put("scale", { key = "D", scale = "Min Penta" })
    key(64, 100)
    check("scale: E is F in D minor pentatonic", down(), "65")
    put("scale", { key = "C", scale = "Major" })
    key(64)
    check("scale: turned meanwhile, let go", down(), "")
    put("scale", { others = "Silent" })
    key(61, 100)
    check("scale: silent", down(), "")
    key(61) key(62, 100)
    check("scale: its own", down(), "62")
    key(62)
    local scales, good = require "scales", true
    for _, name in ipairs(scales.Names) do
      for note = 0, 127 do
        local to = scales.nearest(note, scales.of[name], 5)
        local own = false
        for _, s in ipairs(scales.of[name]) do own = own or (to - 5) % 12 == s end
        good = good and own and math.abs(to - note) <= 2
      end
    end
    check("scale: nearest, of every scale", good, true)

    -- Two keyboards on one channel, each with TGs of its own, or some of them the same
    if synth.tg_count() < 2 then return end
    local function from(device, note, vel)
      local buf = ffi.new("uint8_t[3]", vel and 0x90 or 0x80, note, vel or 0)
      assert(native.md_midi_inject(device, buf, 3, 0) ~= 0)
      events.drain()
      wait_ms(30)
    end
    local function of(tg)
      local list, i = {}, 1
      while synth.voice_info(tg, i) do
        local v = synth.voice_info(tg, i)
        if v.down then list[#list + 1] = v.note end
        i = i + 1
      end
      table.sort(list)
      return table.concat(list, " ")
    end
    local function both() return of(1) .. "|" .. of(2) end
    local was = {}
    for tg = 1, 2 do
      was[tg] = { synth.get(tg, "channel"), synth.get(tg, "device") }
      synth.set(tg, "channel", 1)
      synth.set(tg, "device", "umidi" .. tg)
    end
    put("scale", { others = "Nearest" })
    for _, order in ipairs { { "umidi1", 60, "|60" }, { "umidi2", 61, "60|" } } do
      from("umidi1", 60, 100) from("umidi2", 61, 100)
      check("scale: each keyboard its TG", both(), "60|60")
      from(order[1], order[2])
      check("scale: its own alone let go, " .. order[1], both(), order[3])
      from("umidi1", 60) from("umidi2", 61)
      check("scale: both let go", both(), "|")
    end
    synth.set(1, "device", "")                  -- (TG 1 hears both keyboards, TG 2 the second)
    for _, order in ipairs { { "umidi1", 60, "umidi2", 61, "60|60" }, { "umidi2", 61, "umidi1", 60, "60|" } } do
      from("umidi1", 60, 100) from("umidi2", 61, 100)
      from(order[1], order[2])
      check("scale: a TG of both holds on, " .. order[1], both(), order[5])
      from(order[3], order[4])
      check("scale: ... to the last", both(), "|")
    end
    from("umidi1", 61, 100) from("umidi2", 61, 100)
    put("scale", { key = "D" })                 -- (C# is its own)
    from("umidi2", 61, 100)                     -- (again with no note off)
    check("scale: struck again in another scale", both(), "60 61|61")
    from("umidi1", 61) from("umidi2", 61)
    check("scale: ... let go", both(), "|")
    put("scale", { key = "C" })
    from("umidi1", 61, 100) from("umidi2", 61, 100)
    midi.panic()
    from("umidi1", 60, 100)
    from("umidi1", 60)
    check("scale: nothing counted from before a panic", both(), "|")
    from("umidi2", 61, 100)                     -- (held as it unloads: each's check "no notes left", and here)
    scripts.unload("scale")
    check("scale: unloaded, its notes end", both(), "|")
    from("umidi2", 61)
    assert(load("scale"))
    for tg = 1, 2 do synth.set(tg, "channel", was[tg][1]) synth.set(tg, "device", was[tg][2]) end
  end)

  each("roundrobin", function()
    local expression = require "expression"
    local function of(tg)
      local list, i = {}, 1
      while synth.voice_info(tg, i) do
        local v = synth.voice_info(tg, i)
        if v.down then list[#list + 1] = v.note end
        i = i + 1
      end
      table.sort(list)
      return table.concat(list, " ")
    end
    local function all() return of(1) .. "|" .. of(2) .. "|" .. of(3) .. "|" .. of(4) end
    if synth.tg_count() < 4 then return end
    for tg = 2, 4 do synth.set(tg, "channel", 1) end
    put("roundrobin", { tgs = 3 })
    for _, note in ipairs { 60, 62, 64, 65 } do inject(0x90, note, 100) end
    check("roundrobin: in turn, and the fourth TG has all", all(), "60 65|62|64|60 62 64 65")
    inject(0x80, 62, 0)
    check("roundrobin: let go", all(), "60 65||64|60 64 65")
    synth.set(2, "channel", 2)
    inject(0x90, 67, 100) inject(0x90, 69, 100)
    check("roundrobin: one on another channel is passed over", all(), "60 65 69||64 67|60 64 65 67 69")
    inject(0x90, 60, 100)
    check("roundrobin: struck again with no note off", of(3), "60 64 67")
    for _, note in ipairs { 60, 64, 65, 67, 69 } do inject(0x80, note, 0) end
    check("roundrobin: all let go", all(), "|||")
    synth.set(2, "channel", 1)
    local function skip(_, _, _, msg) msg.skip = { [3] = true, [4] = true } end
    hooks.on("midi.note_on", skip) hooks.on("midi.note_off", skip)
    for _, note in ipairs { 60, 62, 64 } do inject(0x90, note, 100) end
    check("roundrobin: what a script before it leaves out stays out", of(3) .. of(4) .. "|" .. #(of(1) .. of(2)), "|" .. #"60 6264")
    for _, note in ipairs { 60, 62, 64 } do inject(0x80, note, 0) end
    check("roundrobin: and no note hangs", all(), "|||")
    hooks.off("midi.note_on", skip) hooks.off("midi.note_off", skip)
    put("roundrobin", { order = "Random", time = 40, loudness = 50, pitch = 50, tgs = 4 })
    local pitched, own = 0, expression.note_pitch
    expression.note_pitch = function(tg, note, s) pitched = math.max(pitched, math.abs(s)) return own(tg, note, s) end
    local good, n, before = true, 0, nil
    for i = 1, 12 do
      inject(0x90, 48 + i, 100)
      pump(60)
      local who
      for tg = 1, 4 do if of(tg) ~= "" then who, n = tg, n + 1 end end
      good = good and who ~= nil and who ~= before
      before = who
      inject(0x80, 48 + i, 0)
      pump(60)
    end
    expression.note_pitch = own
    check("roundrobin: at random, one each, never the same twice", good and n == 12, true)
    check("roundrobin: a pitch of its own", pitched > 0 and pitched <= 0.5, true)
    inject(0x90, 60, 100) inject(0x80, 60, 0)           -- (let go before it sounds)
    pump(100)
    check("roundrobin: late, and let go", all(), "|||")
    for tg = 2, 4 do synth.set(tg, "channel", "off") end
  end)

  do
    local folder = scriptdata.Folder
    scriptdata.Folder = "SD:/test-scripts"       -- (the metronome's above is as it was: its defaults)
    each("midimap", function()
      put("midimap", { from1 = 5, to1 = 1, transpose1 = 12, velocity1 = 50 })
      inject(0x94, 48, 100)
      check("midimap: channel 5, an octave up", down(), "60")
      check("midimap: half as hard", voice_of(60) and voice_of(60).velocity or 50, 50)
      put("midimap", { transpose1 = 0 })
      inject(0x84, 48, 0)
      check("midimap: turned meanwhile, let go", down(), "")
      inject(0x90, 50, 100)
      check("midimap: channel 1 as it is", down(), "50")
      inject(0x90, 50, 0)
      put("midimap", { transpose1 = 12 })
      inject(0x94, 48, 100)
      inject(0xB6, 123, 0)              -- (another channel's All Notes Off)
      inject(0x84, 48, 0)
      check("midimap: a key up after another channel's All Notes Off", down(), "")
      put("midimap", { transpose1 = 0 })
      put("midimap", { from2 = 1, cc2 = 20, to_cc2 = 7, input3 = "ttyS1", to3 = 17 })
      local seen = {}
      local function see(_, cc, v) seen[#seen + 1] = cc .. "=" .. v end
      hooks.on("midi.cc", see)
      inject(0xB0, 20, 33) inject(0xB0, 21, 34)
      put("midimap", { to_cc2 = -1 })
      inject(0xB0, 20, 35)
      hooks.off("midi.cc", see)
      check("midimap: a CC as another, and as none", table.concat(seen, " "), "7=33 21=34")
      put("midimap", { input3 = "umidi1" })
      inject(0x90, 52, 100)
      check("midimap: an input left out", down(), "")
      inject(0x80, 52, 0)
      -- the box's: no performance has it, and it is there as the script loads again
      check("midimap: not in a performance", scriptdata.gather({}).midimap, nil)
      scriptdata.set({ midimap = { from1 = 9 } })
      scriptdata.apply()
      check("midimap: nor changed by one", scriptdata.find("midimap").from1, 5)
      scriptdata.set({})
      scripts.unload("midimap")
      pump(200)
      load("midimap")
      check("midimap: kept on the card", scriptdata.find("midimap").from1 .. " " .. scriptdata.find("midimap").input3, "5 umidi1")
    end)
    pump(200)
    os.remove("SD:/test-scripts/midimap.lua")
    each("soundcue", function()
      local play, beeps = click.play, {}
      click.play = function(hz) beeps[#beeps + 1] = hz return true end
      local current = performance.current
      performance.current = function() return 23 end
      hooks.run("performance.applied", {})
      pump(1500)
      performance.current = current
      check("soundcue: 23", table.concat(beeps, " "), "600 600 1200 1200 1200")
      beeps = {}
      put("soundcue", { cue = "Beep" })
      go("/Sound Cue/Try") menu.event("select")
      pump(300)
      check("soundcue: one beep", table.concat(beeps, " "), "1000")
      click.play = play
    end)
    pump(200)
    os.remove("SD:/test-scripts/soundcue.lua")
    os.remove("SD:/test-scripts")
    scriptdata.Folder = folder
  end

  -- cues: a tablet's cues on the bar of a sequencer's clock (docs/tablet_stage.md)
  local osc = require "osc"
  local real_send = osc.send
  each("cues", function()
    local told, struck = {}, {}
    osc.send = function(ip, port, address, ...)
      local v = {}
      for i = 1, select("#", ...) do
        local x = select(i, ...)
        v[i] = type(x) == "table" and ("%.2f"):format(x.v) or tostring(x)
      end
      told[address] = table.concat(v, " ")
      return ip == 1234 and port == 9001
    end
    local play_on = midi.play
    midi.play = function(status, note, vel, delay)
      if status == 0x90 then struck[#struck + 1] = { tempo.beat() + (delay or 0) / tempo.ms(1), note } end
      return play_on(status, note, vel, delay)
    end
    local function send(...) osc.handle(osc.message(...), 1234, 9001) end
    local function state() return ("%s, %s"):format(told["/cue/playing"], told["/cue/waiting"]) end
    -- a sequencer at 300 bpm: 24 clocks a beat, by the wall's time
    config.set("tempo.source", "midi")
    local next_clock, clocking = 0, true
    local function clock()
      local now = native.md_clock_us()
      if clocking and now >= next_clock then
        next_clock = math.max(next_clock + 60e6 / 300 / 24, now - 20000)
        native.md_midi_inject("ttyS1", ffi.new("uint8_t[1]", 0xF8), 1, 0)
      end
    end
    local function transport(byte) native.md_midi_inject("ttyS1", ffi.new("uint8_t[1]", byte), 1, 0) events.drain() end
    local function to_beat(b) return pump(20000, clock, function() return tempo.beat() >= b end) end

    pump(600)                           -- (the clock of the test before: silent for long enough)
    config.set("tempo.source", "internal")
    config.set("tempo.source", "midi")
    pump(300, clock)
    send("/cue/state")
    check("cues: a clock and no Start", told["/cue/clock"], "ttyS1: press Start")
    send("/cue/go/bass", 1)
    check("cues: ... no cue then", state(), "-, -")
    transport(0xFA)
    to_beat(1)
    check("cues: Start", told["/cue/clock"]:match("^ttyS1 %d+$") ~= nil, true)
    send("/cue/go/bass", osc.float(1))
    send("/cue/go/bass", osc.float(0))
    check("cues: it waits", state(), "-, bass")
    to_beat(3.5)
    check("cues: ... for the bar", #struck, 0)
    to_beat(5)
    check("cues: it plays, and says so", state(), "bass, -")
    send("/cue/go/bass", osc.float(0))
    check("cues: ... the button let go late: nothing", state(), "bass, -")
    check("cues: on the bar", #struck >= 1 and math.abs(struck[1][1] - 4) < 0.25, true)
    to_beat(9)
    local notes = {}
    for _, x in ipairs(struck) do notes[#notes + 1] = x[2] end
    check("cues: a press and its release, one phrase", table.concat(notes, " "), "36 36 39 36 34 31")
    check("cues: ended", state() .. down(), "-, -")

    -- another waits; Stop holds them, with no note left on, and Continue goes on
    send("/cue/go/chords", 1)
    to_beat(12.5)
    check("cues: the chord", down(), "60 63 67")
    send("/cue/go/bass", 1)
    transport(0xFC)
    pump(100, clock)
    check("cues: Stop: silent, both still there", down() .. state(), "chords, bass")
    transport(0xFB)
    to_beat(16.4)
    check("cues: Continue: the one that waited, once", state() .. " " .. down(), "bass, - 36")
    -- one's own cue taken back, another player's note going on
    inject(0x90, 72, 100)
    send("/cue/go/chords", 1)
    send("/cue/cancel", 1)
    check("cues: cancel leaves the one that plays", state(), "bass, -")
    to_beat(17.1)
    send("/cue/stop", 1)
    pump(60, clock)
    check("cues: stop: nobody else's note", state() .. " " .. down(), "-, - 72")
    inject(0x80, 72, 0)
    -- one pressed in the moment that another begins
    send("/cue/go/chords", 1)
    local bar = tempo.next(4)
    to_beat(bar - 0.01)
    pump(1000, clock, function() return down() ~= "72" and down() ~= "" end)
    struck = {}
    send("/cue/go/bass", 1)
    check("cues: one begun just now plays on", state() .. " " .. down(), "chords, bass 60 63 67")
    send("/cue/stop", 1)
    pump(60, clock)
    -- Start clears what was waiting
    send("/cue/go/bass", 1)
    transport(0xFA)
    struck = {}
    to_beat(6)
    check("cues: Start forgets the old cue", state() .. #struck, "-, -0")
    -- the clock lost under a chord
    send("/cue/go/chords", 1)
    to_beat(8.5)
    clocking = false
    pump(800)
    check("cues: the clock lost: silent, and said", down() .. told["/cue/clock"], "LOST: ttyS1")
    clocking = true
    pump(200, clock)
    check("cues: ... and back", told["/cue/clock"]:match("^ttyS1 %d+$") ~= nil, true)
    -- two settings from the pad; what they are, asked for
    local was = { synth.get(1, "cutoff"), synth.get(1, "resonance") }
    send("/cue/xy", osc.float(1), 0.5)
    check("cues: the pad", ("%d %d"):format(synth.get(1, "cutoff"), synth.get(1, "resonance")), "99 50")
    told = {}
    send("/cue/state")
    check("cues: the state", told["/cue/xy"], "1.00 0.51")
    synth.set(1, "cutoff", was[1]) synth.set(1, "resonance", was[2])
    check("cues: chords still play", state(), "chords, -")
    midi.play = play_on
    config.set("tempo.source", nil)
  end)
  -- a cue that is a MIDI file, round and round; one whose file is not there
  local f = assert(io.open("SD:/t_cue.mid", "wb"))
  f:write("MThd\0\0\0\6\0\0\0\1\0\96MTrk\0\0\0\12\0\144\64\100\96\128\64\0\0\255\47\0")
  f:close()
  f = assert(io.open("SD:/examples/cues.lua", "rb"))
  local text = f:read("*a"):gsub("local Cues = {", 'local Cues = { drop = { file = "SD:/t_cue.mid", loop = true }, none = { file = "SD:/t_none.mid" },', 1)
  f:close()
  local answers = {}
  osc.send = function(_, _, address, text1) answers[address] = text1 return true end
  local bpm = tempo.bpm()
  tempo.set_bpm(300)
  check("cues: with files", (require("scripts").load("t_cues", text)), true)
  check("cues: a file that is not there has no address", osc.map["/cue/go/none"], nil)
  osc.handle(osc.message("/cue/go/drop", 1), 1234, 9001)
  local from = tempo.beat()
  pump(5000, nil, function() return answers["/cue/playing"] == "drop" end)
  check("cues: a file, on the next bar", answers["/cue/playing"] == "drop" and tempo.beat() - from < 4.5, true)
  pump(5000, nil, function() return tempo.beat() > from + 10 end)
  check("cues: ... goes round", answers["/cue/playing"], "drop")
  require("scripts").unload("t_cues")
  tempo.set_bpm(bpm)
  os.remove("SD:/t_cue.mid")
  pump(60)
  check("cues: ... and ends with the script", down(), "")
  osc.send = real_send
  local addresses = 0
  for address in pairs(osc.map) do if address:find("^/cue/") then addresses = addresses + 1 end end
  check("cues: no address left", addresses, 0)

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
    local tg1 = synth_pane and synth_pane:read(1, 4, 9) or ""
    check("hdmilayout: TG 1's row", tg1, (" 1   %4s"):format(require("channels").name(synth.get(1, "channel"))))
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
