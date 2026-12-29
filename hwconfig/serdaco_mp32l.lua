-- Serdaco MP32L
-- https://www.serdashop.com/MP32L
--
-- A board preset (lua/config.lua): board = "serdaco_mp32l" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
midi.thru = {
  { from = "umidi1", to = "ttyS1" },
}
display.type = "ssd1306"
ssd1306.rotate = true
controls.encoders = {}
controls.buttons = {
  { pin = 17, click = "down" },
  { pin = 22, click = "back", long_press = "panic" },
  { pin = 23, click = "select", long_press = "home" },
  { pin = 27, click = "up" },
}
