-- guard.lua (pinsafe-test.lua runs it): what pinguard found at power on, in the settings:
-- the real config.lua and pinguard.lua, on natives that remember what is shorted as C++
-- does, through a Lua reset; and what the walkthrough does to it.
return function(check)
  local names = { "config", "pinguard", "native", "fault", "pinsafe.header" }
  local before, file, path = {}, os.tmpname(), package.path
  package.path = arg[1] .. "/src/cores/dexed/lua/?.lua;" .. path
  for _, n in ipairs(names) do before[n] = package.loaded[n] end
  local was = { package.preload.native, rawget(_G, "_NATIVE"), rawget(_G, "MINIDEXED_START") }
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
    guard.io.recover = function() return 0 end
    config.File, config.LastGood = file, file .. ".good"
    config.load(file, { Model = 4, AllToneGenerators = 64, MaxNotes = 64, MultiCore = true, SafeLevel = 0, MaxEncoders = 16,
                        ThruRoutes = 32, MaxRouteSteps = 16, MaxPanes = 16, BlockFrames = 64 })
    return config
  end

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

  os.remove(file)
  os.remove(file .. ".good")
  for _, n in ipairs(names) do package.loaded[n] = before[n] end
  package.path = path
  package.preload.native, _NATIVE, MINIDEXED_START = was[1], was[2], was[3]
end
