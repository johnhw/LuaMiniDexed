-- gpio.lua: GPIO pins for scripts (LEDs, relays, buttons of one's own).
--
--   gpio.read(pin)                 0 or 1 (an input with pull-up; an output
--                                  reads back its level)
--   gpio.write(pin, level)         makes it an output: level true/1 high;
--                                  true
--   gpio.pulse(pin, ms [, level])  level (default high) for ms, then the
--                                  other; true
--
-- Each returns nil and why for a pin that is not one (0..27), or one the
-- hardware the settings name takes (config.pins_used: serial MIDI, the I2S
-- DAC, I2C, the display, the controls, the LEDs), or to write one that was
-- found shorted at power on (config.pins_bad): reading one made it an
-- input and writing an output, and an I2S DAC's clock pin read stopped the
-- sound until a reboot.
--
-- Pins are Broadcom (BCM) numbers, 0..27: those of the header (the others are the Pi's own:
-- its SD card, Wi-Fi, headphones). The MIDI LED is a setting
-- (midi_led in minidexed.lua): C++'s MIDI handler flashes it.

local native = require "native"
local config = require "config"
local hooks = require "hooks"
local sched = require "sched"

local M = {}

local function no_pin(pin)
  local used = type(pin) == "number" and config.pins_used[pin]
  if used then return nil, ("GPIO %d: %s uses it"):format(pin, used) end
  local bad = type(pin) == "number" and config.pins_bad[pin]
  if bad then return nil, ("GPIO %d: %s, so it is not driven"):format(pin, bad) end
  return nil, ("GPIO %s: not a pin of the header (0..%d)"):format(tostring(pin), config.MostPin)
end

local function in_use(pin)
  return config.pins_used[pin] ~= nil
end

M.taken = {}                    -- [pin] = true: read or written since the start (pinsafe.lua leaves it alone)

function M.read(pin)
  if type(pin) == "number" then M.taken[pin] = true end
  local v = type(pin) == "number" and not in_use(pin) and native.md_gpio_read(pin) or -1
  if v < 0 then return no_pin(pin) end
  return v
end

-- A level as given (true or a number other than 0: high)
local function is_high(level)
  return level == true or (type(level) == "number" and level ~= 0)
end

function M.write(pin, level)
  if type(pin) ~= "number" or in_use(pin) or config.pins_bad[pin]
     or native.md_gpio_write(pin, is_high(level) and 1 or 0) == 0 then
    return no_pin(pin)
  end
  M.taken[pin] = true
  return true
end

function M.pulse(pin, ms, level)
  local high = level == nil or is_high(level)
  local ok, err = M.write(pin, high)
  if not ok then return nil, err end
  -- the end of the pulse: the system's task, kept through a reset (as
  -- the script's, its release cancelled it: the pin stayed set)
  local ok2, t = hooks.as(nil, sched.after, ms, function() M.write(pin, not high) end)
  if not ok2 then M.write(pin, not high); error(t, 2) end
  t.keep = true
  return true
end

return M
