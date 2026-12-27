-- luaminidexed: the LuaMiniDexed release's hardware (README.md, Pinout): a
-- DAC on I2S, a 16x2 LCD on an I2C backpack at 0x27, and two rotary
-- encoders: the menus on GPIO 5, 6 and 13, the volume on 12, 16 and 26.
-- tools/gpio-pinmap.py draws these pins (docs/images/gpio-pinmap.svg).
--
-- A board preset (lua/config.lua): board = "luaminidexed" in minidexed.lua
-- sets these, and minidexed.lua's own settings change any of them. The
-- release's card has them in its minidexed.lua, each in its place:
-- tools/stage-card.sh -b luaminidexed writes each "path = value" line
-- below there, and appends the lines after the last of them.

sound.device = "i2s"
display.type = "hd44780"
hd44780.i2c_address = 0x27
controls.encoders = { { clock = 5, data = 6, switch = 13, turn = "menu", press_turn = "menu_press", click = "select", double_click = "home", long_press = "back", hold = "reboot", hold_time = 120000 }, { clock = 12, data = 16, switch = 26, turn = "volume:4", click = "mute" } }

-- A Pi 4 plays 16 TGs of 32 notes, made at twice 48 kHz (lua/tgpresets.lua),
-- unless a preset is named above
if platform.Model == 4 and not engine.preset then engine.preset = "16x32x2x48" end
