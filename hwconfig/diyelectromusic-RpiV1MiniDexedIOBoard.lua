-- diyelectromusic MiniDexed Raspberry Pi V1 IO Board (RpiV1MiniDexedIOBoard)
-- https://github.com/diyelectromusic/sdemp_pcbs/tree/main/RpiV1MiniDexedIOBoard
-- https://diyelectromusic.com/2023/02/28/minidexed-raspberry-pi-v1-io-board-part-2/
--
-- A board preset (lua/config.lua): board = "diyelectromusic-RpiV1MiniDexedIOBoard" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "ssd1306"
controls.encoders = {
  { clock = 9, data = 10, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", hold = "reboot", hold_time = 120000 },
}
controls.buttons = {
  { pin = 22, click = "back", long_press = "panic" },
  { pin = 27, click = "home" },
}
