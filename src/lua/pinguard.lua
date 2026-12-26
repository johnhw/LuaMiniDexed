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
--   pinguard.start(cfg)    main.lua's boot step: from here on, the supply
--                          voltage and the serial MIDI input looked at every
--                          M.PowerMs and M.SerialMs, and how often an
--                          encoder's pins may change set (M.StormEdges)
--   pinguard.on()          the setting, and that there are pins (QEMU has none:
--                          they all read as pressed)
--   pinguard.power()       "low" if the supply's voltage is too low now, "was"
--                          if it was since power on, "ok"; nil if not known
--   pinguard.shorted(io, pin)   "ground" or "the supply" if the pin, driven for a
--                          few us, stays there; nil if not
--   pinguard.io            how the pins are reached: the natives, or what a test
--                          puts here (levels, pull, try, watch, probe,
--                          recover, wait, kick: survey.lua says what each is)
--
-- The inputs' protection is where they are read:
--   * a button that is down as it is set up does nothing until it is let go,
--     and after ui.StuckMs is a problem;
--   * a button that chatters (ui.ChatterPresses in a second: no hand does) is
--     off until it has been quiet for ui.QuietMs;
--   * an encoder whose pins change thousands of times a second is switched off
--     by C++ in its interrupt, which would leave no time for anything else,
--     and tried again later (ui.StormRetryMs).

local bit = require "bit"
local ffi = require "ffi"
local native = require "native"
local config = require "config"
local header = require "pinsafe.header"
-- Fault is required where used in M.boot: config.load runs before the rest of
-- Lua is there. So is sched, by M.start.

local M = {}

M.PowerMs = 10000               -- the supply looked at so often
M.SerialMs = 1000               -- and the serial MIDI input
M.LineErrors = 20               -- in M.LineSeconds: its wiring is a problem
M.LineSeconds = 10
M.StormEdges = 400              -- changes of an encoder's pins in M.StormMs, at most (0: any)
M.StormMs = 10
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

-- The pins that are to be outputs: { { pin, whose }, ... }
function M.outputs(cfg)
  local out = {}
  for _, led in ipairs { "midi_led", "fault_led" } do
    if cfg[led].pin then out[#out + 1] = { cfg[led].pin, led .. ".pin" } end
  end
  local display = config.DisplayPins[cfg.display.type]
  for _, p in ipairs(display and display(cfg) or {}) do
    if p[1] ~= "I2C" then       -- (its lines are pulled low only)
      for _, pin in pairs(p[2]) do out[#out + 1] = { pin, p[1] } end
    end
  end
  if cfg.sound.device == "i2s" then
    -- (18 the bit clock, 19 the word clock, 21 the data; 20 is an input)
    for _, pin in ipairs { 18, 19, 21 } do out[#out + 1] = { pin, "the I2S DAC" } end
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
      bad = true
      fault.warn("wiring", ("%s, %s, is shorted to %s: %s"):format(header.name(pin), whose, to,
        whose == "the I2S DAC" and "expect no sound; switch off and look at its wires"
        or "it is not used until the next start"))
    end
  end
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

-- The firmware's word on the power (Linux's vcgencmd get_throttled)
local ThrottledTag, LowNow, LowBefore = 0x30046, 0x1, 0x10000
function M.power()
  words[0] = 0
  if native.md_firmware_get(ThrottledTag, words, 1, 1) == 0 then return nil end
  local state = words[0]
  return bit.band(state, LowNow) ~= 0 and "low" or bit.band(state, LowBefore) ~= 0 and "was" or "ok"
end

function M.start(cfg)
  local fault, sched = require "fault", require "sched"
  native.md_control_storm(cfg.controls.guard ~= false and M.StormEdges or 0, M.StormMs)
  if not M.on() then return end

  local told = false
  local function look_at_power()
    if not told and M.power() ~= "ok" and M.power() ~= nil then
      told = true
      fault.warn("power", "the Pi's supply voltage is too low: a stronger supply, or a shorter, thicker USB lead "
        .. "(crashes, crackles and lost USB devices come of it)")
    end
  end
  sched.after(1000, look_at_power).keep = true
  sched.every(M.PowerMs, look_at_power).keep = true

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
  end).keep = true
end

config.on_change("controls.guard", function(cfg)
  native.md_control_storm(cfg.controls.guard ~= false and M.StormEdges or 0, M.StormMs)
end)

return M
