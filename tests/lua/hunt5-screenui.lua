-- Test of the faults the fifth bug hunt found (24 December 2026) in the
-- controls, the display and the HDMI screen: run with the console command
-- "test hunt5-screenui".
--
--   controls       a button on GPIO held while the controls are set up again
--                  goes on: its release runs; one that goes has its release
--                  run; a ui.input hook does not take the release of a press
--                  that ran; a switch's bounces are not a double click
--   pins           a control, the reset button's setting and the LEDs that
--                  gave way to a display come back when it goes
--   display        a display on I2C that did not take what it was sent is told
--                  apart; one on the I2S DAC's pins is refused; an SSD1306's
--                  size is kept to what it has; one row shows the value
--   screen         the lines printed to one log pane do not push out
--                  another's; a long print keeps its start; a cover stays
--                  after a layout that is refused; a script's colours go with
--                  it; a log paged back follows again after a reset

local ffi = require "ffi"
local N = require "native"
local config = require "config"
local display = require "display"
local hooks = require "hooks"
local actions = require "actions"
local ui = require "ui"
local buttons = require "buttons"
local screen = require "screen"
local panels = require "panels"
local screentest = require "tests.screentest"
local hash = require "tests.hash"

local M = {}

local function wait_ms(ms)
  local t = N.md_clock_us()
  while N.md_clock_us() - t < ms * 1000 do end
end

