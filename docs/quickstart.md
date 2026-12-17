# Quick start

This gets MiniDexed playing. For settings, see [configuring.md](configuring.md).
For scripts, see [using_lua.md](using_lua.md).

## What you need

- A Raspberry Pi: 1, 2, 3, 4, 400, 5 or a Zero. A Pi 4 or 5 plays 16 tone
  generators (TGs), and up to 32 if you set it; a Pi 2 or 3 plays 8.
- A microSD card, formatted FAT32.
- Sound out: the headphone jack (works, but noisy except on a Pi 4), an I2S
  DAC such as a PCM5102A or PCM5122 (best), or HDMI.
- A MIDI keyboard on USB. A DIN MIDI circuit on the serial pins works too.
- Optional: a 16x2 character LCD (HD44780, on GPIO or an I2C backpack) or an
  SSD1306 / ST7789 display, and a KY-040 rotary encoder.

## 1. Make the SD card

**The image is all you need.** Download `MiniDexed-VERSION-image.zip`, unzip
it, and write the `.img` file to the card with Raspberry Pi Imager ("Use
custom"), balenaEtcher or `dd`. This erases the card. The card is then
complete: put it in the Pi and play. The program, the settings, the start-up
performance and the bundled performances are all on it, and the Lua code is
built into the program.

The other zip, `MiniDexed-VERSION-files.zip`, is for tinkering. It holds the
same card's files unpacked (in `sdcard/`), for when you want to:

- update a card without erasing it (copy only the `kernel*.img` files to keep
  your own settings and performances);
- use all of a card bigger than 256 MB (the image's partition is 256 MB);
- format the card yourself and choose what goes on it.

Both zips also hold the documentation (`docs/`), example scripts (`examples/`)
and the source of every built-in Lua module (`lua-modules/`), for when you want
to change the code ([using_lua.md](using_lua.md)). The `README.txt` in each
says more.

For more voices: run `getsysex.sh`, then copy the `sysex/voice` folder it makes
onto the card. (Yamaha's voice banks can't be shipped. Without them the card
plays the built-in ROM1A bank, and the bundled performances carry their own
voices.)

The card then holds:

| Path | What it is |
|---|---|
| `kernel*.img`, `config.txt`, `cmdline.txt`, boot files | The program and the Pi's boot files |
| `minidexed.lua` | The settings |
| `performance.lua` | The default performance (what each TG plays) |
| `performance/` | More performances, in banks |
| `sysex/voice/` | Voice banks (`.syx`, 32 voices each) |
| `boards/` | Presets for known boards (`board = "NAME"`) |
| `lua/` | Your scripts in `lua/scripts/`, and any module you replace (the modules are built in) |

## 2. Pick your hardware

If your board has a preset in `boards/`, name it in `minidexed.lua`:

```lua
board = "pirate_audio"          -- boards/pirate_audio.lua
```

The preset sets the sound device, display and controls the board has; any of
them you also set in `minidexed.lua` replaces the board's.

Otherwise open `minidexed.lua` in a text editor and set at least:

```lua
sound.device = "i2s"            -- "pwm" (headphone jack), "i2s" (DAC) or "hdmi"
display.type = "hd44780"        -- or "ssd1306", "st7789"; "none" (the default)
hd44780.i2c_address = 0x27      -- only for an LCD with an I2C backpack
```

The default control is a KY-040 encoder on GPIO 10, 9 and 11 (switch).

## 3. Boot and play

1. Put the card in the Pi, plug in the keyboard and the audio, and power on.
2. Play. The start-up performance, *First Light*, layers 16 TGs (8 on a
   Pi 2 or 3) on every MIDI channel. Try the mod wheel, aftertouch, CC 74
   (brightness), CC 91 and 93 (reverb send and chorus), and CC 85, which freezes
   the reverb tail. The comments at the top of `performance.lua` list what
   each TG plays. To start from something plainer, load another performance
   from the menu, or replace the file.

If the Pi stops responding a few seconds after boot, delete `usbspeed=full`
from `cmdline.txt` and try again.

## 4. The menus

With the encoder:

| Do | To |
|---|---|
| Turn | Move through items, or change a value |
| Click | Select (enter) |
| Double click | Go to the top (home) |
| Long press | Back |
| Turn while pressed | Change program, bank or TG (shortcuts) |
| Hold 2 minutes | Reboot |

The top menu has one entry per TG (voice, bank, volume, pan, channel, edit
voice, note limits...), then Effects, Master Volume, Performance (load,
save, delete), All TGs, MIDI and Problems (below).

A USB PC keyboard works the menus too: up/down arrows move, right arrow or
Enter selects, left arrow or Esc goes back, Home goes to the top, Page Up/Down
change program, Tab changes TG, and keypad +/- set the master volume. The
other keys play notes.

MIDI CCs 46-56 work the menus from a controller too (see `midi.cc` in
[configuring.md](configuring.md)).

## 5. Map your controller

Many controls already do something: the mod wheel, volume (CC 7), pan (10),
expression (11), sustain (64), resonance (71), cutoff (74), the reverb send (91)
and detune (94). To give your knobs and faders other jobs, with MIDI learn:

1. Open MIDI → Learn Mode and turn it On.
2. Open any parameter in the menus (TG1 → Cutoff, an operator's level in Edit
   Voice, Effects → Reverb → Size...). Line 1 says *Learn*.
3. Move a knob. The screen shows the CC and what it moves now (and what it did
   before, if anything).
4. Open the next parameter and move the next knob, and so on.
5. Turn Learn Mode Off.

MIDI → Learnt CCs lists them; Select on one forgets it. They are kept on the
card and come back at every boot. See [MIDI learn](configuring.md#midi) for
encoders and for knobs that jump.

## 6. Getting more voices and performances

- **Voices:** put `.syx` banks in `sysex/voice/`. Name them
  `000001_name.syx`, `000002_other.syx`... to set the bank numbers.
- **Performances:** save them from the Performance menu, or copy
  `.lua` performance files into `performance/001_BankName/`.

## Upgrading from an older MiniDexed

The `.ini` files of older versions are no longer read. Convert a copy of the
old card with:

```
python3 tools/ini2lua.py sd /path/to/old/card
```

This writes `minidexed.lua`, `performance.lua` and a `.lua` beside each
performance `.ini`. Then copy them to the new card.

## If something goes wrong

- **A mistake in a file:** a setting, a performance value or a script that
  is not valid is left out (a setting gets its default), and MiniDexed goes
  on. A few seconds after boot the display then says how many problems there
  were, and shows the first, for example `sound.device: "i2c" is not ...`. The
  whole log is written to `minidexed.log` on the card, to read on a
  computer. The **Problems** menu (at the end of the top menu) shows each one:
  turn to go through them, Select writes the log to the card again.
- **No sound:** check `sound.device`. On HDMI the TV must take audio.
- **A setting has a mistake:** MiniDexed logs it and uses the default. If
  `minidexed.lua` has a syntax error, it uses the last copy that worked
  (`minidexed.last-good.lua`).
- **A script misbehaves, or there is no sound:** send MIDI System Reset to
  silence the notes, unmute, put the master volume back to its setting and
  put the scripts back as at boot (one loaded over SysEx goes), or All Notes
  Off just to silence it. A full reset in safe mode (no user scripts) is
  `tools/lua-sysex.py reset --safe`, or holding the reset button, if one is
  set up (`reset_button.pin`).
- **Seeing the log:** put `logdev=ttyS1` in `cmdline.txt` and connect a
  3.3 V serial adapter to GPIO 14/15 at 115200 baud. The log and a command
  console are then on that port (type `help`).
