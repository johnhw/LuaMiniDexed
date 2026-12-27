-- Test of routing by device (midi.tg_device, lua/midi.lua). Run with the
-- console command "test routing".
--
-- Notes come in on umidi1 (md_midi_inject); TG 0 plays them or not as its
-- devices say (md_test_tg_applied: the key downs applied). Messages played
-- by scripts and the panic CCs reach it whatever its devices; midi.input
-- is routed as from its device; a burst that fills the input queue leaves
-- no note down; a panic CC
-- on any channel reaches a TG whose channel is off. Leaves TG 0 taking any
-- device, silent.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local events = require "events"
local synth = require "synth"
local midi = require "midi"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

local function inject(...)
  local bytes = { ... }
  local buf = ffi.new("uint8_t[?]", #bytes, bytes)
  assert(N.md_midi_inject("umidi1", buf, #bytes, 0) ~= 0)
  events.drain()
  wait_ms(50)
end

local applied = ffi.new("uint32_t[64]")
-- The number of events TG 0 has applied so far
local function count() return N.test.md_test_tg_applied(1, applied, 0) end
-- Whether TG 0 applied a key down of note since count was "since"
local function played(since, note)
  local total = N.test.md_test_tg_applied(1, applied, 64)
  local n = math.min(total, 32)
  for i = 0, n - 1 do
    if total - n + i >= since then
      local e = applied[2 * i]
      if bit.rshift(e, 16) == 0 and bit.band(bit.rshift(e, 8), 127) == note then
        return true
      end
    end
  end
  return false
end

function M.run(log)
  local h = hash.new()
  local failed = 0
  local function check(cond, what)
    h:add(what .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end

  local ch = synth.channel(1)
  if ch == "omni" then ch = 1 end
  if type(ch) ~= "number" then
    h:add("TG 1 has no channel")
    log("hash " .. h:hex())
    return true
  end
  ch = ch - 1                   -- (in the status bytes)
  local on, off = 0x90 + ch, 0x80 + ch

  local function try(note)
    local since = count()
    inject(on, note, 100)
    inject(off, note, 0)
    return played(since, note)
  end

  -- (QEMU translates the synth's code at the first note, which takes longer
  -- than inject waits)
  try(59)
  wait_ms(60)

  check(midi.tg_device_text(1) == "", "any at first")
  check(try(60), "any: plays from umidi1")
  midi.tg_device(1, "umidi1")
  check(midi.tg_device_text(1) == "umidi1", "set")
  check(try(61), "umidi1: plays from umidi1")
  midi.tg_device(1, "ttyS1, umidi9")
  check(not try(62), "others: not from umidi1")
  local since = count()
  midi.play(on, 63, 100)
  wait_ms(50)
  check(played(since, 63), "a script's notes still play")
  midi.play(off, 63, 0)
  midi.play(on, 64, 100)                -- held
  wait_ms(50)
  local _, down = synth.voice_count(1)
  inject(0xB0 + ch, 120, 0)     -- all sound off, from umidi1
  local _, after = synth.voice_count(1)
  if not (down >= 1 and after == 0) then log(("held %d, after the panic %d"):format(down, after)) end
  check(down >= 1 and after == 0, "a panic CC still reaches it")
  midi.tg_device(1, "ttyS1,umidi1")
  check(try(65), "a list with umidi1")
  midi.tg_device(1, "")
  check(midi.tg_device_text(1) == "" and try(66), "any again")

  -- midi.input: as if from that device (its routing and the hooks)
  local function input(device, note)
    local since = count()
    midi.input(device, on, note, 100)
    wait_ms(50)
    midi.input(device, off, note, 0)
    return played(since, note)
  end
  local seen
  local hooks = require "hooks"
  local hook = function(device) seen = device end
  hooks.on("midi.in", hook)
  check(input(nil, 68) and seen == "virtual", "midi.input: plays, the hooks see it")
  midi.tg_device(1, "umidi1")
  check(input("umidi1", 69), "midi.input: from umidi1")
  check(not input(nil, 70), "midi.input: not from another device")
  midi.tg_device(1, "")
  hooks.off("midi.in", hook)

  -- a burst that fills the input queue: the note offs after it still get
  -- in (the queue keeps room for them), no key left down
  local buf = ffi.new("uint8_t[3]")
  local function put(a, b, c) buf[0], buf[1], buf[2] = a, b, c; N.md_midi_inject("umidi1", buf, 3, 0) end
  local dropped = N.md_ev_dropped()
  for note = 72, 81 do put(on, note, 100) end
  for i = 1, 600 do put(0xB0 + ch, 1, i % 128) end
  for note = 72, 81 do put(off, note, 0) end
  events.drain()
  wait_ms(50)
  events.drain()
  local _, stuck = synth.voice_count(1)
  check(N.md_ev_dropped() > dropped, "a burst: some messages dropped")
  check(stuck == 0, "a burst: no note left down")
  inject(0xB0 + ch, 1, 0)

  -- a TG whose channel is off (scripts play it): a panic CC on any
  -- channel reaches it; a TG on another channel it does not
  local Disabled = require("channels").Disabled
  local ch0, ch1 = synth.get(1, "channel"), synth.get(2, "channel")
  synth.set(1, "channel", Disabled)
  synth.set(2, "channel", 3)
  N.md_tg_keydown(1, 67, 100)
  N.md_tg_keydown(2, 67, 100)
  wait_ms(50)
  local _, off_down = synth.voice_count(1)
  inject(0xB0 + 9, 120, 0)              -- channel 10: neither TG's
  local _, off_after = synth.voice_count(1)
  local _, other_after = synth.voice_count(2)
  check(off_down >= 1 and off_after == 0, "channel off: a panic CC on any channel reaches it")
  check(other_after >= 1, "a TG on another channel: not reached")
  N.md_tg_control(2, targets.Control.panic, 0)
  synth.set(1, "channel", ch0)
  synth.set(2, "channel", ch1)

  -- MIDI thru: the performance's route stays when another setting changes
  local config = require "config"
  local function route() return midi.thru[1][1] .. ">" .. midi.thru[1][2] end
  local thru, pc = midi.thru[1], config.get("midi.program_change")
  midi.set_thru(1, "umidi1", "ttyS1")
  config.set("midi.program_change", not pc)
  config.set("midi.thru_ignore_clock", true)
  check(route() == "umidi1>ttyS1", "thru: the route stays when another setting changes")
  config.set("midi.program_change", pc)
  config.set("midi.thru_ignore_clock", nil)
  config.set("midi.thru", { { from = "ttyS1", to = "umidi1" } })
  check(route() == "ttyS1>umidi1", "thru: its own setting applies")
  -- ... and a route that goes lets go what it holds at the other end: nothing if it stays
  local sent, send = {}, N.md_midi_send
  N.md_midi_send = function(device, m, n) sent[#sent + 1] = ("%s %02X %d %d"):format(device, m[0], m[1], m[2]) return 1 end
  midi.set_thru(1, "ttyS1", "umidi1")
  local none = #sent
  midi.set_thru(1, "umidi2", "umidi1")
  N.md_midi_send = send
  check(none == 0 and #sent == 32 and sent[1] == "umidi1 B0 64 0" and sent[2] == "umidi1 B0 123 0"
        and sent[32] == "umidi1 BF 123 0", "thru: a route changed, what it sent to let go")
  -- ... turned off, over the setting's: saved so, and loaded so
  local performance = require "performance"
  local section
  for _, s in ipairs(performance.Sections) do if s[1] == "midi_thru" then section = s end end
  midi.set_thru(1)
  local saved = section.gather()
  section.apply({ from = "", to = "" })
  local set = route()
  section.apply(saved)
  check(set == "ttyS1>umidi1" and saved.from == "off" and route() == ">", "thru: off in a performance")
  config.set("midi.thru", nil)
  midi.set_thru(1, thru[1], thru[2])

  N.md_tg_control(1, targets.Control.panic, 0)
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
