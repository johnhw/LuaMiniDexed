-- Test of the TG setting phase (where each note's oscillators start:
-- "random", or "sync": at zero) and of a note's keys sent to the TGs that
-- play it together (midi.lua, md_tg_keys). Run with the console command
-- "test phase".
--
--   setting    phase's default and its values
--   together   many notes on one channel that four TGs play, at times
--              that fall all over the chunks: every TG applies each key
--              at the same frame (md_test_tg_applied), so a unison in
--              sync starts in phase
--
-- The sound itself (the TGs' samples alike in sync, not at random) is
-- tested on the host: tests/host/phase/. The hash covers each check's
-- name and result. Leaves the TGs as they were.

local ffi = require "ffi"
local bit = require "bit"
local N = require "native"
local S = require "synth"
local midi = require "midi"
local targets = require "targets"
local hash = require "tests.hash"

local M = {}

local C = targets.Control
local Channel = 16
local Kept = { "channel", "phase", "bank", "voice", "detune", "pan", "volume", "polyphony" }

local applied = ffi.new("uint32_t[64]")

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

-- The frame of TG tg's last key down, and its note
local function last_down(tg)
  local total = N.test.md_test_tg_applied(tg, applied, 64)
  for i = math.min(total, 32) - 1, 0, -1 do
    local e = applied[2 * i]
    if bit.rshift(e, 16) == 0 then return applied[2 * i + 1], bit.band(bit.rshift(e, 8), 255) end
  end
end

local function note(on, key)
  midi.input("script", (on and 0x90 or 0x80) + Channel - 1, key, on and 100 or 0)
end

local function panic(tgs)
  for tg = 1, tgs do N.md_tg_control(tg, C.panic, 0) end
  wait_ms(20)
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

  local tgs = math.min(4, N.md_tg_count())
  if tgs < 2 then
    log("one TG: nothing to test")
    log("hash " .. h:hex())
    return true
  end
  local saved = {}
  for tg = 1, N.md_tg_count() do
    saved[tg] = {}
    for _, k in ipairs(Kept) do saved[tg][k] = S.get(tg, k) end
  end

  check(S.get(1, "phase") == "random", "the default: random")
  S.set(1, "phase", "sync")
  check(S.get(1, "phase") == "sync", "set: sync")
  S.set(1, "phase", "random")

  -- Only these TGs on the channel, alike
  for tg = 1, N.md_tg_count() do S.set(tg, "channel", tg <= tgs and Channel or "off") end
  for tg = 1, tgs do
    S.set(tg, "bank", 1)
    S.set(tg, "voice", 16)
    S.set(tg, "detune", 0)
    S.set(tg, "pan", 64)
    S.set(tg, "volume", 100)
    S.set(tg, "polyphony", 4)
  end
  panic(tgs)

  -- together: a key down at a different point in a chunk each time
  local apart = 0
  local rounds = 48
  for i = 1, rounds do
    local key = 40 + i % 24
    note(true, key)
    wait_ms(3 + (i % 7) * 0.7)
    note(false, key)
    -- (until every TG has rendered the chunk the key applied at)
    local limit = N.md_clock_us() + 100000
    local function all_down()
      for tg = 1, tgs do
        local _, k = last_down(tg)
        if k ~= key then return false end
      end
      return true
    end
    while not all_down() and N.md_clock_us() < limit do end
    wait_ms(2 + (i % 5) * 0.9)
    local frame1, key1 = last_down(1)
    for tg = 2, tgs do
      local frame, k = last_down(tg)
      if frame ~= frame1 or k ~= key1 or key1 ~= key then apart = apart + 1 end
    end
  end
  check(apart == 0, ("together: %d TGs, %d notes, %d apart"):format(tgs, rounds, apart))

  panic(N.md_tg_count())
  for tg = 1, N.md_tg_count() do
    for _, k in ipairs(Kept) do S.set(tg, k, saved[tg][k]) end
  end

  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
