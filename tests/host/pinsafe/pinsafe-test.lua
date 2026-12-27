-- pinsafe-test.lua (pinsafe-test.sh runs it): see there.
local repo = arg[1]
package.path = repo .. "/src/lua/?.lua;" .. repo .. "/tests/host/pinsafe/?.lua"
local circuit = require "circuit"
local survey = require "pinsafe.survey"

local count, failed = 0, 0
local function check(name, got, want)
  count = count + 1
  if got ~= want then
    failed = failed + 1
    print(("FAILED: %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
  end
end

---------------------------------------------------------------------------
-- The survey

-- The pins the release's wiring uses
local Used = { [5] = "clock", [6] = "data", [13] = "switch", [12] = "clock 2", [16] = "data 2", [26] = "switch 2",
               [18] = "BCK", [19] = "LCK", [21] = "DIN", [14] = "MIDI out", [15] = "MIDI in", [20] = "I2S" }
local function LCDs(found) return #found == 0 and { 0x27, 0x3C, 0x3F } or {} end

local function run(c, opts)
  opts = opts or {}
  opts.used = opts.used or Used
  opts.elsewhere = opts.elsewhere or LCDs
  local r = survey.run(c.io, opts)
  check("never long against a short", c.driven_against <= 20, true)
  check("the survey is quick", c.clock < 600000, true)
  return r
end

for _, threshold in ipairs { 0.9, 1.3, 1.6, 1.9 } do            -- (a Pi's is anywhere there)
  local T = { threshold = threshold }
  local at = (" (threshold %.1f V)"):format(threshold)
  local function new() return circuit.new { threshold = threshold } end

  local c
  local r = run(new())
  for pin = 4, 27 do
    check("nothing wired: GPIO " .. pin .. at, r.pins[pin].state, "open")
    check("nothing wired: linked " .. pin .. at, r.pins[pin].linked, nil)
  end
  check("nothing wired: no device" .. at, #r.i2c.found + #r.i2c.swapped + #r.i2c.elsewhere, 0)
  check("nothing wired: the bus is free" .. at, r.i2c.sda_low or r.i2c.scl_low or r.i2c.freed, false)

  r = run(new():ky040(5, 6, 13, "3.3V", "ground"))
  check("KY-040: clock" .. at, r.pins[5].state, "high")
  check("KY-040: clock, by a resistor" .. at, r.pins[5].hard, false)
  check("KY-040: data" .. at, r.pins[6].state, "high")
  check("KY-040: switch" .. at, r.pins[13].state, "open")

  r = run(new():ky040(5, 6, 13, "ground", "3.3V"))
  check("KY-040, + and GND swapped" .. at, r.pins[5].state .. " " .. r.pins[6].state, "low low")
  check("KY-040, + and GND swapped: by resistors" .. at, r.pins[5].hard or r.pins[6].hard, false)

  r = run(new():ky040(5, 6, 13, nil, "ground"))
  check("KY-040 without +: open" .. at, r.pins[5].state .. " " .. r.pins[6].state, "open open")
  if threshold > 1 then         -- (the two are joined by 20 kOhm: 0.94 V)
    check("KY-040 without +: linked" .. at, r.pins[5].linked and r.pins[5].linked[1], 6)
    check("KY-040 without +: both ways" .. at, r.pins[6].linked and r.pins[6].linked[1], 5)
  end

  r = run(new():wire(5, "ground", 0):wire(18, "3.3V", 0):wire(21, "5V", 0):wire(22, "ground", 0))
  check("shorted to ground" .. at, r.pins[5].state, "low")
  check("shorted to ground: firmly" .. at, r.pins[5].hard, true)
  check("tied to 3.3 V: firmly" .. at, r.pins[18].state .. tostring(r.pins[18].hard), "hightrue")
  check("tied to 5 V: firmly" .. at, r.pins[21].state .. tostring(r.pins[21].hard), "hightrue")
  check("a pin nothing uses is not driven against what holds it" .. at, r.pins[22].hard, nil)

  r = run(new():wire(19, 21, 0))
  check("two wires that touch" .. at, r.pins[19].linked and r.pins[19].linked[1], 21)
  check("their neighbours do not" .. at, r.pins[26].linked, nil)
  r = run(new():wire(17, 27, 0):wire(27, 22, 0))
  check("three that touch" .. at, #(r.pins[27].linked or {}), 2)

  r = run(new():capacitor(5, 100e-9):capacitor(6, 100e-9):capacitor(13, 100e-9))
  for _, pin in ipairs { 5, 6, 13 } do
    check("with a capacitor: open" .. at, r.pins[pin].state, "open")
    check("with a capacitor: slow" .. at, r.pins[pin].slow, true)
    check("with a capacitor: linked to none" .. at, r.pins[pin].linked, nil)
  end

  r = run(new():signal(5):signal(17))
  check("a signal on a pin" .. at, r.pins[5].state .. " " .. r.pins[17].state, "busy busy")

  r = run(new():device(2, 3, 0x27):device(2, 3, 0x4D, { pulls = false }))
  check("I2C: found" .. at, table.concat(r.i2c.found, " "), "39 77")
  r = run(new():device(3, 2, 0x27))
  check("I2C: swapped" .. at, table.concat(r.i2c.swapped, " "), "39")
  check("I2C: swapped: not found" .. at, #r.i2c.found, 0)
  r = run(new():device(17, 27, 0x3C))
  local e = r.i2c.elsewhere[1] or {}
  check("I2C: on other pins" .. at, ("%s %s %s"):format(e.sda, e.scl, e.address), "17 27 60")
  check("I2C: on other pins: once" .. at, #r.i2c.elsewhere, 1)
  r = run(new():device(2, 3, 0x27, { stuck = true }))
  check("I2C: a device that held SDA is freed" .. at, r.i2c.freed, true)
  check("I2C: and answers" .. at, r.i2c.found[1], 0x27)
  r = run(new():wire(2, "ground", 0):device(2, 3, 0x27))
  check("I2C: SDA shorted" .. at, r.i2c.sda_low and not r.i2c.scl_low and not r.i2c.freed, true)
  r = run(new():wire(3, "ground", 0))
  check("I2C: SCL shorted" .. at, r.i2c.scl_low, true)
  c = new()
  c.everything = true
  r = run(c)
  check("I2C: every address answers: left as faulty" .. at, r.i2c.faulty and #r.i2c.found == 0, true)
  check("I2C: every address answers: at once" .. at, c.probes <= 20, true)
  c = new()
  c.held_after = 5
  r = run(c)
  check("I2C: the clock held: left as faulty" .. at, r.i2c.faulty, true)
  check("I2C: the clock held: at once" .. at, c.probes <= 20, true)
  r = run(new(), { skip = { [14] = "the console", [15] = "the console" } })
  check("skipped" .. at, r.pins[14].state .. ": " .. r.pins[14].why, "skipped: the console")
end

-- A supply's wire on a pin nothing uses is looked for as a bus with one short try, not a scan
do
  local c = circuit.new():wire(17, "3.3V", 0):wire(27, "3.3V", 0)
  run(c)
  check("a supply's wires are no bus", c.driven_against > 0, true)
end

for _, part in ipairs { "advice", "wifi", "screens", "walkthrough", "lcd", "guard" } do
  require(part)(check, circuit, survey, run)
end

print(("%d checks, %d failed"):format(count, failed))
os.exit(failed == 0 and 0 or 1)
