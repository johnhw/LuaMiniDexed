-- lualint: globals _NATIVE MINIDEXED_START (as the kernel has them)
-- guard.lua (pinsafe-test.lua runs it): what pinguard found at power on, in the settings:
-- the real config.lua and pinguard.lua, on natives that remember what is shorted as C++
-- does, through a Lua reset; and what the walkthrough does to it.
return function(check)
  local names = { "config", "pinguard", "native", "fault", "pinsafe.header" }
  local before, file, path = {}, os.tmpname(), package.path
  package.path = arg[1] .. "/src/cores/dexed/lua/?.lua;" .. path
  for _, n in ipairs(names) do before[n] = package.loaded[n] end
  local was = { package.preload.native, rawget(_G, "_NATIVE"), rawget(_G, "MINIDEXED_START") }
  local recoveries = 0
  local kept = 0                                -- (C++'s: a start of Lua does not clear it)
  local bit = require "bit"

  local function start(n, text)
    local f = assert(io.open(file, "wb"))
    f:write(text)
    f:close()
    for _, name in ipairs(names) do package.loaded[name] = nil end
    package.preload.native = function()
      return setmetatable({ constants = {}, test = {}, md_gpio_shorted = function(pins) kept = bit.bor(kept, pins) return kept end },
        { __index = function() return function() return 0 end end })
    end
    _NATIVE, MINIDEXED_START = {}, n
    local config, guard = require "config", require "pinguard"
    guard.io.levels = function() return 0x1FC end
    guard.io.try = function(pin, level)
      if n > 1 then error("a pin tried after a reset, as its device runs") end
      return pin ~= 24 and level == 1 and 0xFFFFFFF or 0
    end
    guard.io.recover = function() recoveries = recoveries + 1 return 0 end
    config.File, config.LastGood = file, file .. ".good"
    config.load(file, { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0, MaxEncoders = 16,
                        ThruRoutes = 32, MaxPanes = 16, BlockFrames = 64 })
    return config
  end

  local led = start(1, [[
sound.device = "pwm"
display.type = "none"
display.segments = { { digits = 8 } }
midi_led.pin = 2
controls.buttons = { { pin = 3, click = "select" } }
]])
  check("segment display alone: pinguard recovers the bus", recoveries, 1)
  check("segment display: SDA", led.pins_used[2], "I2C")
  check("segment display: SCL", led.pins_used[3], "I2C")
  check("segment display: no LED on SDA", led.current.midi_led.pin, nil)
  check("segment display: no button on SCL", #led.current.controls.buttons, 0)
  check("two boards at one address", led.set("display.segments", { {}, {} }), nil)
  led.set("display.segments", {})
  check("segment display removed: button restored", #led.current.controls.buttons, 1)
  led.set("display.segments", { {} })
  check("segment display added live: button left out", #led.current.controls.buttons, 0)

  local File = "midi_led.pin = 24\ncontrols.encoders = { { clock = 5, data = 6, turn = \"menu\" } }\n"
  local config = start(1, File)
  check("a shorted LED is off", config.current.midi_led.pin, nil)
  check("a shorted LED: what was asked for", config.asked("midi_led.pin"), 24)
  config = start(2, File)
  check("after a Lua reset it is off still", config.current.midi_led.pin, nil)
  check("and what may not be driven is known", config.pins_bad[24] ~= nil, true)

  -- Switched off in the walkthrough, and there again: a shorted pin is not
  config.leave_out({ 24, 5 }, "switched off in the walkthrough")
  check("left out: the knob", #config.current.controls.encoders, 0)
  check("left out: why", config.pin_off(5), "switched off in the walkthrough")
  config.leave_out({ 24, 5 }, nil)
  check("there again: the knob", #config.current.controls.encoders, 1)
  check("there again: not the shorted LED", config.current.midi_led.pin, nil)

  -- What was found of the wiring: not in a checkpoint, and an undo leaves it
  local clock = function() return config.current.controls.encoders[1].clock end
  config.set("midi.program_change", not config.get("midi.program_change"))
  local undo = config.changes()
  config.set_for_now("controls.encoders", { { clock = 17, data = 27, turn = "menu" } })
  check("found elsewhere: used there", clock(), 17)
  check("found elsewhere: not a change to keep", config.changes()["controls.encoders"], nil)
  check("the others are", config.changes()["midi.program_change"] ~= nil, true)
  config.restore(undo)
  check("found elsewhere: an undo leaves it", clock(), 17)
  config.set("controls.encoders", { { clock = 9, data = 27, turn = "menu" } })
  check("set by the user since: theirs", config.changes()["controls.encoders"][1].clock, 9)
  config.restore(undo)
  check("and undone", clock(), 5)

  -- The pins of what is not in the lists above it: the quad DAC's, and SPI's input, which gives way
  local function used(settings, model)
    local c = config.resolve(settings, { Model = model or 5, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true,
      MaxEncoders = 16, ThruRoutes = 32, MaxPanes = 16, BlockFrames = 64 })
    return config.pins_used, c
  end
  local quad = used { sound = { device = "i2s", quad_dac_8chan = true }, engine = { tone_generators = 8 } }
  check("the quad DAC's other data lines", ("%s, %s, %s"):format(quad[23], quad[25], quad[27]), "the I2S DAC, the I2S DAC, the I2S DAC")
  check("without it they are free", used({ sound = { device = "i2s" } })[25], nil)
  check("SPI's input", used({ spi = { bus = 0 } }, 4)[9], "SPI 0's input")
  check("beside a display that is only written, a script may have it", used({ display = { type = "st7789" }, controls = { encoders = {}, buttons = {} } }, 4)[9], nil)
  local pins, c = used({ spi = { bus = 0 }, controls = { encoders = { { clock = 9, data = 6, turn = "menu" } }, buttons = {} } }, 4)
  check("a knob on it stays", #c.controls.encoders .. " " .. pins[9], "1 controls.encoders[1].clock")

  -- Which encoder is which, once one is left out
  used({ sound = { device = "i2s" }, controls = { encoders = { { clock = 18, data = 6, turn = "menu" },
    { clock = 5, data = 12, turn = "volume" } }, buttons = {} } }, 4)
  check("left out", config.place("controls.encoders", 1), nil)
  check("the second is the first slot", config.place("controls.encoders", 2), 1)

  os.remove(file)
  os.remove(file .. ".good")
  for _, n in ipairs(names) do package.loaded[n] = before[n] end
  package.path = path
  package.preload.native, _NATIVE, MINIDEXED_START = was[1], was[2], was[3]
end
