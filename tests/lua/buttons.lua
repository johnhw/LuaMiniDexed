-- Test of the button state machine (lua/buttons.lua). Run with the console
-- command "test buttons".
--
-- Explicit checks of each behaviour (each logs a line only if it fails),
-- then generated sequences of pin levels (presses and releases of lengths
-- around the debounce time and the timeouts) for several timeouts and
-- event bindings. The hash covers the checks and the events of every
-- sequence.

local buttons = require "buttons"
local hash = require "tests.hash"

local M = {}

-- Timeouts in ms: { double, long }; the config default is 400 and 600
local Timeouts = { { 4, 6 }, { 1, 3 }, { 3, 3 }, { 0, 0 }, { 0, 2.5 }, { 2.5, 2.6 },
       { 400, 600 }, { 10000, 20000 } }

-- Event bindings { click, double click, long press } (0: none)
local Bindings = { { 1, 0, 0 }, { 1, 2, 0 }, { 1, 2, 3 }, { 0, 0, 3 }, { 0, 2, 0 },
       { 1, 0, 3 }, { 0, 0, 0 } }

-- A sequence of levels, one per step of 0.1 ms: presses and releases of
-- random lengths, scaled to the timeouts so that all paths are reached
local function sequence(rnd, double, long, steps)
  local levels, level = {}, 1
  local scale = math.max(long * 10, 30)
  while #levels < steps do
    local r = rnd()
    local len
    if r < 0.3 then
      len = math.floor(rnd() * 25) + 1          -- around the debounce
    elseif r < 0.7 then
      len = math.floor(rnd() * (double * 10 + 25)) + 1  -- within double click
    else
      len = math.floor(rnd() * (scale * 1.5)) + 1       -- up to past long press
    end
    for _ = 1, len do levels[#levels + 1] = level end
    level = 1 - level
  end
  return levels
end

-- A small LCG, so the sequences are the same every run
local function rng(seed)
  local s = seed
  return function()
    s = (s * 1103515245 + 12345) % 2147483648
    return s / 2147483648
  end
end

-- Runs a button through presses: a list of { level, ms } held in turn,
-- stepped every dt ms. Returns the events as "time:event" (time in ms,
-- rounded).
local function play(b, script, dt)
  local out, now = {}, 1000
  for _, s in ipairs(script) do
    local stop = now + s[2]
    while now < stop - 1e-9 do
      local e = buttons.step(b, s[1], now)
      if e then out[#out + 1] = ("%d:%s"):format(math.floor(now + 0.5) - 1000, e) end
      now = now + dt
    end
  end
  return table.concat(out, " ")
end

local function button(double, long, click, dbl, lng)
  return buttons.new { double = double, long = long, click = click,
           double_click = dbl, long_press = lng }
end

-- (at a debounce of 2 ms: the sequences are made around it, and the shorter
-- timeouts)
function M.run(log)
  local debounce = buttons.DebounceMs
  buttons.DebounceMs = 2
  local ok, passed = pcall(M.checks, log)
  buttons.DebounceMs = debounce
  if not ok then error(passed, 0) end
  return passed
end

function M.checks(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name):add(tostring(got))
  end

  local short = { { 0, 50 }, { 1, 1000 } }              -- a 50 ms press
  local double = { { 0, 50 }, { 1, 100 }, { 0, 50 }, { 1, 1000 } }
  local hold = { { 0, 9000 }, { 1, 1000 } }             -- held 9 s

  -- Press and release fire at once, with the click on the same release
  do
    local b = buttons.new { double = 400, long = 600, click = "C", press = "P", release = "R" }
    local out = {}
    for _, s in ipairs { { 0, 1000 }, { 0, 1003 }, { 1, 1050 }, { 1, 1053 } } do
      local a1, a2 = buttons.step(b, s[1], s[2])
      if a1 then out[#out + 1] = a1 .. (a2 or "") end
    end
    check("press and release", table.concat(out, " "), "P CR")
    local p = buttons.new { double = 400, long = 600, release = "R" }
    buttons.step(p, 0, 1000); buttons.step(p, 0, 1003)
    check("release alone", buttons.step(p, 1, 1050), "R")
  end

  -- A click on release, with no double click bound
  check("click", play(button(400, 600, "C"), short, 1), "50:C")
  -- With a double click bound, a single click waits for its timeout
  check("click waits", play(button(400, 600, "C", "D"), short, 1), "400:C")
  check("double click", play(button(400, 600, "C", "D"), double, 1), "200:D")
  -- A double click without its own binding is still not two clicks
  check("double unbound", play(button(400, 600, "C"), double, 1), "50:C 200:C")
  -- Long press fires while held, and the release does nothing more
  check("long press", play(button(400, 600, "C", "D", "L"), hold, 1), "600:L")
  -- Held long with no long press bound: a click on release
  check("long hold clicks", play(button(400, 600, "C"), hold, 1), "9000:C")
  check("long hold clicks 2", play(button(400, 600, "C", "D"), hold, 1), "9000:C")
  -- Timeouts above 6553 ms (the old 16-bit step counter) end
  check("long timeout", play(button(1000, 8000, "C", nil, "L"), hold, 1), "8000:L")
  -- The step rate does not matter: 0.1 ms, 1 ms, 7 ms steps
  check("rate 0.1", play(button(400, 600, "C", "D"), short, 0.1), "400:C")
  check("rate 7", play(button(400, 600, "C", "D"), short, 7), "406:C")
  check("rate long", play(button(400, 600, "C", "D", "L"), hold, 0.1), "600:L")
  -- Bounces within the debounce time are ignored
  check("debounce", play(button(400, 600, "C"),
    { { 0, 0.5 }, { 1, 0.5 }, { 0, 50 }, { 1, 1000 } }, 0.1), "51:C")

  -- A hold: once a press, at its time, whatever else the press made, and nothing as it is let go
  do
    local twice = { { 0, 3000 }, { 1, 100 }, { 0, 3000 }, { 1, 1000 } }
    local function holder(long) return buttons.new { double = 400, long = 600, hold_time = 2000, hold = "H", long_press = long } end
    check("hold", play(holder(), twice, 1), "2000:H 5100:H")
    check("hold after a long press", play(holder "L", twice, 1), "600:L 2000:H 3700:L 5100:H")
    check("not held long enough", play(holder(), { { 0, 1900 }, { 1, 3000 } }, 1), "")
  end

  local cases, steps_total, events_total = 0, 0, 0
  for ti, t in ipairs(Timeouts) do
    for bi, bind in ipairs(Bindings) do
      for seed = 1, 3 do
        local steps = t[2] > 100 and 40000 or 4000
        local seq = sequence(rng(ti * 100 + bi * 10 + seed), t[1], t[2], steps)
        local b = button(t[1], t[2], bind[1] ~= 0 and bind[1] or nil,
          bind[2] ~= 0 and bind[2] or nil, bind[3] ~= 0 and bind[3] or nil)
        cases = cases + 1
        local events = {}
        for i = 1, #seq do
          local e = buttons.step(b, seq[i], i / 10) or 0
          if e ~= 0 then
            events[#events + 1] = i .. ":" .. e
            events_total = events_total + 1
          end
        end
        h:add(table.concat(events, " "))
        steps_total = steps_total + #seq
      end
    end
  end
  log(("%d checks, %d failed; %d cases, %d steps, %d events"):format(count, failed,
    cases, steps_total, events_total))
  log("hash " .. h:hex())
  return failed == 0
end

return M
