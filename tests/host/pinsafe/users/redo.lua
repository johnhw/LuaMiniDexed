-- redo.lua: both knobs and USB MIDI are switched off at first; then "Redo" at the end, and all
-- of them are done properly: they work and are in use, and nothing of the first round is left.
local next_at = 0
local function has(v, word) return v.text:lower():find(word, 1, true) end
return {
  settings = [[
display.type = "none"
sound.device = "i2s"
controls.encoders = { { clock = 5, data = 6, switch = 13, turn = "menu" }, { clock = 12, data = 16, switch = 26, turn = "volume:4" } }
debug.walkthrough = true
]],
  setup = function(hw)
    hw.led, hw.lcd, hw.button = nil, nil, nil
    hw.world.monitor, hw.world.telnet, hw.world.usb_midi = true, true, true
    hw.knobs[2] = hw.knobs[2] or {}
    for i, pins in ipairs { { 5, 6, 13 }, { 12, 16, 26 } } do
      local k = hw.knobs[i]
      k.clock, k.data, k.switch, k.half, k.absent, k.ground, k.pos, k.pressed = pins[1], pins[2], pins[3], false, nil, true, 0, false
    end
  end,
  pass = function(c)
    local w = c.w
    if not w or c.busy() then return end
    if not c.guide.running() then
      local state = {}
      for _, r in ipairs(w.results) do state[r.title] = r.state end
      c.check("redone", c.W.walks, 2)
      c.check("the knobs work", tostring(state["Menu knob"]) .. " " .. tostring(state["Volume knob"]), "works works")
      c.check("and are in use", #c.config.current.controls.encoders, 2)
      c.check("USB MIDI works", state["USB MIDI"], "works")
      c.check("the notes it held were let go as it was switched off", c.W.released, "umidi1")
      c.done()
      return
    end
    local v = w:view(c.ms)
    if not v or v.note or c.ms - w.from < 800 or c.ms < next_at then return end
    next_at = c.ms + 1000
    if c.W.walks == 1 then
      if v.title == "Finished" then c.commands.n()
      elseif v.title:find("knob") then c.commands.d()
      elseif v.title == "USB MIDI" then
        c.W.sent["umidi1"], c.W.sent["ttyS1"] = 1, 1
        c.commands.d()
      else c.commands.y() end
    elseif v.title:find("knob") then
      local k = c.knobs[v.title == "Menu knob" and 1 or 2]
      if has(v, "press") then c.press(k) else c.turn(k, 6, true, 100) end
    elseif v.title == "USB MIDI" then
      c.note(65, "umidi1")
    else c.commands.y() end
  end,
}
