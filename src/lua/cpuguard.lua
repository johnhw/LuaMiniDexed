-- cpuguard.lua: fewer voices before the sound can break up (setting
-- engine.cpu_guard). A chunk of audio that takes longer than its time is
-- heard as a click or a gap; giving up notes is better.
--
-- Once a second (M.Period) it looks at three things, and caps every TG's
-- voices at the least any of them asks for:
--
--   Heat, before the Pi slows: the Pi drops to its lowest clock above
--   socmaxtemp (cmdline.txt), where a Pi 4 takes 2.5 times as long over a
--   chunk. From M.Warm degrees below that, the cap is M.WarmPart of the
--   most any TG plays, falling to M.HotPart at socmaxtemp, so the Pi plays
--   less and cools. It rises again as the Pi cools, M.Hysteresis degrees
--   behind (the reading moves by a degree either way).
--
--   Load, at full speed: when the longest chunk since the last look took
--   over M.Busy of its time, a quarter of the voices go. After M.Hold ms
--   with every chunk under M.Easy of its time, a step comes back.
--
--   Slowed anyway (too hot, or the supply too low, which no temperature
--   warns of): below M.Slow of the most the clock can be, half the voices
--   go, and half again while the chunks still take over M.Busy of their
--   time. All come back after M.SlowHold ms at full speed (a supply on the
--   edge slows it and lets it go again every second or so).
--
-- It also looks, every M.PowerEvery looks, whether the supply's voltage has
-- been too low, and says so once (a problem the user sees): a weak supply or a
-- thin cable slows the Pi, and is behind many a USB or SD card fault.
--
-- Never fewer than M.Least. Each change is logged, with its reason. The
-- notes given up fade out over a block (no click): those released and
-- quietest first, keys held last (md_voices_set, the adapter's SetVoices).
--
--   cpuguard.configure(cfg)   starts or stops it, as engine.cpu_guard
--                             says (main.lua's boot; again when it changes)
--   cpuguard.start(cfg), cpuguard.stop()
--   cpuguard.begin(cfg)   as start, without the timer: tests then call step
--   cpuguard.clock()  -> the CPU's clock now and the most it can be, in MHz
--                     (0, 0: none to read, as in QEMU)
--   cpuguard.temperature()   -> the SoC's degrees C now, and socmaxtemp (0:
--                     none to read). Each reading asks the firmware (a
--                     mailbox call, about 1 ms): a screen reads them every
--                     second or so, not every frame
--   cpuguard.state()  -> { on, slowed, hot, busy, voices, clock, most,
--                          temperature, limit }
--   cpuguard.step(s)  one look, at s = { clock, most, temperature, limit,
--                     longest, low_power } (cpuguard.sense()); tests give
--                     their own
--   cpuguard.longest_us   the longest chunk (us) in the last look's second
--                     (nil while it is off): the audio's load, for a screen

local native = require "native"
local sched = require "sched"
local config = require "config"
local hooks = require "hooks"
local fault = require "fault"
local log = require("util").logger("cpuguard")

local M = {}

M.Period = 1000         -- ms between looks
M.Warm = 6              -- degrees below socmaxtemp where the heat cap starts
M.WarmPart = 0.75       -- the part of the voices kept there,
M.HotPart = 0.25        -- and at socmaxtemp
M.Hysteresis = 3        -- degrees the Pi cools before the heat cap rises
M.Busy = 0.9            -- a chunk over this part of its time: fewer voices
M.Easy = 0.7            -- every chunk under this part for M.Hold: more again
M.Hold = 30000          -- ms
M.MaxHold = 480000      -- ms: M.Hold doubles, up to this, while each step
                        -- back is soon busy again (a load on the edge)
M.Slow = 0.8            -- slowed: below this part of the most the clock can be
M.SlowHold = 5000       -- ms at full speed before the voices given up come back
M.PowerEvery = 10       -- looks between asking of the supply (1 ms each)
M.Least = 2             -- the fewest voices per TG it goes down to

local task
local budget = 0        -- us a chunk may take
local full = 0          -- the most voices a TG plays, uncapped
local heat = 0          -- the temperature the heat cap goes by (0: none)
local heatcap, loadcap, slowcap -- nil: no cap of that kind
local fast = 0          -- ms at full speed since it was slowed
local easy = 0          -- ms that every chunk has been easy
local hold = nil        -- the wait now (M.Hold, longer after a step back undone)
local raised = nil      -- ms since the last step back (nil: long ago)
local cap               -- the cap applied (nil: none)
local looks = 0         -- since the supply was asked of
local power_told = false
local last = {}         -- the last look's readings (step's s), for the log

local function maxnotes()
  return config.platform.MaxNotes
end

-- The most voices a TG plays (its polyphony, capped)
local function largest()
  local n = 0
  for tg = 1, native.md_tg_count() do n = math.max(n, native.md_tg_voices(tg)) end
  return n
end

local function least(...)
  local n
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if v and (not n or v < n) then n = v end
  end
  return n
end

local function floor(n)
  return math.max(M.Least, math.floor(n))
end

M.longest_us = nil

function M.clock()
  return native.md_cpu_clock(0), native.md_cpu_clock(1)
end

function M.temperature()
  return native.md_cpu_temperature(0), native.md_cpu_temperature(1)
end

