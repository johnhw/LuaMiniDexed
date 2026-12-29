-- rng.lua: random numbers, new at each start, or the same again from a seed.
--
--   rng.start(cfg)     at the start: math.random begins somewhere new each time, or at the setting
--                      lua.random_seed, for the same again (LuaJIT begins each start alike)
--   rng.seed           the number it began from, 1 to rng.MostSeed: the log says it, to have it back
--   rng.fresh()        another such number, from math.random
--   rng.new(seed)      a generator of its own, which nothing else draws from: the same seed (any whole
--                      number), the same numbers. r() from 0 to 1 (below it), r(n) whole, 1 to n,
--                      r(m, n) m to n, as math.random's
--
-- math.random is everybody's: an arpeggio, a voice made at random. What a script is to play the
-- same again from a number has a generator of its own.

local bit = require "bit"
local native = require "native"
local log = require("util").logger("random")

local M = {}

M.MostSeed = 999999             -- (one that can be read, told and dialled)

function M.new(seed)
  local x = (seed * 2654435761) % 4294967296
  if x == 0 then x = 1 end
  return function(m, n)
    x = bit.bxor(x, bit.lshift(x, 13))
    x = bit.bxor(x, bit.rshift(x, 17))
    x = bit.bxor(x, bit.lshift(x, 5))
    local r = (x % 1000003) / 1000003
    if not m then return r end
    if not n then m, n = 1, m end
    return m + math.floor(r * (n - m + 1))
  end
end

function M.fresh() return math.random(M.MostSeed) end

function M.start(cfg)
  local seed = cfg.lua.random_seed
  if seed == 0 then
    -- (the hardware's, drawn once a boot; and the time, as Lua may start again within one)
    local session = tonumber((require("hardware").session or "0"):sub(-8), 16) or 0
    seed = (session + tonumber(native.md_clock_us())) % M.MostSeed + 1
  end
  M.seed = seed
  math.randomseed(seed)
  log("the numbers of this start: lua.random_seed = %d has them again", seed)
end

return M
