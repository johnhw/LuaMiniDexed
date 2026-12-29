-- diyelectromusic Raspberry Pi MiniDexed IO Module (SSD1306 Version) (RpiMiniDexedSSD1306)
-- https://github.com/diyelectromusic/sdemp_pcbs/tree/main/RpiMiniDexedSSD1306
-- https://diyelectromusic.com/2022/08/16/minidexed-raspberry-pi-io-board-part-2/
--
-- A board preset (lua/config.lua): board = "diyelectromusic-RpiMiniDexedSSD1306" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "ssd1306"
controls.encoders = {
  { clock = 9, data = 10, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", hold = "reboot", hold_time = 120000 },
}
controls.buttons = {
  { pin = 5, click = "back", long_press = "panic" },
  { pin = 6, click = "home" },
}
