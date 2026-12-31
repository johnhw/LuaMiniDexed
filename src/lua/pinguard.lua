-- pinguard.lua: the Pi and its sound protected from bad wiring, always (the
-- setting controls.guard). What finds the fault for its owner is pinsafe.lua,
-- which runs with the demo; this only keeps a fault from doing harm, and says so
-- (the log, the menu's Problems).
--
--   pinguard.boot(cfg)     from config.load, at power on, before any device has
--                          its pins: each pin that is to be an output (an LED's,
--                          a display's on GPIO pins, the DAC's) is tried, and
--                          one that is shorted is left alone: config.pins_bad
--                          has it, and the LED or the display is off. An I2C
--                          device that a restart cut off in a transfer, which
--                          holds the bus, is freed. True if a pin is bad (the
--                          settings are then resolved again, without it)
--   pinguard.recall()      from config.load after a Lua reset: the pins found shorted at
--                          power on in config.pins_bad again. C++ has them, and drives
--                          none of them, whoever asks (md_gpio_shorted)
--   pinguard.start(cfg)    main.lua's boot step: from here on, the serial MIDI
--                          input looked at every M.SerialMs, and how often an
--                          encoder's pins may change set (M.StormEdges)
--   pinguard.on()          the setting, and that there are pins (QEMU has none:
--                          they all read as pressed)
--   pinguard.shorted(io, pin)   "ground" or "the supply" if the pin, driven for a
--                          few us, stays there; nil if not
--   pinguard.same_as(pins)  the GPIO whose signal one of these pins has, if the settings give that
--                          one to other hardware (a DAC's clock): the two are joined; nil if none
--   pinguard.io            how the pins are reached: the natives, or what a test
--                          puts here (levels, pull, try, watch, probe,
--                          recover, wait, kick: survey.lua says what each is;
--                          shorted(pins): these are, a bit each: all that are)
--
-- The inputs' protection is where they are read:
--   * a button that is down as it is set up does nothing until it is let go,
--     and after ui.StuckMs is a problem;
--   * a button that chatters (ui.ChatterPresses in a second: no hand does) is
--     off until it has been quiet for ui.QuietMs;
--   * an encoder whose pins change thousands of times a second is switched off
--     by C++ in its interrupt, which would leave no time for anything else,
--     and tried again later (ui.StormRetryMs).
-- (A supply's voltage that is too low is cpuguard.lua's to say.)

local bit = require "bit"
local ffi = require "ffi"
local native = require "native"
local config = require "config"
local header = require "pinsafe.header"
-- Fault is required where used in M.boot: config.load runs before the rest of
-- Lua is there. So is sched, by M.start.

local M = {}

M.SerialMs = 1000               -- the serial MIDI input looked at so often
M.LineErrors = 20               -- in M.LineSeconds: its wiring is a problem
M.LineSeconds = 10
M.StormEdges = 400              -- changes of an encoder's pins in M.StormMs, at most (0: any)
M.StormMs = 10
M.SameBursts, M.SameReads = 8, 120      -- same_as: some 70 us each, three periods of a DAC's 48 kHz
M.SameChanges = 4               -- a signal, not a level that is the same by chance
M.TryUs = 5                     -- a pin driven to see if it is shorted
M.Tries = 3                     -- each time the same, or it is not

local words = ffi.new("uint32_t[4]")
local changes = ffi.new("uint32_t[28]")
local clock = function() return tonumber(native.md_clock_us()) end

M.io = {
  levels = function() return native.md_gpio_levels() end,
  pull = function(pin, pull) return native.md_gpio_pull(pin, pull) ~= 0 end,
  try = function(pin, level, us)
    return native.md_gpio_try(pin, level, us, words) ~= 0 and words[0] or nil
  end,
  watch = function(us)
    ffi.fill(changes, ffi.sizeof(changes))
    native.md_gpio_watch(us, changes)
    local n = {}
    for pin = 0, 27 do n[pin] = changes[pin] end
    return n
  end,
  probe = function(sda, scl, address) return native.md_i2c_probe(sda, scl, address) end,
  recover = function() return native.md_i2c_recover() end,
  shorted = function(pins) return native.md_gpio_shorted(pins) end,
  wait = function(us)
    local start = clock()
    while clock() - start < us do end
  end,
  kick = function() native.md_watchdog_kick() end,
}

-- (a Pi pulls GPIO 2 to 8 up from power on, 2 and 3 by resistors on its board: no pin
-- high at all is no Pi. Asked first by M.boot, before a pin is an output)
local real, asked
function M.on()
  if asked ~= M.io then asked, real = M.io, M.io.levels() ~= 0 end
  return real and config.get("controls.guard") ~= false
end

function M.shorted(io, pin)
  local ground, supply = 0, 0
  for _ = 1, M.Tries do
    local high, low = io.try(pin, 1, M.TryUs), io.try(pin, 0, M.TryUs)
    if not high or not low then return nil end
    if bit.band(high, bit.lshift(1, pin)) == 0 then ground = ground + 1 end
    if bit.band(low, bit.lshift(1, pin)) ~= 0 then supply = supply + 1 end
  end
  return ground == M.Tries and "ground" or supply == M.Tries and "the supply" or nil
end

-- (in bursts: a knob's contact opens and closes as it is turned, and one while it is closed will do)
function M.same_as(pins)
  local others = 0
  for g, whose in pairs(config.pins_used) do
    if not whose:find("^controls") then others = bit.bor(others, bit.lshift(1, g)) end
  end
  for _ = 1, M.SameBursts do
    for _, pin in ipairs(pins) do
      local mask, same, changes, last = bit.lshift(1, pin), others, 0, nil
      for _ = 1, M.SameReads do
        local levels = M.io.levels()
        local high = bit.band(levels, mask) ~= 0
        same = bit.band(same, high and levels or bit.bnot(levels))
        if high ~= last then changes, last = changes + 1, high end
      end
      if same ~= 0 and changes > M.SameChanges then
        for g = 0, config.MostPin do
          if bit.band(same, bit.lshift(1, g)) ~= 0 then return g end
        end
      end
    end
  end
end

-- The pins that are to be outputs: { { pin, whose }, ... }
function M.outputs(cfg)
  local out = {}
  for _, led in ipairs { "midi_led", "fault_led" } do
    if cfg[led].pin then out[#out + 1] = { cfg[led].pin, led .. ".pin" } end
  end
  for _, p in ipairs(config.display_pins(cfg)) do
    if p[1] ~= "I2C" then       -- (its lines are pulled low only)
      for _, pin in pairs(p[2]) do out[#out + 1] = { pin, p[1] } end
    end
  end
  if cfg.sound.device == "i2s" then
    -- (not GPIO 20, which is an input)
    for _, pin in pairs(header.DAC) do out[#out + 1] = { pin, "the I2S DAC" } end
    for _, pin in ipairs(cfg.sound.quad_dac_8chan and config.HardwarePins.i2s_quad or {}) do
      out[#out + 1] = { pin, "the I2S DAC" }
    end
  end
  return out
end

function M.boot(cfg)
  if not M.on() then return false end
  local fault = require "fault"
  local bad = false
  for _, o in ipairs(M.outputs(cfg)) do
    local pin, whose = o[1], o[2]
    local to = M.shorted(M.io, pin)
    if to then
      config.pins_bad[pin] = "shorted to " .. to
      M.io.shorted(bit.lshift(1, pin))
      bad = true
      fault.warn("wiring", ("%s, %s, is shorted to %s: %s"):format(header.name(pin), whose, to,
        whose == "the I2S DAC" and "expect no sound; switch off and look at its wires"
        or "it is not used until the next start"))
    end
  end
  -- Includes display.segments even with no main display or I2S DAC.
  -- The address survey belongs to pinsafe. Here only recover the bus.
  if config.pins_used[2] == "I2C" and config.pins_used[3] == "I2C" then
    local was = M.io.recover()
    if bit.band(was, 12) ~= 0 then
      fault.warn("wiring", ("I2C: %s held low, so no display or DAC on it can answer: a wire to ground, or a "
        .. "device with no power"):format(bit.band(was, 4) ~= 0 and header.name(2) .. " (SDA)"
        or header.name(3) .. " (SCL)"))
    elseif bit.band(was, 1) ~= 0 then
      native.md_log(3, "wiring: I2C: a device held SDA low (a restart cut it off): freed")
    end
  end
  return bad
end

function M.recall()
  local pins = M.io.shorted(0)
  for pin = 0, 27 do
    if bit.band(pins, bit.lshift(1, pin)) ~= 0 then config.pins_bad[pin] = "shorted, as the Pi started" end
  end
end

function M.start(cfg)
  local fault, sched = require "fault", require("sched").own
  if native.restarted then           -- (a reset forgot the problems, and this is still one)
    for pin, why in pairs(config.pins_bad) do
      fault.warn("wiring", ("%s is %s: it is not used until the next start"):format(header.name(pin), why))
    end
  end
  native.md_control_storm(cfg.controls.guard ~= false and M.StormEdges or 0, M.StormMs)
  if not M.on() then return end

  local window, errors_then, warned = 0, 0, false
  sched.every(M.SerialMs, function()
    if warned or native.md_serial_received(words, words + 1) == 0 then return end
    window = window + M.SerialMs / 1000
    local errors = words[1]
    if errors - errors_then >= M.LineErrors then
      warned = true
      fault.warn("wiring", ("the serial MIDI input, %s, gets damaged bytes: its circuit wired upside down or without "
        .. "power, or midi.baud_rate"):format(header.name(15)))
    elseif window >= M.LineSeconds then
      window, errors_then = 0, errors
    end
  end)
end

config.on_change("controls.guard", function(cfg)
  native.md_control_storm(cfg.controls.guard ~= false and M.StormEdges or 0, M.StormMs)
end)

return M
