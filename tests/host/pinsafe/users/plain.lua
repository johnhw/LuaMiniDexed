-- plain.lua: debug.pinsafe without the walkthrough, and the menu knob on other pins: as it is turned
-- the report says where it is, and what to do; the settings are as they were.
local from, turned
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
controls.encoders = { { clock = 5, data = 6, switch = 13, turn = "menu" } }
debug.pinsafe = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button, hw.knobs[2] = nil, nil, nil, nil
    local k = hw.knobs[1]
    k.clock, k.data, k.switch, k.half, k.absent, k.ground, k.pos, k.pressed = 22, 23, 24, false, nil, true, 0, false
    hw.world.monitor = true
  end,
  pass = function(c)
    from = from or c.ms
    if c.ms - from < 2000 then return end
    if not turned then turned = true c.turn(c.knobs[1], 6, true, 100) end
    if c.ms - from < 15000 then return end
    local e = c.config.current.controls.encoders[1]
    c.check("the settings' pins", e.clock .. " " .. e.data, "5 6")
    local text = c.pinsafe.report()
    c.check("the report: where it is", text:find("it is wired to GPIO 22 (pin 15) and GPIO 23 (pin 16)", 1, true) ~= nil, true)
    c.check("and what to change", text:find("Change its pins in controls.encoders", 1, true) ~= nil, true)
    c.check("nothing to keep", next(c.pinsafe.kept), nil)
    c.done()
  end,
}
