-- DTronics DT-DX
-- https://www.dtronics.nl/dt-dx
--
-- A board preset (lua/config.lua): board = "DT-DX" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
sound.chunk_size = 256
sound.channels_swapped = true
display.type = "hd44780"
hd44780.pin_register_select = 27
hd44780.pin_read_write = 16
controls.encoders = {
  { clock = 6, data = 5, turn = "menu", switch = 26, press_turn = "menu_press", click = "select", double_click = "home", long_press = "back", hold = "reboot", hold_time = 120000 },
}