function M.run(log)
  local h = hash.new()
  local failed, count = 0, 0
  local function check(cond, what)
    count = count + 1
    h:add(what:gsub(" %(.*$", "") .. (cond and " ok" or " FAILED"))
    if not cond then
      failed = failed + 1
      log("FAILED " .. what)
    end
  end
  local function section(name, fn)
    local ok, err = pcall(fn)
    if not ok then check(false, name .. ": " .. tostring(err):gsub("^.-:%d+: ", "")) end
  end
  local cfg = config.current

  section("controls", function()
    local got = ""
    actions.register("hunt5.press", function() got = got .. "P" end)
    actions.register("hunt5.release", function() got = got .. "R" end)
    local pedal = { pin = 5, press = "hunt5.press", release = "hunt5.release" }
    config.set("display.type", "none")
    config.set("controls.encoders", {})
    ui.force(5, 1)
    ui.force(6, 1)
    config.set("controls.buttons", { pedal })
    local function level(pin, v)
      ui.force(pin, v)
      for _ = 1, 3 do wait_ms(12) ui.tick() end
    end
    level(5, 0)
    config.set("controls.buttons", { pedal, { pin = 6, click = "up" } })
    level(5, 1)
    check(got == "PR", "controls: a pedal held over a change of the controls lets go (" .. got .. ")")
    got = ""
    level(5, 0)
    config.set("controls.buttons", { { pin = 6, click = "up" } })
    check(got == "PR", "controls: a pedal taken away while held lets go (" .. got .. ")")
    ui.force(5, 1)
    config.set("controls.buttons", { pedal })
    got = ""
    level(5, 0)
    local function take() return true end
    hooks.on("ui.input", take, { name = "hunt5" })
    level(5, 1)
    check(got == "PR", "controls: a ui.input hook does not take a pedal's release (" .. got .. ")")
    got = ""
    level(5, 0)
    level(5, 1)
    hooks.off("ui.input", take)
    check(got == "", "controls: it takes the press, and that press's release (" .. got .. ")")
    local b, clicks = buttons.new { double = 400, long = 600, click = "C", double_click = "D" }, ""
    for t = 0, 1000 do          -- a switch that bounces for 6 ms, pressed and let go
      local edge = t < 6 or t >= 80 and t < 86
      local level = edge and t % 2 or (t < 80 and 0 or 1)
      clicks = clicks .. (buttons.step(b, level, 5000 + t) or "")
    end
    check(clicks == "C", "controls: a switch that bounces for 6 ms makes one click (" .. clicks .. ")")
    ui.force(5, nil)
    ui.force(6, nil)
    config.set("controls.buttons", nil)
    config.set("controls.encoders", nil)
  end)

  section("pins", function()
    config.set("display.type", "none")
    config.set("controls.buttons", { { pin = 22, click = "back" } })
    config.set("midi_led.pin", 24)
    check(#cfg.controls.buttons == 1 and cfg.midi_led.pin == 24, "pins: a button and an LED")
    config.set("display.type", "hd44780")
    check(#cfg.controls.buttons == 0 and cfg.midi_led.pin == nil, "pins: the display has theirs")
    local changes = config.changes()
    check(changes["midi_led.pin"] == 24 and #(changes["controls.buttons"] or {}) == 1,
          "pins: they are still what was set")
    config.set("hd44780.i2c_address", 0x27)
    check(#cfg.controls.buttons == 1 and cfg.midi_led.pin == 24, "pins: back with the display on I2C")
    config.set("midi_led.pin", nil)
    config.set("controls.buttons", nil)
  end)

  section("display", function()
    local spec = ffi.new("md_display_spec")
    spec.kind, spec.i2c_address, spec.width, spec.height = ffi.C.MD_DISPLAY_SSD1306, 0x3C, 128, 64
    check(N.md_display_open(spec) == 1 and N.md_lcd_failed() == 1,
          "display: an SSD1306 that is not there did not take its start")
    N.md_display_open(nil)
    check(N.md_lcd_failed() == 0, "display: none, none failed")

    local c, w = config.resolve({ display = { type = "ssd1306", columns = 40, rows = 5 }, ssd1306 = { height = 64 } })
    check(c.display.columns == 20 and c.display.rows == 4 and #w == 2, "display: an SSD1306's 20x4 at most")
    c = config.resolve({ display = { type = "hd44780" }, hd44780 = { pin_data4 = 18 }, sound = { device = "i2s" } })
    local ok, why = display.open(c)
    check(ok == nil and why:find("I2S", 1, true) ~= nil, "display: none on the I2S DAC's pins")

    local one = display.screen(16, nil, " 64", "")
    check(#one.rows == 1 and #one.rows[1] == 16, "display: one row, the value")
    check(display.format_rows(16, nil, " 64", ""):find("[2;", 1, true) == nil, "display: one row, no second line")
  end)
  for path in pairs(config.changes()) do config.set(path, nil) end
  display.open(cfg)
  display.redraw()

  if screentest.available(log) then
    screentest.held(function()
      local function run() N.test.md_test_screen_run(200, 0) end
      local function rows(pane)
        local n = 0
        for r = 0, pane.h - 1 do
          if pane:read(0, r, pane.w):find("%S") then n = n + 1 end
        end
        return n
      end
      section("history", function()
        assert(screen.layout { { name = "a", kind = "log", x = 0, y = 0, w = 40, h = 10, level = "none" },
                               { name = "b", kind = "log", x = 50, y = 0, w = 40, h = 10, level = "none" } })
        local a, b = screen.pane "a", screen.pane "b"
        for i = 1, 5 do b:print("kept " .. i) end
        for i = 1, 600 do
          a:print("line " .. i)
          if i % 50 == 0 then run() end
        end
        screen.blank(true)
        run()
        screen.blank(false)
        run()
        check(rows(b) == 5, ("history: a pane's lines stay while another's come (%d)"):format(rows(b)))

        a:clear()
        for i = 1, 100 do a:print("row " .. i) end
        run()
        for _ = 1, 30 do a:page(-1) end
        run()
        check(a:read(0, 0, 5) == "row 1", "history: a long print keeps its start (" .. a:read(0, 0, 8) .. ")")
      end)
      section("cover", function()
        assert(panels.show { name = "under", widgets = {} })
        local page = panels.overlay()
        assert(page:open { name = "cover", widgets = {} })
        local ok = panels.show { rows = { { size = 100, name = "x", widgets = {} }, { name = "y" } } }
        check(ok == nil and page:shown(), "cover: still there after a layout that is refused")
        check(page:close() == true and panels.get("under") ~= nil, "cover: what it hid is back")
      end)
      section("colours", function()
        hooks.as("hunt5", function()
          screen.define("hunt5_a", 0x123456)
          screen.palette("red", 0x0000FF)
        end)
        check(screen.colours.hunt5_a ~= nil, "colours: a script's own")
        hooks.release("hunt5")
        check(screen.colours.hunt5_a == nil, "colours: gone with it")
      end)
      section("reset", function()
        N.md_screen_reset()
        for i = 1, 100 do
          N.test.md_test_screen_line(3, "", "test", "old " .. i)
          if i % 50 == 0 then run() end
        end
        check(N.md_pane_scroll(1, 20) == 20, "reset: a log paged back")
        N.md_screen_reset()
        check(N.md_pane_scroll(1, 0) == 0, "reset: it follows the log again")
      end)
    end)
  end

  log(("%d checks, %d failed"):format(count, failed))
  log("hash " .. h:hex())
  return failed == 0
end

return M
