-- Test of the CPU guard (lua/cpuguard.lua) with readings made up: the heat
-- cap before the Pi slows, the load cap at full speed and the cut when
-- slowed, each on its own and together. Run with the console command
-- "test cpuguard". QEMU has no clock or temperature to read; the guard's
-- step is given them instead. Leaves the guard as the settings say.

local N = require "native"
local config = require "config"
local guard = require "cpuguard"
local hash = require "tests.hash"

local M = {}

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

  local saved = {}
  for _, k in ipairs { "Period", "Warm", "WarmPart", "HotPart", "Hysteresis",
           "Busy", "Easy", "Hold", "Slow", "SlowHold", "Least" } do
    saved[k] = guard[k]
  end
  guard.Period, guard.Hold, guard.SlowHold = 1000, 3000, 2000

  -- 128 frames at 48 kHz: 2666 us a chunk
  local cfg = { sound = { chunk_size = 256, sample_rate = 48000, quad_dac_8chan = false } }
  guard.begin(cfg)
  local full = N.test.md_voices_get() >= 64 and N.md_tg_voices(1) or 0
  check(full >= 16, "no cap at the start")
  h:add("full " .. full)

  local temp, clock, longest = 50, 1500, 1000
  local function step(what)
    guard.step { clock = clock, most = 1500, temperature = temp, limit = 78,
           longest = longest }
    local v = N.md_tg_voices(1)
    h:add(("%s: %d C %d MHz %d us -> %d"):format(what, temp, clock, longest, v))
    return v
  end
  local function capped() return N.test.md_voices_get() < 64 end

  -- Heat: nothing below 72; 3/4 there, falling to 1/4 at 78
  check(step("cool") == full and not capped(), "cool: no cap")
  temp = 71
  check(step("71") == full, "71: no cap")
  temp = 72
  check(step("72") == math.floor(full * 0.75), "72: three quarters")
  temp = 75
  check(step("75") == math.floor(full * 0.5), "75: half")
  temp = 78
  check(step("78") == math.floor(full * 0.25), "78: a quarter")
  -- cooling: the cap stays until 3 degrees down
  temp = 76
  check(step("76") == math.floor(full * 0.25), "76: still a quarter")
  temp = 75
  local v = step("75 again")
  check(v > math.floor(full * 0.25) and v < full, "75: more, but not all")
  temp = 70
  check(step("70") == math.floor(full * 0.75), "70: three quarters (hysteresis)")
  temp = 68
  check(step("68") == full and not capped(), "68: no cap")
  check(guard.state().hot == false, "state: not hot")

  -- Load at full speed: a quarter less at once, back after 3 s easy
  longest = 2500
  check(step("busy") == math.floor(full * 0.75), "busy: a quarter less")
  local busy2 = math.floor(math.floor(full * 0.75) * 3 / 4)
  check(step("busy again") == busy2, "still busy: less again")
  longest = 2000                -- neither busy nor easy
  step("middling"); step("middling"); step("middling")
  check(N.md_tg_voices(1) == busy2, "middling: no change")
  longest = 1000
  step("easy"); step("easy")
  check(step("easy") > busy2, "easy 3 s: a step back")
  for _ = 1, 9 do step("easy") end
  check(N.md_tg_voices(1) == full and not capped(), "easy longer: no cap")
  for _ = 1, 12 do step("settled") end

  -- A load neither busy nor easy (a cost that does not shrink with the
  -- notes): the cap still lifts, at a quarter of the pace
  longest = 2500
  check(step("busy (2)") == math.floor(full * 0.75), "busy (2): a quarter less")
  longest = 2000
  for _ = 1, 11 do step("middling (2)") end
  check(N.md_tg_voices(1) == math.floor(full * 0.75), "middling 11 s: still capped")
  check(step("middling (2)") == full and not capped(), "middling 12 s: a step back")
  -- Busy again at once: the next wait is twice as long
  longest = 2500
  check(step("busy (3)") == math.floor(full * 0.75), "busy at once: a quarter less")
  longest = 1000
  for _ = 1, 5 do step("easy (3)") end
  check(N.md_tg_voices(1) == math.floor(full * 0.75), "easy 5 s: still capped (waits 6)")
  check(step("easy (3)") == full and not capped(), "easy 6 s: a step back")
  for _ = 1, 24 do step("settled (2)") end

  -- Slowed: half at once, half again while too slow, all back at speed
  clock, longest = 600, 1000
  check(step("slowed") == math.floor(full / 2), "slowed: half")
  check(guard.state().slowed, "state: slowed")
  longest = 2600
  check(step("slowed, busy") == math.floor(math.floor(full / 2) / 2), "slowed and busy: a quarter")
  longest = 1000
  check(step("slowed, fine") == math.floor(math.floor(full / 2) / 2), "slowed, fine: no change")
  local half2 = N.md_tg_voices(1)
  clock = 1500
  check(step("full speed 1 s") == half2, "full speed for a second: still capped")
  clock = 600
  step("slowed again")
  clock = 1500
  check(step("full speed 1 s") == half2, "slowed each second: no notes back and gone again")
  check(step("full speed 2 s") == full and not capped(), "full speed: no cap")

  -- Together: warm and slowed; back at speed the heat cap stays
  temp = 75
  check(step("warm") == math.floor(full * 0.5), "warm: half")
  clock = 600
  check(step("warm, slowed") == math.floor(math.floor(full * 0.5) / 2), "warm and slowed: half of that")
  clock = 1500
  step("warm, full speed 1 s")
  check(step("warm, full speed") == math.floor(full * 0.5), "back at speed: the heat cap")

  -- Never fewer than Least
  temp, clock, longest = 78, 600, 2600
  for _ = 1, 6 do step("all at once") end
  check(N.md_tg_voices(1) == guard.Least, "never fewer than Least")

  -- Stop: no cap
  guard.stop()
  check(N.test.md_voices_get() == 64 and N.md_tg_voices(1) == full, "stopped: no cap")

  -- A full reset: C++ keeps the cap of the Lua state before, which this
  -- one's guard knows nothing of
  N.md_voices_set(8)
  guard.begin(cfg)
  check(N.test.md_voices_get() == 64 and N.md_tg_voices(1) == full, "started: a cap left from before a full reset lifted")
  guard.stop()

  -- The supply's voltage too low: said once
  local fault = require "fault"
  local told = fault.problem_count
  for _ = 1, 2 do
    guard.step { clock = 1500, most = 1500, temperature = 50, limit = 78, longest = 1000, low_power = true }
  end
  check(fault.problem_count == told + 1, "a weak supply: said once")
  table.remove(fault.problems)

  for k, value in pairs(saved) do guard[k] = value end
  if config.current then guard.configure(config.current) end
  log(("%d failed checks"):format(failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
