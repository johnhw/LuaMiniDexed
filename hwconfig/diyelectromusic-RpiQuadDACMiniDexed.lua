-- diyelectromusic MiniDexed Quad DAC (RpiQuadDACMiniDexed)
-- https://github.com/diyelectromusic/sdemp_pcbs/tree/main/RpiQuadDACMiniDexed
-- https://diyelectromusic.com/2024/06/09/minidexed-quad-dac-pcb-design/
-- https://diyelectromusic.com/2024/06/09/minidexed-quad-dac-pcb-build-guide/
--
-- A board preset (lua/config.lua): board = "diyelectromusic-RpiQuadDACMiniDexed" in minidexed.lua sets
-- these, and minidexed.lua's own settings change any of them.

sound.device = "i2s"
sound.quad_dac_8chan = true
engine.tone_generators = 8      -- (the quad DAC needs 8: one per output)
display.type = "ssd1306"
ssd1306.rotate = true
controls.encoders = {
  { clock = 10, data = 9, turn = "menu", switch = 11, press_turn = "menu_press", click = "select", hold = "reboot", hold_time = 120000 },
}
controls.buttons = {
  { pin = 5, click = "back", long_press = "panic" },
  { pin = 6, click = "home" },
}
