-- leftout.lua: the first encoder in the settings has a pin of the DAC's, so it is left out, and the
-- second is ui.lua's first: its step asks for that knob, and hears that one. Beside it: how
-- often the findings are made meanwhile.
local made, from, worked = 0, nil, nil
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
controls.encoders = { { clock = 18, data = 19, turn = "menu" }, { clock = 12, data = 16, turn = "volume:4" } }
debug.walkthrough = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button = nil, nil, nil
    hw.world.monitor, hw.world.telnet = true, true
    local k = hw.knobs[1]
    k.clock, k.data, k.switch, k.half, k.absent, k.ground, k.pos, k.pressed = 12, 16, 26, false, nil, true, 0, false
    hw.knobs[2] = nil
  end,
  pass = function(c)
    local w = c.w
    if not (w and w:step()) then return end
    if not from then
      from = c.ms
      local advice = require "pinsafe.advice"
      local wiring = advice.wiring
      function advice.wiring(facts) made = made + 1 return wiring(facts) end
      c.check("the first is passed over", w.results[1] and w.results[1].title .. " " .. w.results[1].state, "Menu knob off")
      c.check("the second is asked of", w:step().title, "Volume knob")
    end
    if c.ms - from < 20000 then return end              -- (time enough for the advice to be shown)
    if c.ms - from < 20010 then
      c.check("the findings: twice a second", made <= 45, true)
      c.turn(c.knobs[1], 6, true, 100)
      return
    end
    worked = worked or w.results[2]
    if worked or c.ms - from > 40000 then
      c.check("and it is the one heard", worked and worked.title .. " " .. worked.state, "Volume knob works")
      c.check("nothing changed in the settings", #c.config.asked("controls.encoders"), 2)
      c.done()
    end
  end,
}
