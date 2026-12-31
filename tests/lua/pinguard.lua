-- Test of the protection from bad wiring (pinguard.lua, ui.lua, the C++ in
-- support/gpio.cpp and core/encoder.cpp): a shorted pin is not driven, and what
-- it was for is off; a button that chatters, one held since the start, an
-- encoder whose pins never stop; the natives given nonsense. QEMU has no pins
-- (all read low), so they are made up (pinguard.io, ui.force). And pinsafe's
-- survey, findings and report run whole, on a made-up circuit. Run with the
-- console command "test pinguard".
--
-- Each check logs a line only if it fails; the hash covers every check's name
-- and result. Leaves the controls, the settings and the problems as they were.

local bit = require "bit"
local ffi = require "ffi"
local config = require "config"
local events = require "events"
local fault = require "fault"
local menu = require "menu"
local native = require "native"
local pinguard = require "pinguard"
local sched = require "sched"
local ui = require "ui"
local util = require "util"

local M = {}

-- Pins of which some are tied to a level: { [pin] = 0 or 1 }; the rest follow
local function pins(tied)
  local calls = { recovered = 0, longest = 0 }
  local pulled = {}
  local function level(pin, driven)
    if tied[pin] then return tied[pin] end
    if driven then return driven end
    return (pulled[pin] or (pin <= 8 and 1 or -1)) > 0 and 1 or 0
  end
  local function all(pin, driven)
    local bits = 0
    for p = 0, 27 do
      if level(p, p == pin and driven or nil) == 1 then bits = bit.bor(bits, bit.lshift(1, p)) end
    end
    return bits
  end
  return {
    levels = function() return all() end,
    pull = function(pin, pull) pulled[pin] = pull return true end,
    try = function(pin, l, us) calls.longest = math.max(calls.longest, us) return all(pin, l) end,
    watch = function() local n = {} for p = 0, 27 do n[p] = 0 end return n end,
    probe = function(sda, scl, address) return sda == 2 and scl == 3 and address == 0x3F and 1 or 0 end,
    recover = function() calls.recovered = calls.recovered + 1 return calls.bus or 0 end,
    wait = function() end, kick = function() end,
    shorted = function(pins) calls.shorted = bit.bor(calls.shorted or 0, pins) return calls.shorted end,
  }, calls
end

