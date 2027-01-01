-- configpins.lua: the settings' GPIO pins: who has each (the hardware first, then the reset button, the LEDs, the
-- controls), and what is left out because its pin is taken, or is not to be driven. config.lua's, and through it:
--
--   config.pins_used            pin -> what takes it, as the settings have it (gpio.lua refuses them)
--   config.pins_bad             pin -> why it is not to be driven, until the next start (pinguard.lua)
--   config.pin_off(pin)         why nothing in the settings may have this pin until the next start, or nil
--   config.place(setting, i)    where a control asked for is in the list in use
--
--   local pins = require("configpins").install(config)
--   pins.settle(c, warnings, fixed_by)   the settings c without what cannot have its pins (below)
--   pins.leave_out(pins, why)   what uses these is left out until the next start
--   pins.as_at_start()          none bad and none left out, until what it returns is called

local Module = {}

function Module.install(M)
local P = {}

-- [setting] = { [place in the list asked for] = place in the one in use }
local places = {}

-- Where control i of "controls.encoders" or "controls.buttons", as asked for, is in the list
-- in use (an encoder's slot); nil: it is left out
function M.place(setting, i) return places[setting] and places[setting][i] end

-- The controls' GPIO pins, the reset button's and the LEDs' must be free:
-- not the hardware's the settings use (serial MIDI, the I2S DAC, I2C, the
-- display, the USB gadget pin) or another's (the reset button's and the
-- MIDI LED's come first). A control with a pin in use is left out, as are
-- the reset button and the LEDs (a warning): the reset button's pull-up or
-- an LED's output on an I2S DAC's clock would silence it. Hardware that
-- shares a pin is warned of.
-- fixed_by: the settings that hardware went by which only a boot starts (the sound
-- device, the SPI bus, the gadget pin), if c has the next boot's
function P.settle(c, warnings, fixed_by)
  fixed_by = fixed_by or c
  local used, hw = {}, M.HardwarePins           -- used: [pin] = whose
  local function say(text, ...) warnings[#warnings + 1] = text:format(...) end

  -- The hardware, the first to come first
  local i2s, bus = fixed_by.sound.device == "i2s", fixed_by.spi.bus     -- (bus: a display's or a script's: spi.lua)
  local spi = bus and hw["spi" .. bus]
  local hardware = {
    { "serial MIDI", hw.serial_midi }, { "the I2S DAC", i2s and hw.i2s },
    { "the I2S DAC", i2s and c.sound.quad_dac_8chan and hw.i2s_quad }, { "I2C", i2s and hw.i2c },
    { "SPI " .. tostring(bus), spi },
  }
  for _, p in ipairs(M.display_pins(c)) do hardware[#hardware + 1] = p end
  hardware[#hardware + 1] = { "usb.gadget_pin", { fixed_by.usb.gadget_pin } }
  for _, h in ipairs(hardware) do
    local whose, seen = h[1], {}
    for _, pin in ipairs(h[2] or {}) do
      if seen[pin] then
        say("%s: pin %d is given twice", whose, pin)
      elseif used[pin] and used[pin] ~= whose then
        say("%s: pin %d is also used by %s", whose, pin, used[pin])
      end
      seen[pin], used[pin] = true, used[pin] or whose
    end
  end

  -- Whether setting name can have the pin. shares: whose pins it may have too, with a warning
  local function free(name, pin, shares, else_what)
    local by = used[pin]
    if by and by ~= shares then
      say("%s: pin %d is used by %s (%s)", name, pin, by, else_what or "left out")
      return false
    end
    if by then say("%s: pin %d is also used by %s", name, pin, by) end
    return true
  end

  -- (I2C's pins are taken with any I2S DAC, though many have no I2C: a reset button there, as a Pi's
  -- usual one on pin 3, is only warned of. An LED on a pin that is shorted is not driven,
  -- pinguard.lua's word on it given already; the button is an input)
  -- A segment backpack actually drives the bus. Neither a reset on SCL
  -- nor an LED output may share its lines, even with a DAC also present.
  local shares = "I2C"
  if c.display.segments and c.display.segments[1] then shares = nil end
  for _, g in ipairs { { "reset_button", shares = shares, input = true }, { "midi_led", shares = shares },
                       { "fault_led", else_what = "no fault LED" } } do
    local setting, name = c[g[1]], g[1] .. ".pin"
    local pin = setting.pin
    if pin and (not g.input and M.pin_off(pin) or not free(name, pin, g.shares, g.else_what)) then
      setting.pin = nil
    elseif pin then
      used[pin] = used[pin] or name
    end
  end

  for _, list in ipairs { { "encoders", M.EncoderFields }, { "buttons", M.ButtonFields } } do
    local setting, kept = "controls." .. list[1], {}
    places[setting] = {}
    for i, item in ipairs(c.controls[list[1]] or {}) do
      local pins, ok = {}, true
      for _, f in ipairs(list[2]) do
        local pin = f[2] == "pin" and item[f[1]]
        if pin and ok then
          pins[pin] = ("%s[%d].%s"):format(setting, i, f[1])
          ok = free(pins[pin], pin) and not M.pin_off(pin)      -- (its word on that was given)
        end
      end
      if ok then
        for pin, name in pairs(pins) do used[pin] = name end
        kept[#kept + 1] = item
        places[setting][i] = #kept
      end
    end
    if c.controls[list[1]] then c.controls[list[1]] = kept end
  end
  -- (if nothing else has it. Beside an ST7789, which needs it not, a script may have it)
  local miso = spi and c.display.type ~= "st7789" and hw.spi_miso[bus]
  if miso then used[miso] = used[miso] or "SPI " .. bus .. "'s input" end
  M.pins_used = used            -- (gpio.lua refuses them: E11)
end
M.pins_used = {}                -- pin -> what takes it, as the settings have it
M.pins_bad = {}                 -- pin -> why it is not to be driven, until the next start (pinguard.lua)
local left_out = {}             -- pin -> why it is not used until then (M.leave_out): apart, so that
                                -- what is there again is never one that is shorted

-- Why nothing in the settings may have this pin until the next start, or nil
function M.pin_off(pin) return M.pins_bad[pin] or left_out[pin] end

function P.leave_out(pins, why)
  for _, pin in ipairs(pins) do left_out[pin] = why end
end

-- The pins as none was bad or left out, until the function it gives is called
function P.as_at_start()
  local bad, out = M.pins_bad, left_out
  M.pins_bad, left_out = {}, {}
  return function() M.pins_bad, left_out = bad, out end
end

return P
end

return Module
