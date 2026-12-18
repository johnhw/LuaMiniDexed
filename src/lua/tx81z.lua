-- tx81z.lua: an operator's TX81Z frequency system (its extension's
-- "tx81z.*" fields, voices.lua; notes/waves.md): the frequency
-- it gives, as the engine plays it, and the DX7 frequency nearest it.
--
--   tx81z.System                 { dx7 = 0, ratio = 1, fixed = 2 }: the
--                                extension's "tx81z.mode" byte
--   tx81z.SystemName[n]          "dx7", "ratio" or "fixed"
--   tx81z.frequency(system, coarse, fine [, range])
--                                the ratio (ratio: 0.50 to about 27.57)
--                                or the Hz (fixed: 8 to 32640); nil for dx7
--   tx81z.nearest_dx7(mode, x)   the DX7's mode, coarse and fine nearest a
--                                ratio (mode 0) or a fixed frequency in Hz
--                                (mode 1)
--   tx81z.dx7_of(ext)            the same for an extension (ExtSize bytes):
--                                what a voice keeps in its 156 bytes for an
--                                operator on the TX81Z's frequencies, so it
--                                plays near its pitch without its
--                                extension; nil if it has none
--
-- Coarse (0-63) is one of the TX81Z's ratios, a multiple times the
-- YM2151's detune 2; fine (0-15) adds sixteenths of the multiple. The
-- tables are the engine's (src/patches/synth-dexed-waves.diff), asked
-- through md_tx81z_freq.

local ffi = require "ffi"
-- Native and voices are required where used: the host tools load this
-- module.

local M = {}

M.System = { dx7 = 0, ratio = 1, fixed = 2 }
M.SystemName = { [0] = "dx7", "ratio", "fixed" }

local ext, voices
function M.frequency(system, coarse, fine, range)
  if system ~= M.System.ratio and system ~= M.System.fixed then return nil end
  voices = voices or require "voices"
  ext = ext or ffi.new("uint8_t[?]", voices.ExtSize)
  ext[voices.ExtFreqSystem], ext[voices.ExtCoarse] = system, coarse
  ext[voices.ExtFine], ext[voices.ExtRange] = fine, range or 0
  return require("native").md_tx81z_freq(ext)   -- (not at the top: the host tools load this)
end

function M.nearest_dx7(mode, x)
  if mode ~= 0 then                     -- 10 ^ (coarse % 4 + fine / 100) Hz
    local k = math.floor(math.log10(x) * 100 + 0.5)
    k = math.max(0, math.min(399, k))
    return mode, math.floor(k / 100), k % 100
  end
  -- (coarse 0: 0.5) x (1 + fine / 100): for each coarse, the fine
  -- nearest in log, either side of x / coarse
  local target, best, bc, bf = math.log(x), math.huge, 0, 0
  for c = 0, 31 do
    local base = c == 0 and 0.5 or c
    local f0 = math.max(0, math.min(99, math.floor((x / base - 1) * 100)))
    for f = f0, math.min(99, f0 + 1) do
      local d = math.abs(math.log(base * (1 + f / 100)) - target)
      if d < best then best, bc, bf = d, c, f end
    end
  end
  return mode, bc, bf
end

function M.dx7_of(p)
  voices = voices or require "voices"
  local system = p[voices.ExtFreqSystem]
  local x = M.frequency(system, p[voices.ExtCoarse], p[voices.ExtFine], p[voices.ExtRange])
  if not x then return nil end
  return M.nearest_dx7(system == M.System.fixed and 1 or 0, x)
end

return M
