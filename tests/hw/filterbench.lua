-- The TG filter's cost on the Pi: each mode (Synth_Dexed's PluginFx, a
-- filter of its own: native.test's md_test_filter_bench) over 2000 blocks of
-- 64 frames of noise, three times, with the ns a sample and a hash of the
-- output. The classic filter's rows keep their figures and hashes from build
-- to build: a change that makes them slower is a regression (notes/performance.md).
--
-- Usage: tools/deploy.py put tests/hw/filterbench.lua lua/filterbench.lua,
-- then on the console: lua dofile "SD:/lua/filterbench.lua" (a module put after
-- the boot is not found by require)

local N = require "native"
local Blocks = 2000
local hash = require("ffi").new("uint32_t[1]")

local cases = {         -- name, mode, cutoff, resonance, drive, output/poles
  { "classic off", 0, 99, 0, 0, 0 },
  { "classic", 0, 60, 50, 0, 0 },
  { "svf lp", 1, 60, 50, 0, 0 },
  { "svf lp drive", 1, 60, 50, 50, 0 },
  { "svf notch", 1, 60, 50, 50, 3 },
  { "ladder 4", 2, 60, 50, 0, 4 },
  { "ladder 4 drive", 2, 60, 50, 50, 4 },
  { "ladder 2 osc", 2, 60, 99, 50, 2 },
  { "overdrive off", 3, 0, 0, 0, 0 },
  { "overdrive 20", 3, 0, 0, 20, 0 },
  { "overdrive 40", 3, 0, 0, 40, 0 },
}
for _, c in ipairs(cases) do
  local best = math.huge
  for _ = 1, 3 do
    local us = N.test.md_test_filter_bench(c[2], c[3], c[4], c[5], c[6], Blocks, hash)
    if us < best then best = us end
    N.md_watchdog_kick()
  end
  print(("filterbench %-15s %6.2f ns a sample  %08x"):format(c[1], best * 1000 / (Blocks * 64), hash[0]))
end
