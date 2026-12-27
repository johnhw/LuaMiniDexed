-- fault.lua: what the sound's step does as it ends fails (made up): the walkthrough ends, and
-- the controls and the keyboard are given back.
local ended, begun
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
controls.encoders = {}
debug.walkthrough = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button = nil, nil, nil
    hw.world.monitor, hw.world.telnet = true, true
  end,
  pass = function(c)
    local w = c.w
    if not w then return end
    if not c.guide.running() or ended then
      ended = ended or c.ms
      if c.ms - ended < 2000 then return end
      c.check("it ended", c.guide.running(), false)
      c.check("the controls are given back", require("hooks").run("ui.input", "control") or false, false)
      c.check("the keyboard too", require("pckeyboard").focus[1], "the menus")
      c.check("the fault was told", #c.W.errors > 0, true)
      c.done()
      return
    end
    begun = begun or c.ms
    if c.ms - begun > 120000 then ended = c.ms end      -- (it goes on)
    local v = w:view(c.ms)
    if not v or v.note or c.ms - w.from < 800 then return end
    if v.title == "Sound" then
      c.W.demo_fails = true
      c.commands.y()
    else c.commands.d() end
  end,
}
