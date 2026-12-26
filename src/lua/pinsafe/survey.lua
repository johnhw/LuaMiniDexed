-- survey.lua: what is wired to the header, found without knowing it: each
-- GPIO is looked at pulled up, then pulled down, by the Pi's own weak
-- resistors (about 50 kOhm), which can harm nothing, and only then, where
-- it is safe, driven for a few millionths of a second.
--
--   survey.run(io, opts)    the header surveyed (0.2 s). io: how the pins are
--                           reached (pinguard.io; the host test has a made-up
--                           circuit). opts:
--                             skip       { [gpio] = why }: pins left alone
--                             used       { [gpio] = what }: those the settings
--                                        name: they may be driven to tell a
--                                        short from a resistor
--                             i2c        false: GPIO 2 and 3 are not a bus
--                             elsewhere  fn(found) -> I2C addresses to look for on
--                                        other pins (what is missing), found: those
--                                        on the bus
--                           Returns { pins = { [gpio] = pin }, i2c = bus }
--   survey.leave(io, result, opts)   the pins as they are to be left: those
--                           nothing uses pulled up, so that a knob or a button
--                           on one is seen moving
--
-- A pin:
--   state    "open": it follows the pull: nothing is there, or a switch that
--            is not pressed, or an input (a DAC's), which cannot be told apart
--            "high", "low": something pulls it there
--            "busy": it moves by itself: a signal, or a wire that picks one up
--            "skipped" (why: opts.skip's)
--   hard     true: high or low so firmly that the Pi cannot move it: tied to
--            the supply or to ground, or a switch that is closed
--            false: a resistor. nil: not tried
--   slow     true: a capacitor is on it (or a long cable)
--   linked   the other open pins that move as it is driven: a wire that
--            touches another, or a knob whose middle pin goes nowhere
--
-- A bus that cannot be right is left at once, so that no scan takes long: a line that is
-- low, a clock held for over 0.5 ms, or more than M.MostDevices that answer.
--
-- The bus: { sda_low, scl_low: held so, for good; faulty: it was left (these, or
-- too many answers); freed: a device held SDA
-- and let go; found = { address, ... }; swapped = { address, ... }: what
-- answers with SDA and SCL the other way round; elsewhere = { { sda =, scl =,
-- address = }, ... } }

local bit = require "bit"

local M = {}

-- us each step waits. A 100 nF capacitor on a pin takes 5 ms to follow the
-- pull to a third, so a slow one is waited for
M.SettleUs = 20000
M.FastUs = 100                  -- a pin with no capacitor is there by then
M.WatchUs = 3000                -- looked at for signals
M.DriveUs = 8                   -- a pin driven (what another wire picks up by itself is gone by then)
M.BusyChanges = 3               -- as many changes while nothing is done: busy
M.MostElsewhere = 6             -- pins tried as another I2C bus, two by two
M.MostDevices = 12              -- that answer on one bus: more are no devices, but a fault

local First, Last = 2, 27       -- (0 and 1 are a HAT's own memory: left alone)

local function has(levels, pin) return bit.band(levels, bit.lshift(1, pin)) ~= 0 end

-- The addresses that answer on two pins, of list (default: all a device can have);
-- and true if the bus was left as faulty (then none)
local function scan(io, sda, scl, list)
  local found = {}
  local first, last = 1, list and #list or 0x77 - 0x03 + 1
  for i = first, last do
    local address = list and list[i] or 0x03 + i - 1
    local answer = io.probe(sda, scl, address)
    io.kick()
    if answer == 1 then found[#found + 1] = address end
    if answer < 0 or #found > M.MostDevices then return {}, true end
  end
  return found, false
end

-- The I2C bus on GPIO 2 and 3, which the Pi pulls up by resistors of its own
-- (1.8 kOhm): low there is always wrong
local function look_at_i2c(io, opts, pins)
  local bus = { found = {}, swapped = {}, elsewhere = {} }
  local was = io.recover()
  bus.sda_low, bus.scl_low = bit.band(was, 4) ~= 0, bit.band(was, 8) ~= 0
  bus.freed = bit.band(was, 1) ~= 0 and not bus.sda_low and not bus.scl_low
  bus.faulty = bus.sda_low or bus.scl_low
  if not bus.faulty then
    bus.found, bus.faulty = scan(io, 2, 3)
    if #bus.found == 0 and not bus.faulty then bus.swapped = scan(io, 3, 2) end
  end
  local missing = opts.elsewhere and #bus.swapped == 0 and opts.elsewhere(bus.found) or {}
  if #missing > 0 then
    -- a display's or a DAC's lines are pulled up by its own resistors. (Tried
    -- low first: one tied to the supply must not be pulled down over and over)
    local lines = {}
    for pin = First + 2, Last do
      local p = pins[pin]
      if p.state == "high" and not p.hard and not opts.used[pin] and #lines < M.MostElsewhere then
        local levels = io.try(pin, 0, M.DriveUs)
        io.pull(pin, 1)
        if levels and not has(levels, pin) then lines[#lines + 1] = pin end
      end
    end
    for _, sda in ipairs(lines) do
      for _, scl in ipairs(lines) do
        if sda ~= scl then
          for _, address in ipairs((scan(io, sda, scl, missing))) do
            bus.elsewhere[#bus.elsewhere + 1] = { sda = sda, scl = scl, address = address }
          end
        end
      end
    end
  end
  io.recover()                  -- (the pins the bus's again)
  return bus
end

function M.run(io, opts)
  opts.skip, opts.used = opts.skip or {}, opts.used or {}
  local pins, list = {}, {}
  for pin = First, Last do
    if opts.skip[pin] then
      pins[pin] = { state = "skipped", why = opts.skip[pin] }
    elseif pin <= 3 and opts.i2c ~= false then
      pins[pin] = { state = "skipped", why = "I2C" }
    else
      pins[pin] = {}
      list[#list + 1] = pin
    end
  end

  -- pulled up, then down: where does each go, and does it stay there
  local function pulled(pull)
    for _, pin in ipairs(list) do io.pull(pin, pull) end
    io.wait(M.FastUs)
    local fast = io.levels()
    io.wait(M.SettleUs)
    io.kick()
    return fast, io.levels(), io.watch(M.WatchUs)
  end
  local _, up, changes_up = pulled(1)
  local fast, down, changes_down = pulled(-1)
  local open = {}
  for _, pin in ipairs(list) do
    local p = pins[pin]
    if changes_up[pin] + changes_down[pin] >= M.BusyChanges then
      p.state = "busy"
    elseif has(up, pin) and has(down, pin) then
      p.state = "high"
    elseif has(up, pin) then
      p.state, p.slow = "open", has(fast, pin)
      open[#open + 1] = pin
    elseif has(down, pin) then  -- (against both pulls: it changed in between)
      p.state = "busy"
    else
      p.state = "low"
    end
  end

  -- Which open pins move together. Nothing holds them, so one can be driven;
  -- the others are pulled the other way. Both ways round, or it was chance
  local function moved(level)
    for _, pin in ipairs(open) do io.pull(pin, level == 1 and -1 or 1) end
    io.wait(M.SettleUs)
    local with = {}
    for _, pin in ipairs(open) do
      local levels = io.try(pin, level, M.DriveUs)
      io.pull(pin, level == 1 and -1 or 1)
      io.wait(pins[pin].slow and M.SettleUs or M.FastUs)
      with[pin] = levels
    end
    io.kick()
    return with
  end
  if #open > 1 then
    local high, low = moved(1), moved(0)
    for _, pin in ipairs(open) do
      for _, other in ipairs(open) do
        if other ~= pin and high[pin] and low[pin] and has(high[pin], other) and not has(low[pin], other) then
          pins[pin].linked = pins[pin].linked or {}
          table.insert(pins[pin].linked, other)
        end
      end
    end
  end

  -- How firmly the settings' pins are held
  for _, pin in ipairs(list) do
    local p = pins[pin]
    if opts.used[pin] and (p.state == "high" or p.state == "low") then
      local to = p.state == "low" and 1 or 0
      local levels = io.try(pin, to, M.DriveUs)
      if levels then p.hard = has(levels, pin) ~= (to == 1) end
      io.pull(pin, 1)
    end
  end

  local bus = opts.i2c ~= false and look_at_i2c(io, opts, pins) or nil
  return { pins = pins, i2c = bus }
end

function M.leave(io, result, opts)
  for pin = First, Last do
    local p = result.pins[pin]
    if p.state ~= "skipped" then io.pull(pin, opts.used[pin] and 0 or 1) end
  end
end

return M