function M.sense()
  -- (the window is this module's: md_audio_chunk_max(2) starts it again)
  M.longest_us = native.md_audio_chunk_max(2)
  local s = { longest = M.longest_us }
  s.clock, s.most = M.clock()
  s.temperature, s.limit = M.temperature()
  if not power_told then
    if looks == 0 then s.low_power = native.md_power_low() == 1 end
    looks = (looks + 1) % M.PowerEvery
  end
  return s
end

function M.state()
  local s = { on = task ~= nil, slowed = slowcap ~= nil, hot = heatcap ~= nil,
              busy = loadcap ~= nil, voices = largest() }
  s.clock, s.most = M.clock()
  s.temperature, s.limit = M.temperature()
  return s
end

-- The heat cap at temperature t (nil: none), with socmaxtemp limit
local function heat_voices(t, limit)
  local from = limit - M.Warm
  if t < from then return nil end
  local x = math.min(1, (t - from) / M.Warm)
  return floor(full * (M.WarmPart + (M.HotPart - M.WarmPart) * x))
end

-- Applies the least of the caps, and logs why it changed
local function apply(why)
  local want = least(heatcap, loadcap, slowcap)
  if want == cap then return end
  local s = last
  native.md_box_add("guard", want or full, s.temperature or 0)
  if want then
    native.md_voices_set(want)
    log.warn("%s (%d C, %d MHz): at most %d notes per TG, not %d",
      why, s.temperature or 0, s.clock or 0, want, full)
  else
    native.md_voices_set(maxnotes())
    log("%s (%d C, %d MHz): %d notes per TG again",
      why, s.temperature or 0, s.clock or 0, largest())
  end
  cap = want
end

function M.step(s)
  last = s
  if not cap then full = largest() end  -- uncapped: what it plays now
  local over = budget > 0 and s.longest > budget * M.Busy

  if s.low_power and not power_told then
    power_told = true
    fault.warn("power", "the supply's voltage was too low: use a stronger supply or a shorter cable")
  end

  -- Heat: the cap goes by the hottest reading, falling M.Hysteresis
  -- behind as it cools
  if s.limit > 0 and s.temperature > 0 then
    if s.temperature > heat then
      heat = s.temperature
    elseif s.temperature <= heat - M.Hysteresis then
      heat = s.temperature + M.Hysteresis - 1
    end
    local want = heat_voices(heat, s.limit)
    if want ~= heatcap then
      local rising = not heatcap or (want and want < heatcap)
      heatcap = want
      apply(("%s (it slows at %d C)"):format(rising and "warm" or "cooler", s.limit))
    end
  end

  -- Slowed: half, and half again while still too slow
  if s.most > 0 and s.clock > 0 and s.clock < s.most * M.Slow then
    fast = 0
    if not slowcap then
      slowcap = floor((cap or full) / 2)
      apply("the CPU is slowed")
    elseif over and slowcap > M.Least then
      slowcap = floor(math.min(slowcap, cap or full) / 2)
      apply(("still too slow (a chunk took %d of %d us)"):format(s.longest, budget))
    end
    return
  elseif slowcap then
    fast = fast + M.Period
    if fast >= M.SlowHold then
      slowcap = nil
      apply("the CPU is back at full speed")
    end
  end

  -- Load at full speed: a quarter less when a chunk was near its time;
  -- a step back after M.Hold of easy chunks
  hold = hold or M.Hold
  if over then
    if raised and raised < 2 * hold then        -- the step back was too far:
      hold = math.min(hold * 2, M.MaxHold)      -- wait longer next time
    end
    raised = nil
    easy = 0
    local now = cap or full
    if now > M.Least then
      loadcap = floor(now * 3 / 4)
      apply(("busy (a chunk took %d of %d us)"):format(s.longest, budget))
    end
  else
    if raised then
      raised = raised + M.Period
      if raised >= 4 * hold then raised, hold = nil, M.Hold end   -- settled
    end
    if loadcap then
      -- easy seconds count in full; seconds neither busy nor easy a
      -- quarter (a load that does not shrink with the notes, between
      -- M.Easy and M.Busy, kept the cap down for good)
      if budget > 0 and s.longest < budget * M.Easy then
        easy = easy + M.Period
      elseif budget > 0 then
        easy = easy + M.Period / 4
      end
      if easy >= hold then
        easy = 0
        local more = math.ceil(loadcap * 4 / 3)
        loadcap = more < full and more or nil
        raised = 0
        apply("less busy")
      end
    end
  end
end

function M.begin(cfg)
  M.stop()
  local _, us = config.audio_chunk(cfg)
  budget = us
  full, heat, easy = largest(), 0, 0
  hold, raised = M.Hold, nil
  native.md_audio_chunk_max(2)               -- the window starts now
end

function M.start(cfg)
  M.begin(cfg)
  -- No clock to watch (QEMU): its chunk times say nothing of a Pi's. (A
  -- Pi whose clock is fixed, the throttle not dynamic, has no most, but
  -- a measured clock: the load and the heat are watched still)
  if native.md_cpu_clock(1) == 0 and native.md_cpu_clock(0) == 0 then return end
  task = sched.every(M.Period, function() M.step(M.sense()) end)
  task.keep = true              -- (through a System Reset)
end

function M.stop()
  if task then task:cancel() end
  task = nil
  M.longest_us = nil
  heatcap, loadcap, slowcap, cap = nil, nil, nil, nil
  -- (always: C++ keeps the cap of the Lua state before a full reset)
  native.md_voices_set(maxnotes())
end

function M.configure(cfg)
  if cfg.engine.cpu_guard then M.start(cfg) else M.stop() end
end

-- A System Reset: the load cap goes (a known state; it comes back if the
-- load is still there). The heat's and a slowed CPU's stay: they are the
-- Pi's state, not the guard's
hooks.on_release("cpuguard", nil, function()
  easy, hold, raised = 0, M.Hold, nil
  if loadcap then
    loadcap = nil
    apply("a System Reset")
  end
end)

-- The settings this module applies at once when they change (config.set)
config.on_change("engine.cpu_guard", M.configure)

return M
