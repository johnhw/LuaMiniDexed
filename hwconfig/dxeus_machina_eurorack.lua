-- genXnoise dXeus machina
-- https://www.genxnoise.com/product-page/dxeus-machina-minidexed-eurorack-format
--
-- A board preset (lua/config.lua): board = "dxeus_machina_eurorack" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
midi.thru = {
  { from = "ttyS1", to = "ttyS1" },
}
display.type = "ssd1306"
controls.encoders = {
  { clock = 9, data = 10, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", double_click = "home", long_press = "back", hold = "reboot", hold_time = 120000 },
}
