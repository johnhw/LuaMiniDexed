-- sensor.lua: a sensor, a knob or a control voltage on an I2C converter (an ADS1115 at 0x48, its input A0) as a
-- modulation source, "sensor1", smoothed: what it moves glides there and back, and a save keeps the setting as it was.
--
-- Wire it: the converter's VDD to 3.3 V, GND to GND, SDA to GPIO 2, SCL to GPIO 3 (beside an I2C display). At A0
-- NEVER more than 3.3 V, nor below 0: a synthesizer rack's voltages are far beyond both.
--
-- As it is, it opens TG 1's filter. Change the route to move something else (the targets: docs/configuring.md,
-- Modulation), or take it out and route "sensor1" in a performance's mod table. Low and High are what your sensor
-- gives at its ends, 0 to 1: `lua print(modmatrix.value "sensor1")` on the console says what it gives now, or Problems
-- why it gives nothing.

local fault = require "fault"
local i2c = require "i2c"
local modmatrix = require "modmatrix"
local sched = require "sched"

local Address = 0x48
local Every = 20                -- ms between two readings
local Low, High = 0, 1          -- the sensor's ends; the other way round (1, 0) turns it over
local Smooth = 0.2              -- how far it goes to each new reading: 1 at once, 0.05 slowly

local value = 0
local silent = false

sched.every(Every, function()
  local bytes, why = i2c.write_read(Address, { 0x00 }, 2)       -- the last conversion of A0
  local begun
  if bytes then begun, why = i2c.write(Address, { 0x01, 0xC3, 0x83 }) end       -- (and the next begins)
  if not begun then
    if not silent then fault.warn("sensor", ("nothing at 0x%02X: %s"):format(Address, why)) end
    silent = true               -- (said once, till it is back)
    return
  end
  silent = false
  local x = bytes[1] * 256 + bytes[2]
  if x >= 32768 then x = 0 end  -- (a little below 0 V)
  local want = (x / 32767 - Low) / (High - Low)
  value = value + (math.max(0, math.min(1, want)) - value) * Smooth
end)

modmatrix.source("sensor1", function() return value end)
assert(modmatrix.route { source = "sensor1", target = "cutoff", depth = 40, tg = 1 })     -- (assert: a target spelt wrong is a Problem)
