-- Test of hardware.lua: an encoder is there once a detent or its switch
-- came from it (not before; none set up: nil; its pins changed: not
-- again until used); the display as its type has it (an I2C one asked:
-- QEMU has no I2C bus, so not there; one on GPIO pins or SPI, or none:
-- nil); the DAC as C++ says (md_audio_dac). Run with the console command
-- "test hardware".
--
-- Each check logs a line only if it fails; the hash covers every check's
-- name and result. Leaves the controls and settings as they were.

local events = require "events"
local config = require "config"
local menu = require "menu"
local native = require "native"
local ui = require "ui"
local util = require "util"
local hardware = require "hardware"
local sched = require "sched"
local hash = require "tests.hash"

local M = {}

local function wait(ms)                 -- (ui.tick steps the buttons at most every 0.1 ms)
  local t = sched.now() + ms * 1000
  while sched.now() < t do end
end

local Switch = 26               -- (a pin the test card's settings leave free)

function M.run(log)
  local h = hash.new()
  local count, failed = 0, 0
  local function check(name, got, want)
    count = count + 1
    if got ~= want then
      failed = failed + 1
      log(("FAILED: %s: got %s, want %s"):format(name, tostring(got), tostring(want)))
    end
    h:add(name .. "=" .. tostring(got))
  end

  -- The encoders: slot 1 turned, slot 2's switch pressed
  local cfg = util.copy(config.current)
  cfg.controls.encoders = { { clock = 10, data = 9, turn = "menu" },
                            { clock = 11, data = 12, turn = "menu", switch = Switch } }
  ui.force(Switch, 1)                   -- (released: QEMU's pins read 0, a switch held)
  ui.configure(cfg)
  check("encoder 1: nothing yet", hardware.encoder(1), false)
  check("encoder 2: nothing yet", hardware.encoder(2), false)
  check("encoder 3: none set up", hardware.encoder(3), nil)
  local enc = native.test.md_test_control_encoder
  enc(1, 1, 1)                          -- (at rest)
  events.drain()
  check("encoder 1: at rest, nothing", hardware.encoder(1), false)
  for _, l in ipairs { 1, 0, 2, 3 } do enc(1, math.floor(l / 2), l % 2) end      -- a detent
  local turns = ui.encoder_count(1)
  events.drain()
  check("encoder 1: a detent", hardware.encoder(1), true)
  check("encoder 1: a detent counted", ui.encoder_count(1) - turns, 1)
  check("encoder 2: still nothing", hardware.encoder(2), false)
  local presses = ui.encoder_count(2)
  ui.force(Switch, 0)
  wait(2)
  ui.tick()
  check("encoder 2: its switch", hardware.encoder(2), true)
  wait(2)
  ui.tick()
  check("encoder 2: a press counted once, held", ui.encoder_count(2) - presses, 1)
  ui.force(Switch, 1)
  wait(50)                              -- (past the debounce)
  ui.tick()
  ui.configure(cfg)
  check("encoder 1: set up again, the same pins", hardware.encoder(1), true)
  cfg.controls.encoders[1].clock = 13
  ui.configure(cfg)
  check("encoder 1: other pins", hardware.encoder(1), false)
  ui.force(Switch, nil)
  ui.configure(config.current)
  menu.event("home")

  -- The display, by type (asked each time: DisplayMs 0)
  local ms, display = hardware.DisplayMs, config.current.display
  local hd = config.current.hd44780
  local type0, address0 = display.type, hd.i2c_address
  hardware.DisplayMs = 0
  local function shown(kind, address)
    display.type, hd.i2c_address = kind, address
    return hardware.display()
  end
  check("display: none", shown("none"), nil)
  check("display: HD44780 on GPIO", shown("hd44780"), nil)
  check("display: ST7789 (SPI)", shown("st7789"), nil)
  local there, why = shown("hd44780", 0x27)
  check("display: HD44780 on I2C, no bus here", there, false)
  check("display: why", why:find("0x27", 1, true) ~= nil, true)
  check("display: SSD1306, no bus here", shown("ssd1306"), false)
  display.type, hd.i2c_address, hardware.DisplayMs = type0, address0, ms

  -- The DAC: as C++ says
  local d = native.md_audio_dac()
  local want = nil
  if d == 1 then want = true elseif d == 0 then want = false end
  check("dac: as md_audio_dac (" .. d .. ")", hardware.dac(), want)
  check("dac: not I2S in QEMU", d, config.get("sound.device") == "i2s" and d or -1)

  -- USB devices plugged in (QEMU has none: a test's pad is not Circle's)
  for _, kind in ipairs({ "midi", "keyboard", "gamepad" }) do
    local there, n = hardware.usb(kind)
    check("usb " .. kind .. ": none in QEMU", tostring(there) .. " " .. tostring(n), "false 0")
  end
  check("usb: not a kind", (hardware.usb("mouse")), nil)

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
