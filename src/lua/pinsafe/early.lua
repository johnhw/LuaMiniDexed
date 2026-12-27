-- early.lua: pinsafe's look at the header as the Pi is powered on, before any device
-- has its pins (survey.lua). config.load runs it, when little else is there: so it is
-- apart from pinsafe.lua, which shows what was found once all is up.
--
--   early.survey(cfg)       looks (config.load, if pinsafe is on)
--   early.result            survey.run's; nil: it was not looked at
--   early.serial_console    true: the log has GPIO 14 and 15

local advice = require "pinsafe.advice"
local blink = require "pinsafe.blink"
local config = require "config"
local native = require "native"
local pinguard = require "pinguard"
local survey = require "pinsafe.survey"

local M = {}

function M.survey(cfg)
  if not pinguard.on() then return end
  M.serial_console = native.md_device_present("ttyS1") ~= 0     -- (only the log has it yet)
  local opts = { used = {}, skip = {}, elsewhere = function(found) return advice.missing(cfg, found) end }
  for pin, whose in pairs(config.pins_used) do opts.used[pin] = whose end
  if M.serial_console then opts.skip[14], opts.skip[15] = "the serial console", "the serial console" end
  for pin, why in pairs(config.pins_bad) do opts.skip[pin] = why end
  -- (GPIO 2 and 3 are a bus unless a button or a knob is on them)
  opts.i2c = (opts.used[2] or "I2C") == "I2C" and (opts.used[3] or "I2C") == "I2C"
  -- (the green LED flickers meanwhile: the Pi is alive)
  local io = setmetatable({}, { __index = pinguard.io })
  function io.kick()
    native.md_act_led(blink.lit("look", tonumber(native.md_clock_us()) / 1000) and 1 or 0)
    pinguard.io.kick()
  end
  M.result = survey.run(io, opts)
  survey.leave(io, M.result, opts)
  native.md_act_led(-1)
end

return M
