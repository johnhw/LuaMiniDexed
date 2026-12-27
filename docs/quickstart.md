# Quick start

This page gets MiniDexed playing: make an SD card, plug in, play. None of it
needs programming. [Going further](#going-further), at the end, leads on to
the rest.

A few words first. MiniDexed is a Yamaha DX7-style FM synthesizer, many
times over: it runs many *tone generators* (TGs) at once (16 on a Pi 4 as the
card comes, up to 64; 32 on a Pi 5, 8 on a Pi 2 or 3), each one a
synth of its own. A *voice* is one sound, as on a DX7. A *performance* says
what every TG plays: its voice, its MIDI channel, its volume and so on.

## What you need

- **A Raspberry Pi.** A Pi 4 or 5 is best. A Pi 2, 3 or Zero 2
  plays 8 TGs, and a Pi 1 or the first Zero plays one.
- **A microSD card,** 8 GB or more. Everything on it is erased.
- **The Pi's power supply.**
- **Headphones or speakers,** on an I2S DAC board (a PCM5102A or
  PCM5122): the card is set up for one. The sound also goes to an HDMI
  monitor's speakers. For the Pi's own headphone socket (clean on a Pi 4,
  noisy on older ones), change one setting: see
  [Other sound outputs](#other-sound-outputs). The Pi 5, Pi 400 and Zero
  have no headphone socket.
- **A MIDI keyboard with USB.** No MIDI keyboard? A USB computer keyboard
  plays notes too.
- Optional: a 16x2 LCD on an I2C backpack (address 0x27) and two rotary
  knobs (KY-040 encoders): one for the menus (GPIO 5, 6, switch 13), one for
  the volume (GPIO 12, 16, switch 26), wired as the README's pinout shows.
  The card is set up for them. Another display needs a setting changed. An HDMI monitor shows
  the dashboard.

## 1. Make the SD card

1. Download `MiniDexed-VERSION-image.zip` from this project's Releases
   page on GitHub, and unzip it. Inside is a `.img` file.
2. Install [Raspberry Pi Imager](https://www.raspberrypi.com/software/) on
   your computer and run it:
   - **Device:** your Pi.
   - **Operating system:** scroll down to **Use custom**, and pick the
     `.img` file.
   - **Storage:** your SD card, 8 GB or more (a smaller one: use the
     files zip, below).
   - Click **Next**. If it asks about "OS customisation", choose **No**:
     that is for Raspberry Pi OS, not MiniDexed.
3. Wait for it to write and check the card: 5-15 minutes, as the image
   is 7.5 GB (nearly all of it empty: room for recordings).

That's it: the card is complete. (balenaEtcher works too.)

## 2. Plug in and play

1. Put the card in the Pi.
2. Plug the keyboard into a USB socket and the headphones or speakers into
   the DAC.
3. Plug in the power. A second or two later, MiniDexed is ready.
4. Play. The start-up performance answers on any MIDI channel. Try the mod
   wheel, the sustain pedal and aftertouch.

**It starts quiet on purpose,** so it doesn't blast your ears: the master
volume is 27 of 127. Turn it up in the menus (Master Volume), or on your
amplifier.

**No sound?** Check the cable and the volume, and that the sound output is
the one you use ([Other sound outputs](#other-sound-outputs)). If the Pi
stops responding a few seconds after it starts, see
[If something goes wrong](#if-something-goes-wrong).

## 3. Find your way round

With a display and a knob:

| Do | To |
|---|---|
| Turn | Move through the items, or change a value |
| Click | Choose (go in) |
| Long press | Back |
| Double click | Back to the top |
| Turn while pressed | Change program, bank or TG (shortcuts) |

The top menu starts with Tone, which has a menu per TG (its voice, volume,
pan, MIDI channel, note range, voice editing...), in groups of eight (TG1-8,
TG9-16, ...; groups of TGs not in use are passed over), then Effects,
Master Volume, Performance (load, save, delete), All TGs, MIDI and Problems.

A USB computer keyboard works the menus too: the arrow keys move, Enter
chooses, Esc goes back, Home goes to the top, Page Up and Page Down change
program, Tab changes TG, and the keypad's + and - set the master volume.
The letter keys play notes, as the patch editor's: the Z row from C2 (MIDI 48),
the Q row an octave above; the keypad's * and / move them an octave up and down.

With the menus on an HDMI screen (a layout with `panels.menu`, see
[configuring](configuring.md)), the keys follow the screen: ↑ and ↓ always move the
highlight (every list ends with Back). On a value, ← and → change it (Shift: by 1, Ctrl:
10 steps), Home and End go to its ends, Delete sets its default, and Enter opens a field
to type a number (`64`, `+5`, `*2`, `2.5k`), or flips a switch; on anything else → or
Enter opens it and ← goes back (Save takes an Enter). Esc and Backspace go back. On a value with named steps (Channel, Mono/Poly) Enter opens their list. Ctrl+F searches: the items
of the list shown, or on a voice the bank's voices, on a bank the banks, on a
performance the bank's performances. In such a list typing narrows it to the names that
hold the text, ↑ and ↓ move, Enter takes one, Esc closes it. A name (a voice's, a new
performance's) is typed in place: ← and → move along it, Backspace and Delete delete,
Enter saves (a new performance). The arrows, Backspace and Delete repeat while held.
With Ctrl held, no key plays a note: Ctrl+Z undoes the last change made through the
menus (and shows its item), Ctrl+Y makes it again. F12 gives the keys to the screen's
Lua console, if the layout has one, and F12 again gives them back; F11 shows a Lua
console over the whole screen, and F11 again the dashboard. Shift+Page Up and
Shift+Page Down page the screen's log back and forward, and Shift+End shows the newest
lines again. Ctrl+Page Up and Ctrl+Page Down page the dashboard's list of TGs. With no
log on the screen, Shift+Page Up and Down change program, as Page Up and Down do.

## 4. More sounds

- **Performances:** Performance → Load in the menus. The card comes with a
  set of them.
- **Voices:** a TG's menu → Voice picks another voice from its bank. The
  card has the DX7's first ROM bank built in. For more, copy DX7 bank files
  (`.syx`, 32 voices each) into `sysex/voice/` on the card, named
  `000001_mybank.syx`, `000002_other.syx`... (the number is the bank's).
  Yamaha's banks can't be included, but many free DX7 banks are online.
- **A whole collection of voices:** put it in `sysex/library/` as it is, zips and all. A TG's
  menu → Library browses it by folder, finds voices by name, plays them as you turn, and Select
  keeps one in your favourites ([The library](configuring.md#the-library)).
- **Your own performances:** set up the TGs and effects in the menus, then
  Performance → Save: Overwrite, or New for a file of its own. When the bank is
  full, New goes to the next bank with room, and the display says which.
- **The patch editor:** edit sounds and whole performances on a computer, in
  a web browser, and copy them to the card. It is in
  `MiniDexed-VERSION-editor.zip`: see [The patch editor](patch_editor.md).

## 5. Keep what you just played

The card comes set to record all the time, in memory: the last 15 minutes are always
there (less on a Pi with little memory). When something good happened, open **Record** in
the menus and choose **Save**. The sound, with its MIDI and the performance, goes to
`recordings/` on the card, or on a USB drive if one is plugged in.

**While it saves you hear nothing:** the sound is muted, for about half a minute if all 15
minutes are there, and notes are not played. The display and the HDMI screen show how
far it is, and a MIDI LED, if you have one, stays lit. Then it records again, from
empty. A panic (All Notes Off) stops a save, and nothing is lost: save again. To do
without it, set `mode = "off"` under `record = {`; see
[Recording](configuring.md#recording).

## 6. Use your knobs (MIDI learn)

Many controllers already do something: the mod wheel, volume (CC 7), pan
(10), expression (11), sustain (64), filter resonance (71) and cutoff (74),
reverb (91) and detune (94). To give your keyboard's knobs and faders other
jobs:

1. In the menus, open MIDI → Learn Mode and turn it On.
2. Open any value in the menus (TG1 → Cutoff, Effects → Reverb → Size,
   an operator's level...).
3. Move a knob. The display shows what it controls now.
4. Open the next value and move the next knob, and so on.
5. Turn Learn Mode Off.

MIDI → Learnt CCs lists them; choosing one forgets it. They are kept on the
card. See [MIDI learn](configuring.md#midi) for endless encoders and for
knobs that jump.

## Wi-Fi

The network is on, and needs only your Wi-Fi's name and password:

1. Put the card in your computer and open `wpa_supplicant.conf` in a text editor.
2. Put your network's name for `my-ssid` and its password for `my-password`. Keep the
   quotes. Capitals matter.
3. Change `country=GB` to your country's two letters (`US`, `DE`, `JP`...).
4. Save, put the card back and power the Pi on. About ten seconds later the display shows
   the Pi's address, and the HDMI dashboard's Network panel keeps it.

It joins WPA2 networks, at 2.4 or 5 GHz. One on 5 GHz alone takes about ten seconds more. So does one that
hides its name, which needs a line `scan_ssid=1` as well, below the `ssid` line. If it does not join, the Problems menu says so after
half a minute: check the name, the password and the country. A Pi with a network cable
instead: in `minidexed.lua`, add the line `network.type = "ethernet"` at the end.

The Pi is then `MiniDexed.local` on your network. A Mac, an iPad or a PC with rtpMIDI finds
it as a network MIDI device. To copy files to and from the card without taking it out, set
`network.ftp = true` as well, and choose a password of your own (`network.ftp_password`):
anyone on your network can use it. See [Network](configuring.md#network) for the rest.

## Other sound outputs

The card is set up for the README's [pinout](../README.md#pinout): a DAC and a
16x2 LCD on an I2C backpack at 0x27 (the board preset
`boards/luaminidexed.lua`, which `minidexed.lua` names). For the headphone
socket, HDMI alone or another display, change a setting or two on the card:

1. Put the card in your computer. It shows as a drive.
2. Open `minidexed.lua` in a text editor (Notepad, TextEdit). Lines starting
   with `--` are notes: every setting there is, with its default. To set one, add a line of your
   own at the end of the file, or take the two dashes before it away and change it. What the file
   sets counts over the board's.
3. The headphone socket: `sound.device = "pwm"`. HDMI alone: `sound.device = "hdmi"`. Keep the
   quotes.
4. Another display: `display.type = "ssd1306"` (a small OLED), `"st7789"`, or
   `"none"`. A 16x2 LCD at another I2C address: `hd44780.i2c_address = 0x3F`, say; one wired
   to the pins, not I2C: `hd44780.i2c_address = false`.
5. Save, put the card back in the Pi and power it on.

Some ready-made boards have a preset in `boards/` on the card that sets all
of this at once: near the top of `minidexed.lua`, change `board = "luaminidexed"` to
`board = "pirate_audio"` (for example).

A mistake in the file doesn't stop MiniDexed: it uses the last settings that
worked, and says what was wrong (below). The shipped `minidexed.lua` lists every
setting; [Configuring](configuring.md) explains them, including the pins for a
knob, buttons and displays.

## If something goes wrong

- **A knob, a display, the sound, Wi-Fi or a monitor does not work,** or you
  have just built the hardware: let MiniDexed try each part with you. Add
  `debug.walkthrough = true` at the end of `minidexed.lua`, start the Pi, and
  follow what the monitor or the display says ([Wiring](wiring.md); with only
  a small display, the [guide](lcd_guide.md) to have beside you). With
  nothing to read it on, wait ten seconds or so, switch off, and read
  `WIRING-REPORT.txt` on the card: it says what is wrong and what to do.
- **The Pi stops responding a few seconds after it starts:** open
  `cmdline.txt` on the card, delete `usbspeed=full` from it, and save.
- **USB devices come and go on a Pi 4:** its bootloader may be old. Raspberry Pi
  Imager can write a card that updates it (**Misc utility images**, Bootloader).
- **No sound:** check `sound.device` in `minidexed.lua` (above). On HDMI, the TV
  or monitor must play sound.
- **Notes stuck, or things gone strange:** send All Notes Off from your
  keyboard (often a "panic" button), or switch off and on again.
- **A mistake in a file** (a setting, a performance, a script): MiniDexed
  leaves it out and carries on. A few seconds after it starts, the display
  says how many problems there were. The **Problems** menu, at the end of
  the top menu, shows each one, and they are written to `minidexed.log` on
  the card for reading on a computer.

## Going further

Everything above works from the image alone. The rest of MiniDexed is there
when you want it:

- **[Configuring](configuring.md):** the settings: sound, MIDI, controls,
  buttons, displays, effects, the network (Wi-Fi, FTP, OSC), microtuning;
  and the performance files.
- **[The patch editor](patch_editor.md):** edit voices, operators,
  envelopes and effects in a browser, hearing the result as the Pi plays it.
- **[Using Lua](using_lua.md):** MiniDexed's menus, MIDI handling and
  controls are Lua scripts you can read and change. Add your own: note
  filters, arpeggios, chords, menu items, new buttons, operator waves and
  algorithms.
- **[Live coding](live_coding.md):** change a script while you play, and
  hear the change at once.
- **[Lua API at a glance](lua_api.md):** the functions scripts can use.

### The files zip

`MiniDexed-VERSION-files.zip` holds the same card's files unpacked (in
`sdcard/`), for tinkering. Use it to:

- update a card without erasing it: copy only the `kernel*.img` files, to
  keep your own settings and performances;
- use all of a card bigger than 8 GB (the image makes a 7.5 GB
  partition), or a card smaller than that. Format it as FAT32, with 32 KB
  clusters if you will record (the release's `README.txt` says how on each
  system), and copy the files in `sdcard/` onto it;
- set up a card your own way.

It also holds the patch editor ([`patch_editor/`](../patch_editor/), as does the
`-editor.zip`). It and the image zip both hold the documentation (`docs/`),
example scripts ([`examples/`](../examples/)) and the source of every built-in Lua module
(`lua-modules/`).

### What's on the card

| Path | What it is |
|---|---|
| `kernel*.img`, `config.txt`, `cmdline.txt`, boot files | The program and the Pi's boot files |
| `minidexed.lua` | The settings |
| `performance.lua` | The start-up performance |
| `performance/` | More performances, in banks (Soundplantage's), and their PDF list |
| `boards/` | Presets for known boards (`luaminidexed.lua`: the card's own hardware) |
| `lua/library/` | The example scripts, which performances and settings can load (the HDMI dashboard among them) |
| `lua/scripts/` | Yours: scripts loaded at every boot (make the folder) |
| `pictures/` | Pictures for the HDMI screen (the logo, for `screen.splash`) |
| `tools/` | `ini2lua.py` and `schema.json`, to convert an older card (below) |
| `getsysex.sh` | Fetches voice banks, on a computer |
| `firmware/`, `wpa_supplicant.conf` | Wi-Fi: the firmware, and your network (to fill in) |
| `sysex/voice/` | Yours: voice banks (`.syx`); none ship (`getsysex.sh` fetches some) |
| `sysex/library/` | Yours: collections of voices, with any names, in folders or zips |

### Upgrading from an older MiniDexed

This version doesn't read the `.ini` files of older versions. Convert a copy
of the old card with:

```
python3 tools/ini2lua.py sd /path/to/old/card
```

This writes `minidexed.lua`, `performance.lua` and a `.lua` beside each
performance `.ini`. Copy them to the new card.

### Without a display

The log and a command console are on the Pi's serial port: put
`logdev=ttyS1` in `cmdline.txt` and connect a 3.3 V serial adapter to GPIO
14 and 15 at 115200 baud (type `help`). With the network on, the same
console is on telnet. See [Using Lua](using_lua.md#the-serial-console).
