-- Pimoroni Pirate Audio (screen, buttons and audio output)
-- https://shop.pimoroni.com/search?q=pirate%20audio
--
-- A board preset (lua/config.lua): board = "pirate_audio" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "st7789"
st7789.data = 9
st7789.select = 1
st7789.backlight = 13
st7789.rotation = 90
controls.encoders = {}
controls.buttons = {
  { pin = 5, click = "down" },
  { pin = 6, click = "select" },
  { pin = 16, click = "up" },
  { pin = 24, click = "back", double_click = "home", long_press = "panic" },
}
