-- Test of the TG filters' quicker ways (src/audio/tgfilter.cpp): the two sides done
-- together are what each alone gives (to the bit, or but for rounding), the filters with no drive what they give with one
-- too small to tell, at random settings (md_test_filters); and the classic's own
-- arctangent is the library's, bit for bit (md_test_arctan: here some of the floats; all
-- of them when it was made). Run with the console command "test filters".

local ffi = require "ffi"
local N = require "native"
local hash = require "tests.hash"

local M = {}

local modes = { "classic", "svf", "ladder" }

function M.run(log)
  local h, failed = hash.new(), 0
  local out = ffi.new("uint32_t[1]")
  for seed = 0, 23 do
    local n = tonumber(N.test.md_test_filters(seed, 200, out))
    h:add(n) h:add(("%08x"):format(out[0]))
    if n ~= 0 then
      failed = failed + 1
      log(("FAILED %s%s, seed %d: %d of 200 calls differ"):format(modes[seed % 3 + 1],
        math.floor(seed / 3) % 2 == 1 and " with drive" or "", seed, n))
    end
    N.md_watchdog_kick()
  end
  -- (0 to infinity)
  local n = tonumber(N.test.md_test_arctan(0, 0x7f800001, 4001))
  h:add(n)
  if n ~= 0 then failed = failed + 1 log(("FAILED arctangent: %d floats differ"):format(n)) end
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
