-- gpio.lua: GPIO pins for scripts (LEDs, relays, buttons of one's own).
--
--   gpio.read(pin)                 0 or 1 (an input with pull-up; an output
--                                  reads back its level); nil: no such pin
--   gpio.write(pin, level)         makes it an output: level true/1 high
--   gpio.pulse(pin, ms [, level])  level (default high) for ms, then the
--                                  other
--
-- Pins are Broadcom (BCM) numbers, 0..53. Pins the hardware uses (the
-- sound device, the display, the buttons) are not checked: choose free
-- ones. The MIDI LED is a setting (midi_led in minidexed.lua): C++'s MIDI
-- handler flashes it.

local native = require "native"
local sched = require "sched"

local M = {}

function M.read(pin)
	local v = native.md_gpio_read(pin)
	if v < 0 then return nil end
	return v
end

-- A level as given (true or a number other than 0: high)
local function is_high(level)
	return level == true or (type(level) == "number" and level ~= 0)
end

function M.write(pin, level)
	return native.md_gpio_write(pin, is_high(level) and 1 or 0) == 0
end

function M.pulse(pin, ms, level)
	local high = level == nil or is_high(level)
	if not M.write(pin, high) then return false end
	sched.after(ms, function() M.write(pin, not high) end)
	return true
end

return M
