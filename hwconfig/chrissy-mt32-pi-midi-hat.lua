-- mt32-Pi-Midi-Hat by Chrissy version 1.7.2
-- https://github.com/chris-jh/mt32-pi-midi-hat
--
-- A board preset (lua/config.lua): board = "chrissy-mt32-pi-midi-hat" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
midi.thru = {
  { from = "umidi1", to = "ttyS1" },
}
display.type = "ssd1306"
ssd1306.height = 64
controls.encoders = {
  { clock = 10, data = 9, turn = "menu" },
}
controls.buttons = {
  { pin = 17, click = "select", long_press = "home" },
  { pin = 22, click = "down" },
  { pin = 23, click = "up" },
  { pin = 27, click = "back", long_press = "panic" },
}