function M.run(log)
  local check = require("tests.check").new(log)
  local real_io, was_bad, was_used = pinguard.io, config.pins_bad, config.pins_used
  local problems, problem_count = fault.problems, fault.problem_count
  local function fresh() fault.problems, fault.problem_count = {}, 0 config.pins_bad = {} end
  local function problem(text)
    for _, p in ipairs(fault.problems) do
      if p.text:find(text, 1, true) then return true end
    end
    return false
  end

  -- No pins at all (QEMU): nothing is looked at
  fresh()
  check("no pins: off", real_io.levels() == 0 and pinguard.on(), false)         -- (a Pi has some)
  check("no pins: nothing done", pinguard.boot(config.current), false)

  -- Shorted outputs
  local io, calls = pins { [24] = 0, [22] = 1 }
  pinguard.io = io
  check("pins: on", pinguard.on(), true)
  check("shorted to ground", pinguard.shorted(io, 24), "ground")
  check("shorted to the supply", pinguard.shorted(io, 22), "the supply")
  check("not shorted", pinguard.shorted(io, 23), nil)
  local cfg = config.resolve { midi_led = { pin = 24 }, fault_led = { pin = 23 }, sound = { device = "i2s" } }
  check("a pin is bad", pinguard.boot(cfg), true)
  check("which, and why", config.pins_bad[24], "shorted to ground")
  check("no other", config.pins_bad[23], nil)
  check("it is a problem", problem("GPIO 24 (pin 18), midi_led.pin, is shorted to ground"), true)
  check("driven for a few us at most", calls.longest <= 10, true)
  cfg = config.resolve { midi_led = { pin = 24 }, fault_led = { pin = 23 } }
  check("the shorted LED is off, the other on", tostring(cfg.midi_led.pin) .. " " .. tostring(cfg.fault_led.pin), "nil 23")
  check("C++ is told of it", calls.shorted, 2 ^ 24)
  fresh()
  pinguard.recall()
  check("known again after a Lua reset", config.pins_bad[24] ~= nil and config.pins_bad[23] == nil, true)
  config.pins_used = {}
  check("a script does not drive it", require("gpio").write(24, 1), nil)
  fresh()
  cfg = config.resolve { display = { type = "hd44780" }, hd44780 = { pin_enable = 17 } }
  check("an LCD's data pin tied to the supply", pinguard.boot(cfg), true)
  local ok, why = require("display").open(cfg)
  check("that LCD is not opened", ok, nil)
  check("and says why", tostring(why):find("pin 22 is shorted to the supply", 1, true) ~= nil, true)
  require("display").open(config.current)

  -- The I2C bus
  fresh()
  cfg = config.resolve { sound = { device = "i2s" } }
  calls.recovered = 0
  check("I2C: well", pinguard.boot(cfg), false)
  check("I2C: looked at", calls.recovered, 1)
  check("I2C: well: no problem", #fault.problems, 0)
  calls.bus = 5
  pinguard.boot(cfg)
  check("I2C: SDA held low", problem("GPIO 2 (pin 3) (SDA) held low"), true)
  config.resolve { controls = { buttons = { { pin = 2, click = "mute" } }, encoders = {} } }
  calls.recovered = 0
  pinguard.boot(cfg)
  check("I2C: not where a button is", calls.recovered, 0)

  -- The buttons, on pins forced
  fresh()
  local clicks, runs = 0, 0
  require("actions").register("test_guard", function() runs = runs + 1 return true end, false)
  local was = { ui.ChatterPresses, ui.ChatterMs, ui.QuietMs, ui.StuckMs, ui.StormRetryMs, ui.StormTries }
  ui.ChatterPresses, ui.ChatterMs, ui.QuietMs, ui.StuckMs = 5, 2000, 150, 100
  local Pin = 27
  local function step(level, ms)
    ui.force(Pin, level)
    local t = sched.now() + ms * 1000
    repeat ui.tick() until sched.now() >= t
  end
  cfg = util.copy(config.current)
  cfg.controls.encoders, cfg.controls.buttons = {}, { { pin = Pin, press = "test_guard", release = "test_guard" } }
  ui.force(Pin, 0)
  ui.configure(cfg)
  step(0, 20)
  check("held as it is set up: nothing", runs, 0)
  check("held: no problem at once", #fault.problems, 0)
  step(0, 120)
  check("held for long: a problem", problem("held down since the start"), true)
  step(1, 20)
  check("let go: nothing", runs, 0)
  step(0, 20)
  step(1, 20)
  check("then it works", runs, 2)
  runs = 0
  fresh()
  for _ = 1, 20 do step(0, 12) step(1, 12) end
  check("chatter: off after ChatterPresses", runs <= 10 and runs >= 8, true)
  check("chatter: presses and releases go in pairs", runs % 2, 0)
  check("chatter: a problem, once", #fault.problems == 1 and problem("presses in a second"), true)
  runs = 0
  step(0, 20)
  check("chatter: still off", runs, 0)
  step(0, 250)
  check("chatter: held down is not quiet", runs, 0)
  step(1, 250)
  check("chatter: on again: nothing by itself", runs, 0)
  step(0, 20)
  step(1, 20)
  check("chatter: on again: it works", runs, 2)

  -- An encoder whose pins never stop
  fresh()
  ui.StormRetryMs, ui.StormTries = 40, 1
  native.md_control_storm(30, 1000)
  cfg.controls.buttons, cfg.controls.encoders = {}, { { clock = 5, data = 6, turn = "test_guard" } }
  ui.configure(cfg)
  local feed = native.test.md_test_control_encoder
  local function detents(n)
    for _ = 1, n do for _, l in ipairs { 1, 0, 2, 3 } do feed(1, math.floor(l / 2), l % 2) end end
    events.drain()
  end
  feed(1, 1, 1)
  runs = 0
  detents(5)
  check("an encoder turned", runs, 5)
  detents(50)
  check("a storm: off", runs < 10, true)
  check("a storm: a problem", problem("knob 1 (GPIO 5 (pin 29) and GPIO 6 (pin 31)) is off"), true)
  runs = 0
  detents(3)
  check("a storm: stays off", runs, 0)
  local t = sched.now() + 80000
  while sched.now() < t do sched.run() end
  feed(1, 1, 1)
  detents(3)
  check("a storm: tried again", runs, 3)

  -- The same with its GND wire on the DAC's clock: whose signal it is, is said, in the report too
  local io, used, reads = pinguard.io, config.pins_used, 0
  local function clock(joined)          -- (GPIO 19 has a clock, and the pins joined to it; the rest are high)
    pinguard.io = setmetatable({ levels = function()
      reads = reads + 1
      return math.floor(reads / 9) % 2 == 0 and bit.bnot(joined) or -1
    end }, { __index = io })
  end
  config.pins_used = { [5] = "controls.encoders[1].clock", [6] = "controls.encoders[1].data", [12] = "controls.encoders[2].clock",
                       [18] = "the I2S DAC", [19] = "the I2S DAC", [21] = "the I2S DAC" }
  local Clock = bit.lshift(1, 19)
  clock(Clock)
  check("a signal: not the knob's", pinguard.same_as { 5, 6 }, nil)
  clock(bit.lshift(1, 5))
  check("a signal: nobody's", pinguard.same_as { 5, 6 }, nil)
  clock(bit.bor(bit.lshift(1, 6), bit.lshift(1, 12), Clock))
  check("a signal: the DAC's, on one of its pins (and another knob's)", pinguard.same_as { 5, 6 }, 19)
  cfg.controls.encoders[1].data = 7     -- (another pin: set up anew, no storm yet)
  config.pins_used[7], config.pins_used[6] = config.pins_used[6], nil
  clock(bit.bor(bit.lshift(1, 7), Clock))
  fresh()
  ui.configure(cfg)
  feed(1, 1, 1)
  check("a signal: none yet", ui.encoder_signal(1), nil)
  detents(50)
  check("a signal: kept", ui.encoder_signal(1), 19)
  check("a signal: a problem that says whose", problem("it has the signal of GPIO 19 (pin 35), the I2S DAC"), true)
  pinguard.io, config.pins_used = io, used
  cfg.controls.encoders[1].data = 6
  ui.configure(cfg)
  feed(1, 1, 1)
  native.md_control_storm(0, 10)
  runs = 0
  detents(200)
  check("no limit: never off", runs, 200)
  native.md_control_storm(pinguard.StormEdges, pinguard.StormMs)
  ui.ChatterPresses, ui.ChatterMs, ui.QuietMs, ui.StuckMs, ui.StormRetryMs, ui.StormTries = unpack(was)
  ui.force(Pin, nil)
  require("actions").register("test_guard", nil, false)

  -- The natives, given nonsense
  local words = ffi.new("uint32_t[40]")
  check("pull: no such pin", native.md_gpio_pull(28, 1) + native.md_gpio_pull(4000000000, 1), 0)
  check("read, write: no such pin", native.md_gpio_read(28) + native.md_gpio_read(48) + native.md_gpio_write(28, 1)
        + native.md_gpio_write(53, 1), -2)
  check("a script's: none of the Pi's own", tostring((require("gpio").write(48, 1))) .. " "
        .. select(2, require("gpio").read(53)), "nil GPIO 53: not a pin of the header (0..27)")
  check("try: no such pin", native.md_gpio_try(53, 1, 5, words), 0)
  check("try: nowhere to put it", native.md_gpio_try(27, 1, 5, nil), 0)
  check("watch: nowhere to put it", native.md_gpio_watch(10, nil), 0)
  t = sched.now()
  native.md_gpio_watch(4000000000, words)
  check("watch: 5 ms at most", sched.now() - t < 50000, true)
  check("probe: one pin twice", native.md_i2c_probe(2, 2, 0x27), -1)
  check("probe: no such pin", native.md_i2c_probe(2, 40, 0x27), -1)
  check("probe: no such address", native.md_i2c_probe(17, 27, 200), -1)
  check("firmware: a tag that does something", native.md_firmware_get(0x00040001, words, 1, 2), 0)
  check("firmware: nowhere to put it", native.md_firmware_get(0x00010002, nil, 0, 1), 0)
  check("firmware: too long", native.md_firmware_get(0x00030020, words, 1, 4000), 0)
  check("firmware: more sent than there is", native.md_firmware_get(0x00030020, words, 3, 2), 0)
  check("serial: nowhere to put it", native.md_serial_received(nil, nil), 0)
  check("network: nowhere to put it", native.md_net_info(nil) + native.md_net_heard(0, nil), 0)

  -- pinsafe, whole: a made-up header with a display at another address
  fresh()
  local early = require "pinsafe.early"
  local function clean() config.set("hd44780.i2c_address", nil) config.set("display.type", nil) end
  pinguard.io = pins {}
  config.pins_used = {}
  cfg = config.resolve { display = { type = "hd44780" }, hd44780 = { i2c_address = 0x27 } }
  local ran, err = pcall(early.survey, cfg)
  check("pinsafe: the survey", ran or err, true)

  clean()
  pinguard.io, config.pins_bad = real_io, was_bad
  config.pins_used = was_used
  config.resolve(nil)           -- (pins_used is the last resolved)
  ui.configure(config.current)
  config.pins_used = was_used
  fault.problems, fault.problem_count = problems, problem_count
  menu.event("home")
  return check.done()
end

return M
