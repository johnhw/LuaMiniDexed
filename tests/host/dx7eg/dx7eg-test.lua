-- Host test of examples/scripts/dx7eg.lua's model of the DX7's EG:
--   * block by block, the same levels as the engine's (dx7eg-env.cpp,
--     Synth_Dexed's env.cpp), for random rates, levels, output levels,
--     rate scaling, sample rates and key ups;
--   * Env:skip (the straight runs at a time) the same as that many
--     Env:sample()s;
--   * Model.curve's points (exact, no tolerance) on the block-by-block
--     gains.
-- Usage: luajit dx7eg-test.lua SCRIPT ENV_BINARY LUA_FOLDER
package.path = arg[3] .. "/?.lua;" .. arg[4] .. "/?.lua;" .. package.path
package.preload.lfs = function() return {} end
package.preload.native = function()     -- (voices.lua asks it for the bytes' ranges: not used here)
  return { md_voice_byte_max = function() return 127 end, md_op_ext_max = function() return 0 end }
end
local Model = assert(loadfile(arg[1]))("model")
local env_bin = arg[2]
math.randomseed(20261222)

local fails, checks = 0, 0
local function check(name, ok, detail)
  checks = checks + 1
  if ok then print("ok: " .. name) else fails = fails + 1 print("FAILED: " .. name .. " " .. (detail or "")) end
end

local function random_case()
  local r, l = {}, {}
  for i = 1, 4 do r[i], l[i] = math.random(0, 99), math.random(0, 99) end
  if math.random(1, 4) == 1 then l[1] = 0 end                   -- (a wait: env.cpp's statics)
  if math.random(1, 5) == 1 then l[3] = l[2] end
  local ol = math.max(0, math.random(0, 127) * 32 - math.random(0, 300))
  return r, l, ol, math.random(0, 27), ({ 44100, 48000, 96000, 192000 })[math.random(1, 4)]
end

-- 1. Against the engine
local Cases, Blocks = 300, 3000
local cases, input = {}, {}
for c = 1, Cases do
  local r, l, ol, rs, rate = random_case()
  local up = math.random(0, Blocks)
  cases[c] = { r, l, ol, rs, rate, up }
  input[c] = ("%d %d %d %d %d %d %d %d %d %d %d %d %d"):format(r[1], r[2], r[3], r[4],
    l[1], l[2], l[3], l[4], ol, rs, rate, up, Blocks)
end
local tmp = os.tmpname()
local f = assert(io.open(tmp, "w")) f:write(table.concat(input, "\n"), "\n") f:close()
local p = assert(io.popen(env_bin .. " < " .. tmp))
local differ, first
for c = 1, Cases do
  local r, l, ol, rs, rate, up = unpack(cases[c])
  local e = Model.env(r, l, ol, rs, rate)
  local bad
  for k = 0, Blocks - 1 do
    if k == up then e:keyup() end
    local want = tonumber(p:read("*l"))
    local got = e:sample()
    if got ~= want and not bad then bad = ("block %d: %s, want %s"):format(k, got, want) end
  end
  if bad then
    differ = (differ or 0) + 1
    first = first or ("case %s: %s"):format(input[c], bad)
  end
end
p:close()
os.remove(tmp)
check(("the engine's levels, %d EGs of %d blocks"):format(Cases, Blocks), not differ, first)

-- 2. Env:skip, and 3. Model.curve
local skip_bad, most = nil, 0
local worst = { [true] = 0, [false] = 0 }       -- [exact]: the curves with every point, and the others
local fewer = 0
for c = 1, 1000 do
  local r, l, ol, rs, rate = random_case()
  local n = math.random(0, 20000)
  local a, b = Model.env(r, l, ol, rs, rate), Model.env(r, l, ol, rs, rate)
  for _ = 1, n do a:sample() end
  b:skip(n)
  if not skip_bad and (a.level ~= b.level or a.ix ~= b.ix or a.static ~= b.static) then
    skip_bad = ("case %d: %d blocks"):format(c, n)
  end
  local up = math.random(1, 2) == 1
  if up then a:keyup() b:keyup() end
  local r2, l2 = Model.opened(r, l)
  local o1, o2 = Model.env(r2, l2, ol, rs, rate), Model.env(r2, l2, ol, rs, rate)
  o1:skip(n) o2:skip(n)
  if up then o1:keyup() o2:keyup() end
  local pts, blocks, all = Model.curve(b, o2, rate, 30000, 0, 1e-6)
  if #pts > most then most = #pts end
  local exact = all <= 64
  if not exact then fewer = fewer + 1 end
  local ms, j = 1000 * Model.Block / rate, 1
  for k = 0, blocks < 30000 and blocks + 10 or blocks do        -- (at rest after: held)
    local v = (a:sample() - o1:sample()) / 2 ^ 21
    local x = k * ms
    while j < #pts and pts[j + 1][1] < x do j = j + 1 end
    local p0, p1 = pts[j], pts[j + 1]
    local y = (not p1 or x >= pts[#pts][1]) and pts[#pts][2]
              or p0[2] + (p1[2] - p0[2]) * (x - p0[1]) / (p1[1] - p0[1])
    worst[exact] = math.max(worst[exact], math.abs(y - v))
  end
end
check("Env:skip as Env:sample, 1000 EGs", not skip_bad, skip_bad)
check(("Model.curve on the levels (worst %.2g steps)"):format(worst[true]), worst[true] < 1e-5)
check(("Model.curve with points left out (%d EGs): within 0.1 step (worst %.2g)"):format(fewer, worst[false]),
      worst[false] <= 0.1 + 1e-9)
check(("Model.curve: 64 points or fewer (most %d)"):format(most), most <= 64)

print(("%d checks, %d failed"):format(checks, fails))
os.exit(fails == 0 and 0 or 1)
