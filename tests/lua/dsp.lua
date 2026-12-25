-- Test of the loops over samples (src/audio/dsp): "test dsp". Those by hand and the plain ones, each
-- against what it should give (audio/dsp/selftest.h; the host test dsp runs the plain ones only).

local ffi = require "ffi"
local N = require "native"
local hash = require "tests.hash"

local M = {}

function M.run(log)
  local h = hash.new()
  local why = ffi.new("char[200]")
  local ok = N.test.md_test_dsp(why, 200) == 1
  if not ok then log("FAILED " .. ffi.string(why)) end
  h:add("the loops" .. (ok and " ok" or " FAILED"))
  log(("hash %s"):format(h:hex()))
  return ok
end

return M
