-- diyelectromusic Raspberry Pi MiniDexed IO Module (HD44780 Version) (RpiMiniDexedHD44780)
-- https://github.com/diyelectromusic/sdemp_pcbs/tree/main/RpiMiniDexedHD44780
-- https://diyelectromusic.wordpress.com/2022/08/16/minidexed-raspberry-pi-io-board-part-3/
-- notes: ['For=the two buttons, and the rotary encoder switch itself:']
--
-- A board preset (lua/config.lua): board = "diyelectromusic-RpiMiniDexedHD44780" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "hd44780"
hd44780.pin_enable = 10
hd44780.pin_register_select = 9
hd44780.pin_data5 = 27
hd44780.pin_data6 = 17
hd44780.pin_data7 = 4
controls.encoders = {
  { clock = 24, data = 23, turn = "menu", switch = 25, press_turn = "menu_press", click = "select", double_click = "home", long_press = "back", hold = "reboot", hold_time = 120000 },
}
