-- Test of the quick path for the DX7's algorithms (src/cores/dexed/fm_fast.h):
-- random voices, notes and changes, each played by it and by the engine's
-- own render (md_test_quick_notes), are the same samples. Run with the
-- console command "test quicknotes".
--
-- Each DX7 algorithm four times: as it is, with notes at gains of their own,
-- with operator gains, and with the bend, the wheel and operators switched.
-- Then all that again with waves on some of the operators (notes/waves.md).
-- Then oversampled 2 to 32 times, with waves and without, against the kernels called N times a block
-- (notes/oversampling.md): each algorithm once for each factor, of those
-- kinds in turn. The hash covers the results and the samples.

local ffi = require "ffi"
local N = require "native"
local hash = require "tests.hash"

local M = {}

local Calls, OverCalls = 60, 12
local kinds = { "plain", "note gains", "operator gains", "bend, wheel, switches",
                "waves", "waves, note gains", "waves, operator gains", "waves, bend, wheel, switches" }

function M.run(log)
  local h, failed = hash.new(), 0
  local out = ffi.new("uint32_t[1]")
  local rate = require("config").current.sound.sample_rate
  for k = 0, 7 do
    local bad = {}
    for alg = 0, 31 do
      local n = N.test.md_test_quick_notes(k * 32 + alg, Calls, rate, 1, out)
      if n ~= 0 then bad[#bad + 1] = ("%d (%d of %d)"):format(alg + 1, tonumber(n), Calls) end
      h:add(("%08x"):format(out[0]))
      N.md_watchdog_kick()
    end
    h:add(#bad)
    if #bad > 0 then
      failed = failed + #bad
      log(("FAILED %s: algorithms %s differ"):format(kinds[k + 1], table.concat(bad, ", ")))
    end
  end
  for i = 0, 9 do
    local over, waves = 2 ^ (i % 5 + 1), i >= 5
    local bad = {}
    for alg = 0, 31 do
      local n = N.test.md_test_quick_notes((alg + over) % 4 * 32 + alg + (waves and 128 or 0), OverCalls, rate, over, out)
      if n ~= 0 then bad[#bad + 1] = ("%d (%d of %d)"):format(alg + 1, tonumber(n), OverCalls) end
      h:add(("%08x"):format(out[0]))
      N.md_watchdog_kick()
    end
    h:add(#bad)
    if #bad > 0 then
      failed = failed + #bad
      log(("FAILED %dx%s: algorithms %s differ"):format(over, waves and " with waves" or "", table.concat(bad, ", ")))
    end
  end
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
