-- diyelectromusic Raspberry Pi 400 MIDI and Audio Module (RPi400MIDIAudio)
-- https://diyelectromusic.wordpress.com/2023/12/18/rpi-400-midi-and-audio-pcb-design/
-- https://diyelectromusic.wordpress.com/2023/12/18/rpi-400-midi-and-audio-pcb-build-guide/
--
-- A board preset (lua/config.lua): board = "diyelectromusic-RPi400MIDIAudio" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
display.type = "ssd1306"
controls.encoders = {
  { clock = 10, data = 9, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", hold = "reboot", hold_time = 120000 },
}
controls.buttons = {
  { pin = 5, click = "back", long_press = "panic" },
  { pin = 6, click = "home" },
}
