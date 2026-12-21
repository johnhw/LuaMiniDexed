-- Test of the sources for status lights and meters: the output's peaks
-- (md_audio_peak) and the MIDI counts (midi.counts, midi.device_count). Run
-- with the console command "test meters".
--
-- A note on TG 1 shows in both output channels' peaks, which a read with
-- reset clears and which fall to nothing once it is silent; a channel the
-- output does not have reads -1. Messages injected on umidi1 count by
-- channel, by device and as SysEx; the clock and active sensing do not.
-- The hash covers each check's name and result. Leaves TG 1 silent.

local ffi = require "ffi"
local N = require "native"
local events = require "events"
local midi = require "midi"
local targets = require "targets"
local synth = require "synth"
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
end

-- The output's loudest over ms, both channels, reading with reset
local function out_peak(ms)
  local most, t = 0, N.md_clock_us()
  N.md_audio_peak(1, 1)
  N.md_audio_peak(2, 1)
  while N.md_clock_us() - t < ms * 1000 do end
  return math.max(N.md_audio_peak(1, 1), N.md_audio_peak(2, 1))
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

  -- the output's peaks
  check(N.md_audio_peak(0, 0) == -1, "channel 0: none")
  check(N.md_audio_peak(3, 0) == -1, "channel 3: none (stereo)")
  check(N.md_audio_peak(2, 0) >= 0, "channel 2: read")

  N.md_tg_control(1, targets.Control.panic, 0)
  local quiet, limit = false, N.md_clock_us() + 3000000
  while not quiet and N.md_clock_us() < limit do   -- (the effects' tails)
    N.md_watchdog_kick()
    quiet = out_peak(20) < 1e-3
  end
  check(quiet, "silent")

  local pan = synth.get(1, "pan")
  synth.set(1, "pan", 64)                -- (the tests' TG 1 is hard left)
  N.md_tg_keydown(1, 60, 100)
  wait_ms(100)
  local l, r = N.md_audio_peak(1, 0), N.md_audio_peak(2, 0)
  check(l > 1e-5 and r > 1e-5, "a note: both channels")
  check(N.md_audio_peak(1, 0) >= l, "a read without reset: kept")
  N.md_audio_peak(1, 1)
  local after = N.md_audio_peak(1, 0)
  check(after <= l, "a read with reset: from then on")
  N.md_tg_keyup(1, 60)
  N.md_tg_control(1, targets.Control.panic, 0)
  quiet, limit = false, N.md_clock_us() + 3000000
  while not quiet and N.md_clock_us() < limit do
    N.md_watchdog_kick()
    quiet = out_peak(20) < 1e-3
  end
  check(quiet, "silent again")
  synth.set(1, "pan", pan)

  -- the MIDI counts
  events.drain()
  local c = midi.counts
  local ch16, ch1, dev, all, sx = c.channel[16], c.channel[1], c.device.umidi1 or 0,
    midi.device_count(""), c.sysex
  inject(0xBF, 1, 10)
  inject(0xBF, 1, 11)
  inject(0xF8)
  inject(0xFE)
  inject(0xF0, 0x7D, 0x00, 0xF7)
  events.drain()
  wait_ms(10)
  events.drain()
  check(c.channel[16] == ch16 + 2, "channel 16: two")
  check(c.channel[1] == ch1, "channel 1: none")
  check(c.device.umidi1 == dev + 3, "umidi1: three (not the clock or sensing)")
  check(midi.device_count("umidi") >= dev + 3, "device_count: by prefix")
  check(midi.device_count("") == all + 3, "device_count: all")
  check(midi.device_count("nosuch") == 0, "device_count: none")
  check(c.sysex == sx + 1, "SysEx: one")
  inject(0xBF, 1, 0)
  events.drain()

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
