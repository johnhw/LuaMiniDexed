-- Test of the TGs' overdrive (the setting overdrive; src/audio/overdrive.h,
-- in Synth_Dexed). Run with the console command "test overdrive".
--
--   setting   off by default, kept to 0-60 dB
--   curve     a curve moves it, and gives the setting back
--   sound     noise through one of its own (md_test_filter_bench): off
--             after it was on, the noise untouched; at 10, 25, 40 and 60 dB
--             the samples of the hash, on a Pi as in QEMU (48 kHz)
--
-- What it sounds like (harmonics, aliasing, level, no clicks) is tested on
-- the host: tests/host/overdrive/. Leaves TG 1 as it was.

local N = require "native"
local S = require "synth"
local curves = require "curves"
local config = require "config"
local hash = require "tests.hash"

local M = {}

local Blocks = 100
local Overdrive = 3             -- (md_test_filter_bench's mode)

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

  local kept = S.get(1, "overdrive")
  S.set(1, "overdrive", 99)
  check(S.get(1, "overdrive") == 60, "at most 60")
  S.set(1, "overdrive", -5)
  check(S.get(1, "overdrive") == 0, "at least 0")

  S.set(1, "overdrive", 10)
  local slot = curves.play { target = "tg1.overdrive", points = { { 0, 0 }, { 60000, 40 } }, interp = "linear" }
  check(slot, "a curve plays it")
  check(S.get(1, "overdrive") == 10, "the setting stays")
  if slot then curves.stop(slot) end
  S.set(1, "overdrive", kept)

  local out = require("ffi").new("uint32_t[1]")
  local function sound(dB)
    N.test.md_test_filter_bench(Overdrive, 0, 0, dB, 0, Blocks, out)
    return out[0]
  end
  local off = sound(0)
  for _, dB in ipairs { 10, 25, 40, 60 } do
    local x = sound(dB)
    check(x ~= off, dB .. " dB is heard")
    if config.get("sound.sample_rate") == 48000 then h:add(("%d dB: %08x"):format(dB, x)) end
  end
  check(sound(0) == off, "off again")
  N.md_watchdog_kick()

  log("hash " .. h:hex())
  return failed == 0
end

return M
