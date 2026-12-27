# The files for the SD card

| File | What |
|---|---|
| [`minidexed.lua`](minidexed.lua) | every setting with its default, as comments. **Made by [`tools/generate.lua`](../../tools/generate.lua)** from [`configschema.lua`](../lua/configschema.lua): change it there |
| [`performance.lua`](performance.lua) | the start-up performance, First Light, written by hand: also the example of all that a performance may have |
| [`wpa_supplicant.conf`](wpa_supplicant.conf) | the template for a Wi-Fi name and password. Never put real ones in it |

[`tools/stage-card.sh`](../../tools/stage-card.sh) puts them on a card, a release's with its board
([`hwconfig/`](../../hwconfig/)) named and a new user's settings. QEMU's card has the settings with no sound device, and a performance of the tests' own
([`qemu/`](../../qemu/)). The host test `generated` fails if `minidexed.lua` is not what the tool makes.

What the settings mean is in [`docs/configuring.md`](../../docs/configuring.md). The firmware's `config.txt` is in [`src/`](../README.md).
