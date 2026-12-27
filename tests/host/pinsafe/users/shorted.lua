-- shorted.lua: the MIDI LED's pin is shorted to ground, and the fault LED is on a pin of the
-- DAC's: the walkthrough passes over both and drives neither (walkthrough.lua's check of
-- every md_gpio_write), also when it is gone through again. No knobs: they answer in words.
local rounds, seen = 0, {}
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
midi_led.pin = 24
fault_led.pin = 18
controls.encoders = {}
debug.walkthrough = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button = nil, nil, nil
    hw.world.monitor, hw.world.telnet = true, true
    hw.shorts[24] = true
  end,
  pass = function(c)
    local w = c.w
    if not w then return end
    for _, r in ipairs(w.results) do seen[r.title] = r.state end
    if not c.guide.running() then
      rounds = rounds + 1
      c.check("the shorted LED", seen["MIDI LED"], "off")
      c.check("the LED on the DAC's pin", seen["Fault LED"], "off")
      c.check("nothing was driven", next(c.W.out), nil)
      c.check("the shorted LED has no pin", c.config.current.midi_led.pin, nil)
      if rounds == 2 then c.done() end
      seen = {}
      c.commands.pinsafe { "walk" }
      return
    end
    local v = w:view(c.ms)
    if v and not v.note and c.ms - w.from > 800 then c.commands.d() end
  end,
}
