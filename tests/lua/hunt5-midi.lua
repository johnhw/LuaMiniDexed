-- Test of the MIDI faults the fifth bug hunt found (24 December 2026), each
-- as it would have shown: run with the console command "test hunt5-midi".
--
--   mono      a panic, or the TG's channel changed, with a key held under a
--             mono note: the next note let go does not fall back to that key
--   pedals    a pedal down while the TG's channel, its device or the CC map
--             changes: it does not stay down; a panic puts all three up; a
--             note its key or another pedal still holds is not cut; a program
--             change keeps the pedal
--   devices   the notes a serial input holds are let go
--             (md_midi_release, which net.lua calls)
--   flood     more note offs lost than the queue keeps room for: every note
--             is let go
--   player    a song's All Notes Off that is ignored, then a stop: its note
--             is let go
--   serial reset   one System Reset on the serial line is not taken, two
--             within a second are
--
-- Leaves TG 1 as the performance had it, silent.

local N = require "native"
local S = require "synth"
local ffi = require "ffi"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

function M.run(log)
  local config, events, midi = require "config", require "events", require "midi"
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local was = {}
  for _, k in ipairs { "channel", "mono", "device", "polyphony", "voice" } do was[k] = S.get(1, k) end

  local buf = ffi.new("uint8_t[3]")
  local function put(device, a, b, c)
    buf[0], buf[1], buf[2] = a, b, c
    assert(N.md_midi_inject(device, buf, 3, 0) ~= 0, device)
  end
  local function send(a, b, c, device)
    put(device or "umidi1", a, b, c)
    events.drain()
  end
  local function down() return select(2, S.voice_count(1)) end
  -- What holds note n: "down" its key, "held" a pedal, nil neither
  local function state(n)
    for v = 1, N.md_tg_voices(1) do
      local i = S.voice_info(1, v)
      if i and i.note == n and i.down then return "down" end
      if i and i.note == n and i.sustained then return "held" end
    end
  end
  -- Whether what holds note n comes to be want (nil: nothing, and no key is
  -- down). (What was sent applies at the next chunk: later on a busy QEMU.)
  local function is(n, want)
    local t = N.md_clock_us()
    repeat
      if state(n) == want and (want or down() == 0) then
        wait_ms(20)                     -- (and stays so)
        return state(n) == want and (want ~= nil or down() == 0)
      end
    until N.md_clock_us() - t > 500000
    return false
  end
  -- The same for a note played and let go on MIDI channel ch (from 0)
  local function left(ch, n, want)
    send(0x90 + ch, n, 100)
    is(n, "down")
    send(0x80 + ch, n, 0)
    return is(n, want)
  end
  local function fresh()
    S.set(1, "channel", 1)
    S.set(1, "device", "")
    S.set(1, "mono", false)
    midi.panic()
    is(60, nil)
  end
  local function section(name, fn)
    fresh()
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  S.set(1, "polyphony", 16)

  section("mono", function()
    for _, cc in ipairs { 120, 123 } do
      S.set(1, "mono", true)
      send(0x90, 48, 100)
      send(0x90, 60, 100)
      send(0xB0, cc, 0)
      check(left(0, 64), ("mono: CC %d with two keys down, then a note: none left"):format(cc))
      fresh()
    end
    S.set(1, "mono", true)
    send(0x90, 48, 100)
    send(0x90, 60, 100)
    S.set(1, "channel", 2)
    send(0x80, 60, 0)
    send(0x80, 48, 0)
    check(left(1, 64), "mono: the channel changed with two keys down: none left")
  end)

  section("pedals", function()
    for _, cc in ipairs { 64, 66, 69 } do
      local name = "CC " .. cc .. " down, "
      send(0xB0, cc, 127)
      S.set(1, "channel", 2)
      send(0xB0, cc, 0)
      check(left(1, 60), name .. "the channel changed, up: it does not stay down")
      fresh()
      send(0xB0, cc, 127)
      send(0xB0, 120, 0)
      check(left(0, 60), name .. "All Sound Off: up")
      fresh()
      send(0xB0, cc, 127)
      S.set(1, "device", "ttyS1")
      send(0xB0, cc, 0)
      send(0x90, 60, 100, "ttyS1")
      send(0x80, 60, 0, "ttyS1")
      check(is(60), name .. "the TG's device changed, up: it does not stay down")
      fresh()
    end
    send(0x90, 60, 100)
    S.set(1, "device", "ttyS1")
    check(is(60), "a key down, the TG's device changed: let go")
    fresh()
    send(0x90, 60, 100)
    S.set(1, "device", "")
    check(is(60, "down"), "... the same device set again: not")
    fresh()

    local map, set = config.get("midi.cc"), midi.set_cc
    local other = {}
    for cc, what in pairs(map) do other[cc] = what end
    other[64] = nil
    send(0xB0, 64, 127)
    set(map)
    check(left(0, 60, "held"), "the CC map set again, the pedal down: it still holds")
    set(other)
    send(0xB0, 64, 0)
    local after = left(0, 62)
    set(map)
    check(after, "CC 64 taken off the pedal while down: it does not stay down")
    fresh()

    send(0x90, 60, 100)
    send(0xB0, 66, 127)
    send(0xB0, 66, 0)
    check(is(60, "down"), "sostenuto up, the key down: the note plays on")
    send(0xB0, 66, 127)
    send(0xB0, 64, 127)
    send(0x80, 60, 0)
    send(0xB0, 66, 0)
    check(is(60, "held"), "sostenuto up, sustain down: held")
    send(0xB0, 64, 0)
    check(is(60), "... and let go")
    fresh()

    send(0xB0, 64, 127)
    send(0xC0, 1, 0)
    check(left(0, 60, "held"), "a program change with the pedal down: it still holds")
    send(0xB0, 64, 0)
    check(is(60), "... and lets go")
  end)

  section("devices", function()
    send(0x90, 60, 100, "ttyS1")
    send(0xB0, 64, 127, "ttyS1")
    local before = is(60, "down")
    local ok = N.md_midi_release("ttyS1")
    events.drain()
    check(ok ~= 0 and before and is(60), "ttyS1: what it holds is let go")
    check(N.md_midi_release("nosuch") == 0, "no such device")
  end)

  section("flood", function()
    S.set(1, "polyphony", 64)
    local panics = 0
    local hooks = require "hooks"
    local function on_panic() panics = panics + 1 end
    hooks.on("midi.panic", on_panic)
    for n = 40, 99 do put("umidi1", 0x90, n, 100) end
    events.drain()
    is(99, "down")
    for i = 1, 600 do put("umidi1", 0xB2, 1, i % 128) end    -- (Lua held up)
    for n = 40, 99 do put("umidi1", 0x80, 1, 0) end          -- (offs that fill the last places)
    for n = 40, 99 do put("umidi1", 0x80, n, 0) end
    local before = down()
    events.drain()
    wait_ms(60)
    events.drain()                      -- (the TG's own queue may have been full too)
    local ended = is(99)
    hooks.off("midi.panic", on_panic)
    check(before >= 40 and ended, "note offs lost: every note let go")
    check(panics >= 1, "... and the scripts told")
  end)

  section("player", function()
    local smfplay, sched = require "smfplay", require "sched"
    -- (a note, an All Notes Off 5 ms on, the note off 2.5 s on)
    local track = "\0\144\60\100\1\176\123\0\131\96\128\60\0\0\255\47\0"
    local song = assert(smfplay.read("MThd\0\0\0\6\0\0\0\1\0\96MTrk\0\0\0" .. string.char(#track) .. track))
    local ignore = config.get("midi.ignore_all_notes_off")
    config.set("midi.ignore_all_notes_off", true)
    assert(smfplay.play(song, { device = "umidi1" }))
    local t = N.md_clock_us()
    while N.md_clock_us() - t < 200000 do sched.run() end
    local playing = state(60)
    smfplay.stop()
    local ended = is(60)
    config.set("midi.ignore_all_notes_off", ignore)
    check(playing == "down" and ended, "a song stopped after an All Notes Off that is ignored: its note let go")
  end)

  section("a System Reset while a file goes up", function()
    local scripts, sched, busy = require "scripts", require "sched", N.md_card_busy
    local function turn(ms)
      local t = N.md_clock_us()
      while N.md_clock_us() - t < ms * 1000 do sched.run() end
    end
    turn(midi.ResetGapMs + 50)            -- (long after the last)
    N.md_card_busy = function() return 1 end
    assert(scripts.load("t_since", "return true"))
    N.md_midi_inject("umidi1", ffi.new("uint8_t[1]", 0xFF), 1, 0)
    events.drain()
    turn(100)
    local waited = scripts.is_loaded("t_since")
    N.md_card_busy = busy
    turn(100)
    check(waited and not scripts.is_loaded("t_since"), "its scripts read again once the card is free")
  end)

  section("a pedal for every TG", function()
    if N.md_tg_count() < 2 then return end
    local other, map = S.get(2, "channel"), config.get("midi.cc")
    S.set(2, "channel", 3)
    midi.set_cc { [64] = "all.sustain" }
    send(0xB0, 64, 127)
    local pedals = ffi.new("unsigned[1]")
    N.md_tg_voice_count(2, nil, pedals)
    local held = pedals[0]
    S.set(1, "channel", 2)              -- (no TG is left on the pedal's channel)
    send(0xB0, 64, 0)
    N.md_tg_voice_count(2, nil, pedals)
    check(held ~= 0 and pedals[0] == 0, "a pedal of every TG's, the TG of its channel moved: up on them all")
    midi.set_cc(map)
    S.set(2, "channel", other)
  end)

  section("serial reset", function()
    -- (one FF may be a spike on the line: two in a second are a System Reset)
    local ff = ffi.new("uint8_t[1]", 0xFF)
    local function reset()
      assert(N.md_midi_inject_raw("ttyS1", ff, 1) ~= 0)
      events.drain()
    end
    fresh()
    send(0x90, 60, 100)
    reset()
    check(is(60, "down"), "one System Reset on the serial line: not taken")
    reset()
    check(is(60), "a second at once: taken")
    fresh()
    send(0x90, 60, 100)
    reset()
    wait_ms(1100)
    reset()
    check(is(60, "down"), "two over a second apart: not taken")
    reset()
  end)

  fresh()
  for k, v in pairs(was) do S.set(1, k, v) end
  midi.panic()
  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
