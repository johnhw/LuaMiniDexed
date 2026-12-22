-- gpio.lua: GPIO pins for scripts (LEDs, relays, buttons of one's own).
--
--   gpio.read(pin)                 0 or 1 (an input with pull-up; an output
--                                  reads back its level)
--   gpio.write(pin, level)         makes it an output: level true/1 high;
--                                  true
--   gpio.pulse(pin, ms [, level])  level (default high) for ms, then the
--                                  other; true
--
-- Each returns nil and why for a pin that is not one (0..53).
--
-- Pins are Broadcom (BCM) numbers, 0..53. Pins the hardware uses (the
-- sound device, the display, the buttons) are not checked: choose free
-- ones. The MIDI LED is a setting (midi_led in minidexed.lua): C++'s MIDI
-- handler flashes it.

local native = require "native"
local sched = require "sched"

local M = {}

local function no_pin(pin)
  return nil, ("GPIO %s: not a pin (0..53)"):format(tostring(pin))
end

function M.read(pin)
  local v = type(pin) == "number" and native.md_gpio_read(pin) or -1
  if v < 0 then return no_pin(pin) end
  return v
end

-- A level as given (true or a number other than 0: high)
local function is_high(level)
  return level == true or (type(level) == "number" and level ~= 0)
end

function M.write(pin, level)
  if type(pin) ~= "number" or native.md_gpio_write(pin, is_high(level) and 1 or 0) == 0 then
    return no_pin(pin)
  end
  return true
end

function M.pulse(pin, ms, level)
  local high = level == nil or is_high(level)
  local ok, err = M.write(pin, high)
  if not ok then return nil, err end
  -- the end of the pulse: the system's task, kept through a reset (as
  -- the script's, its release cancelled it: the pin stayed set)
  local ok2, t = require("hooks").as(nil, sched.after, ms, function() M.write(pin, not high) end)
  if not ok2 then M.write(pin, not high); error(t, 2) end
  t.keep = true
  return true
end

return M
