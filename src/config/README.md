# The files for the SD card

| File | What |
|---|---|
| [`minidexed.lua`](minidexed.lua) | every setting at its default, with a comment. **Made by [`tools/export-schema.sh`](../../tools/export-schema.sh)** from [`configschema.lua`](../lua/configschema.lua): change it there |
| [`performance.lua`](performance.lua) | the start-up performance, First Light, written by hand: also the example of all that a performance may have |
| [`wpa_supplicant.conf`](wpa_supplicant.conf) | the template for a Wi-Fi name and password. Never put real ones in it |

[`tools/stage-card.sh`](../../tools/stage-card.sh) puts them on a card, a release's with the settings of its hardware
([`hwconfig/`](../../hwconfig/)) and for a new user written in. QEMU's card has the settings with no sound device, and a performance of the tests' own
([`qemu/`](../../qemu/)). The host test `schema` fails if `minidexed.lua` is not what the tool makes.

What the settings mean is in [`docs/configuring.md`](../../docs/configuring.md). The firmware's `config.txt` is in [`src/`](../README.md).
