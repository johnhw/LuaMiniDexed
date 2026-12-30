# Board presets

Choose the preset that matches your board to set its audio output,
display, knobs and buttons together. Open `minidexed.lua` on the SD
card and set `board` to the filename below without `.lua`. For example,
use `board = "pirate_audio"` for a Pimoroni Pirate Audio board. Restart
after saving.

The presets are stored in `boards/` on the card. You can override any
preset setting in `minidexed.lua`. [Board preset options](../docs/configuring.md#board-presets)

| File | Board |
|---|---|
| [`luaminidexed.lua`](luaminidexed.lua) | the [pinout in the wiring guide](../docs/wiring.md#pinout), **and the release's card** |
| [`DT-DX.lua`](DT-DX.lua) | DTronics DT-DX |
| [`chrissy-mt32-pi-midi-hat.lua`](chrissy-mt32-pi-midi-hat.lua) | Chrissy's mt32-pi MIDI hat |
| [`diyelectromusic-RPi400MIDIAudio.lua`](diyelectromusic-RPi400MIDIAudio.lua) | diyelectromusic's MIDI and audio module for a Pi 400 |
| [`diyelectromusic-RpiMiniDexedHD44780.lua`](diyelectromusic-RpiMiniDexedHD44780.lua), [`diyelectromusic-RpiMiniDexedSSD1306.lua`](diyelectromusic-RpiMiniDexedSSD1306.lua) | its IO module, with an LCD or an OLED |
| [`diyelectromusic-RpiQuadDACMiniDexed.lua`](diyelectromusic-RpiQuadDACMiniDexed.lua) | its board with four DACs |
| [`diyelectromusic-RpiV1MiniDexedIOBoard.lua`](diyelectromusic-RpiV1MiniDexedIOBoard.lua) | its IO board for a Pi 1 |
| [`dxeus_machina_eurorack.lua`](dxeus_machina_eurorack.lua), [`genxnoise_desktop_module.lua`](genxnoise_desktop_module.lua) | genXnoise's Eurorack and desktop modules |
| [`pirate_audio.lua`](pirate_audio.lua) | Pimoroni's Pirate Audio |
| [`serdaco_mp32l.lua`](serdaco_mp32l.lua) | Serdaco's MP32L |

To add one, copy the nearest. Its name is what users write, so it never changes afterwards. Only what the board fixes belongs in it. The host test
`ini2lua` loads each and allows no warning.

`luaminidexed.lua` is also read line by line: [`tools/gpio-pinmap.py`](../tools/gpio-pinmap.py) draws its pins. Keep one setting to a line.
