-- Test of the displays opened and changed while running (lua/display.lua's
-- M.open, md_display_open, config.lua's resize_display): what the native
-- refuses, each kind's settings, the size that goes with a display unless
-- it is set, a control on a pin a display takes, and back to the file's.
-- Run with the console command "test displays". (The test card has an HD44780
-- on GPIO pins, which is only written to; QEMU has no I2C and no SPI, so the
-- others are not found there.)

local ffi = require "ffi"
local native = require "native"
local config = require "config"
local display = require "display"
local menu = require "menu"
local checks = require "tests.hash"

local M = {}

function M.run(log)
  local h, count, failed = checks.new(), 0, 0
  local function check(what, got, want)
    count = count + 1
    h:add(what .. "=" .. tostring(got) .. "\n")
    if got ~= want then
      failed = failed + 1
      log(("FAILED %s: got %s, expected %s"):format(what, tostring(got), tostring(want)))
    end
  end
  local function spec(kind, more)
    local s = ffi.new("md_display_spec")
    s.kind, s.columns, s.rows = kind, 16, 2
    s.data, s.enable, s.register_select = { 22, 23, 24, 25 }, 17, 4
    for k, v in pairs(more or {}) do s[k] = v end
    return native.md_display_open(s)
  end
  local HD, SSD, ST = ffi.C.MD_DISPLAY_HD44780, ffi.C.MD_DISPLAY_SSD1306, ffi.C.MD_DISPLAY_ST7789

  -- The native: what it refuses (each would halt the Pi in a driver)
  check("hd44780", spec(HD), 1)
  check("the same again", spec(HD), 1)
  check("no such kind", spec(9), -3)
  check("hd44780: a pin", spec(HD, { enable = 99 }), -3)
  check("hd44780: 5 rows", spec(HD, { rows = 5 }), -3)
  check("hd44780: 41 columns", spec(HD, { columns = 41 }), -3)
  check("hd44780: no columns", spec(HD, { columns = 0 }), -3)
  check("hd44780: an address", spec(HD, { i2c_address = 0x80 }), -3)
  check("ssd1306: a width", spec(SSD, { i2c_address = 0x3C, width = 64, height = 32 }), -3)
  check("ssd1306: no address", spec(SSD, { width = 128, height = 32 }), -3)
  check("st7789: no D/C pin", spec(ST, { width = 240, height = 240, spi_khz = 15000 }), -3)
  check("st7789: a size", spec(ST, { dc = 9, width = 240, height = 0, spi_khz = 15000 }), -3)
  check("st7789: a clock", spec(ST, { dc = 9, width = 240, height = 240, spi_khz = 0 }), -3)
  check("none", native.md_display_open(nil), 1)
  native.md_lcd_write("nothing there", 13)
  check("none: nothing waits", native.md_lcd_queued(), 0)

  -- The settings: each applies at once, the size goes with the display
  local cfg = config.current
  local function size() return cfg.display.columns .. "x" .. cfg.display.rows end
  check("as the card has it", cfg.display.type .. " " .. size(), "hd44780 16x2")
  check("ssd1306", config.set("display.type", "ssd1306"), "live")
  check("ssd1306: its size", size(), "20x2")
  check("ssd1306: 64 pixels", config.set("ssd1306.height", 64), "live")
  check("ssd1306: 64 pixels: its size", size(), "20x4")
  config.set("display.columns", 18)
  config.set("display.type", "hd44780")
  check("a size set is kept", size(), "18x2")
  config.set("display.columns", nil)
  config.set("display.type", "ssd1306")
  check("the display's own again", size(), "20x4")
  config.set("display.type", "st7789")
  check("st7789: no D/C pin set", cfg.display.type .. " " .. config.asked("display.type"), "none st7789")
  config.set("st7789.data", 25)
  check("st7789: with it", cfg.display.type .. " " .. size(), "st7789 15x2")
  config.set("st7789.data", nil)
  config.set("display.type", "none")
  check("none, from the settings", (display.open(cfg)), true)

  -- A control on a pin of the display is left out
  local was = cfg.controls.buttons
  config.set("controls.buttons", { { pin = 22, press = "back" } })
  check("a button", cfg.controls.buttons and #cfg.controls.buttons, 1)
  config.set("display.type", "hd44780")
  -- (a Pi whose display is on I2C: that has no pins)
  local wired = not cfg.hd44780.i2c_address
  if not wired then log("not tested: a button on the display's pin: this one is on I2C") end
  check("a button on the display's pin", wired and #cfg.controls.buttons or 0, 0)
  config.set("controls.buttons", was)

  -- As the file has it (the display opened again: display.ReopenMs later too)
  for _, problem in ipairs(config.restore({})) do check("restore", problem, nil) end
  check("restored", cfg.display.type .. " " .. size() .. " " .. cfg.ssd1306.height, "hd44780 16x2 32")
  check("restored: open", (display.open(cfg)), true)
  check("restored: columns", display.columns(), 16)

  -- Of another width: the menus write anew by themselves (not in the hash)
  assert(menu.go("/TG1/Volume"))
  menu.tick()
  for _, columns in ipairs { 20, 16 } do
    display.set_size(columns, 2)
    menu.tick()
    local bar = select(3, menu.shown_text())
    if #bar ~= columns - 2 then
      failed = failed + 1
      log(("FAILED %d columns: a bar of %d"):format(columns, #bar))
    end
  end
  display.set_size(nil)
  menu.go("/")

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
