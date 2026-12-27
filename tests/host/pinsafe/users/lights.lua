-- lights.lua: a script lights two LEDs in turn (a metronome) on pins that nothing else uses, while
-- the walkthrough asks for a knob: they are not taken for it.
local on, at, from
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
controls.encoders = { { clock = 5, data = 6, turn = "menu" } }
debug.walkthrough = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button, hw.knobs[2] = nil, nil, nil, nil
    hw.knobs[1].absent = true
    hw.world.monitor, hw.world.telnet = true, true
  end,
  pass = function(c)
    if not c.w then return end
    from = from or c.ms
    if not at or c.ms - at >= 500 then
      local gpio = require "gpio"
      at, on = c.ms, not on
      c.W.may_drive[17], c.W.may_drive[27] = true, true
      gpio.write(17, on)
      gpio.write(27, not on)
    end
    if c.ms - from > 20000 then
      local e = c.config.current.controls.encoders[1]
      c.check("the knob stays where it is", e.clock .. " " .. e.data, "5 6")
      c.check("the lights are lit still", (c.W.out[17] or 0) + (c.W.out[27] or 0), 1)
      c.done()
    end
  end,
}
