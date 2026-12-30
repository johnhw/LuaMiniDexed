# Quick start

This page gets MiniDexed playing: make an SD card, plug in, play. None of it
needs programming.

**Were you given a box that is ready?** Begin at [Plug in and play](#2-plug-in-and-play).

**In this page:** [what you need](#what-you-need),
[the SD card](#1-make-the-sd-card), [plugging in](#2-plug-in-and-play),
[the menus](#3-find-your-way-round), [more sounds](#4-more-sounds),
[keeping what you played](#5-keep-what-you-just-played),
[your knobs](#6-use-your-knobs-midi-learn), [Wi-Fi](#wi-fi),
[other outputs and displays](#other-sound-outputs),
[when something is wrong](#if-something-goes-wrong),
[updating](#updating-to-a-newer-release),
[what is on the card](#whats-on-the-card).
[Going further](#going-further) leads on to the rest.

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
  monitor's speakers (not on a Pi 5, which needs the DAC). For the Pi's own headphone socket (clean on a Pi 4,
  noisy on older ones), change one setting: see
  [Other sound outputs](#other-sound-outputs). The Pi 5, Pi 400 and Zero
  have no headphone socket.
- **A MIDI keyboard with USB.** No MIDI keyboard? A USB computer keyboard
  plays notes too, and [a game pad](#play-with-a-game-pad) a chord.
- Optional: a 16x2 LCD on an I2C backpack (address 0x27) and two rotary
  knobs (KY-040 encoders): one for the menus (GPIO 5, 6, switch 13), one for
  the volume (GPIO 12, 16, switch 26), wired as the [pinout](wiring.md#pinout) shows.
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

**From a computer or a DAW:** its tracks can play a TG each, by their MIDI channels. Through a USB MIDI interface nothing needs setting; or let the Pi be a USB MIDI
device itself, on one cable: `usb.gadget = true` in `minidexed.lua` ([which Pis and which socket](settings.md#usb)). For a channel to
each TG, load **INIT-Multitim.** or **pure DX7** (Performance, bank 128); for all of them on one, **All TGs → Channel**.

**A new card starts quiet,** so it doesn't blast your ears: the master
volume is 27 of 127. Turn it up with the volume knob, in the menus (Master Volume), or on your
amplifier. With neither a display nor an HDMI monitor, set it on the card: put it
in your computer, open `minidexed.lua` in a text editor, and add the line
`sound.master_volume = 64` at the end. After that it starts at the volume you left it at, but never louder than
about half (64): so it does not hurt in the next room ([the volume](configuring.md#the-volume)).

**No sound?** Check the cable and the volume, and that the sound output is
the one you use ([Other sound outputs](#other-sound-outputs)). If the Pi
stops responding a few seconds after it starts, see
[If something goes wrong](#if-something-goes-wrong).

## 3. Find your way round

With a display and a knob:

| Do | To |
|---|---|
| Turn | Move through the items, or change a value. Every list goes round: one step back from its first item is its last |
| Click | Choose (go in) |
| Long press | Back |
| Double click | Back to the top |
| Turn while pressed | In a TG's menus, go to the same item of the next TG (an operator's: of the next operator). In Performance → Load, change bank |
| **The other knob:** turn, click | The volume; mute, and heard again |
| **The other knob:** long press | **Panic: every note off.** For a note that hangs, or a loop that will not stop |
| Turn while pressed, in a list | To the left: undo the last change made in the menus, wherever it was; to the right: make it again. The display says which it was |

The top menu starts with Tone, which has a menu per TG (its voice, volume,
pan, MIDI channel, note range, voice editing...), in groups of eight (TG1-8,
TG9-16, ...; groups of TGs not in use are passed over), then Effects,
Master Volume, Performance (whole sounds: load, save, delete), All TGs, MIDI, Venue EQ (for the
room you play in), Problems, Lock (the knobs do nothing until one is held for two seconds) and Record. One turn to the left of Tone is the last of
them. [The menus](configuring.md#the-menus) has every item.

A USB computer keyboard works the menus too, and plays notes:

| Key | Does |
|---|---|
| ↑ and ↓ | as the knob turned: move, or change a value |
| → or Enter, ← or Esc | choose (go in), go back |
| Home | the top menu |
| Page Up, Page Down | change program |
| Tab, Shift+Tab | the next TG, the one before |
| Keypad + and - | the master volume |
| Z row, Q row | notes, as the patch editor's keys: from C2 (MIDI 48), and an octave above. The rows over them have the black keys |
| Keypad * and / | the notes an octave up, down |

### Play with a game pad

Plug in an Xbox, PlayStation or Switch Pro pad by its lead ([which pads](configuring.md#game-controllers)). The display says "X plays a chord".

| Do | To |
|---|---|
| Hold X (PlayStation: Square) | hear a chord |
| LB, RB (L1, R1), then X | hear it with the sound before, the next |
| Left stick, while it sounds | bend the pitch; up: the mod wheel |
| LT (L2) | let it ring on (the sustain pedal) |
| D-pad, A, B | go through the menus, choose, go back |
| Start | stop every note |

Each button can play [other notes](configuring.md#game-controllers), or do something else.

### The menus on an HDMI screen

The dashboard has the menus too, and there the keys follow the screen. **F1 shows a page with
all of them.**

| Key | Does |
|---|---|
| ↑ and ↓ | move the highlight, always (every list ends with Back, and goes round) |
| → and ← | on a value, change it (Shift: by 1, Ctrl: 10 steps); on anything else, open it and go back (a question takes an Enter, and so does what acts at once) |
| Enter | on a value, open a field to type a number (`64`, `+5`, `*2`, `2.5k`), flip a switch, or open the list of a value with named steps (Channel, Poly/Mono); on anything else, open it |
| Home and End, Delete | on a value, its two ends, its default |
| Esc, Backspace | go back |
| Alt+↑ and Alt+↓ | the same item of the next TG or operator, or the one before |
| Ctrl+F | search: the items of the list shown, or on a voice the bank's voices, on a bank the banks, on a performance the bank's performances |
| Ctrl+Z, Ctrl+Y | undo the last change made through the menus (and show its item), make it again |
| F12 | give the keys to the screen's Lua console, if the layout has one, and take them back |
| F11 | a Lua console over the whole screen, and the dashboard again |
| Shift+Page Up, Shift+Page Down, Shift+End | page the screen's log back and forward, show its newest lines again |
| Ctrl+Page Up, Ctrl+Page Down | page the dashboard's list of TGs |

- **In a list to choose from,** typing narrows it to the names that hold the text, ↑ and ↓ move, Enter
  takes one, Esc closes it.
- **A name** (a voice's, a new performance's) is typed in place: ← and → move along it, Backspace and
  Delete delete, Enter saves (a new performance).
- The arrows, Backspace and Delete repeat while held. With Ctrl held, no key plays a note. With no
  log on the screen, Shift+Page Up and Down change program, as Page Up and Down do.

## 4. More sounds

- **Performances:** Performance → Load in the menus. Each one loads as you turn to
  it; press and turn for another bank. The card comes with a set of them
  (`Performance List.pdf` on it says what they are). To have one each time you
  switch on, load it and choose Performance → Save → **Use at start**.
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
  a web browser, and copy them to the card. Download
  `minidexed-editor.html` from the release and open it: see [The patch editor](patch_editor.md).

## 5. Keep what you just played

The card comes set to record all the time, in memory: the last 15 minutes are always
there (less on a Pi with little memory). When something good happened, open **Record** in
the menus and choose **Save**: it says how much there is (`Save 9:40?`), and a second press saves it. The sound, with its MIDI and the performance, goes to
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

The card is set up for the [wiring guide's pinout](wiring.md#pinout): a DAC and a
16x2 LCD on an I2C backpack at 0x27 (the board preset
`boards/luaminidexed.lua`, which `minidexed.lua` names). For the headphone
socket, HDMI alone or another display, change a setting or two on the card:

1. Put the card in your computer. It shows as a drive.
2. Open `minidexed.lua` in a text editor (Notepad, TextEdit). Lines starting
   with `--` are notes: every setting there is, with its default. To set one, add a line of your
   own at the end of the file, or take the two dashes before it away and change it. What the file
   sets counts over the board's.
3. The headphone socket: `sound.device = "pwm"`. HDMI alone: `sound.device = "hdmi"` (not on a Pi 5, which
   is silent then). Keep the quotes.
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
- **Notes stuck, or things gone strange:** a long press of the volume knob (or of a
  Back button) stops every note. From a keyboard, send All Sound Off (CC 120; often a "panic" button): All Notes Off leaves
  the notes that a pedal holds. Else switch off and on again.
- **A mistake in a file** (a setting, a performance, a script): MiniDexed
  leaves it out and carries on. A few seconds after it starts, the display
  says how many problems there were. **Problems**, near the end of
  the top menu, shows each one, and they are written to `minidexed.log` on
  the card for reading on a computer.
- **Asking for help?** Send, from the card, `minidexed.log` (Problems, then press, writes a fresh one), `minidexed.lua` without your passwords, and `minidexed-crash.log` and
  `WIRING-REPORT.txt` if they are there; and say which Pi, and what the start-up message said.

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

- [update a card](#updating-to-a-newer-release) without erasing it;
- use all of a card bigger than 8 GB (the image makes a 7.5 GB
  partition), or a card smaller than that. Format it as FAT32, with 32 KB
  clusters if you will record (the release's `README.txt` says how on each
  system), and copy the files in `sdcard/` onto it;
- set up a card your own way.

It also holds the patch editor ([`patch_editor/`](../patch_editor/), as does the
`-editor.zip`; to use it, `minidexed-editor.html` from the release is all you need). It and the image zip both hold the documentation (`docs/`),
example scripts ([`examples/`](../examples/)) and the source of every built-in Lua module
(`lua-modules/`).

### Updating to a newer release

Writing the new image erases the card. To keep what is yours, copy files to it instead, from the
new release's `MiniDexed-VERSION-files.zip`:

1. Copy your card to a folder on your computer first, in case.
2. Copy the `kernel*.img` files from the zip's `sdcard/` over the card's. That is the program.
3. Copy `lua/library/` and `boards/` too, unless you have changed files in them: the dashboard,
   the example scripts and the board presets are there.
4. Leave `minidexed.lua`, `performance.lua`, `performance/`, `sysex/` and `wpa_supplicant.conf`
   as they are: they are yours. A new setting has its default until you add it.

[What changed](changes.md) says what is new.

### What's on the card

| Path | What it is |
|---|---|
| `kernel*.img`, `config.txt`, `cmdline.txt`, boot files | The program and the Pi's boot files |
| `minidexed.lua` | The settings |
| `performance.lua` | The start-up performance |
| `performance/` | More performances, in banks (Soundplantage's), and their PDF list. Bank 127 has First Light, the one that a new card starts with |
| `boards/` | Presets for known boards (`luaminidexed.lua`: the card's own hardware) |
| `lua/library/` | The example scripts, which performances and settings can load (the HDMI dashboard among them) |
| `lua/scripts/`, `tuning/` | Yours: scripts loaded at every start; Scala files, for a [scale](playing_together.md) |
| `pictures/` | Pictures for the HDMI screen (the logo, for `screen.splash`) |
| `tools/` | `ini2lua.py` and `schema.json`, to convert an older card (below) |
| `getsysex.sh` | Fetches voice banks, on a computer |
| `firmware/`, `wpa_supplicant.conf` | Wi-Fi: the firmware, and your network (to fill in) |
| `sysex/voice/` | Yours: voice banks (`.syx`); none ship (`getsysex.sh` fetches some) |
| `sysex/library/` | Yours: collections of voices, with any names, in folders or zips |

And what MiniDexed writes there as you use it:

| Path | What it is |
|---|---|
| `recordings/` | [Recordings](configuring.md#recording) |
| `midi-learn.lua`, `venue-eq.lua`, `as-left.lua` | The knobs learnt; the venue EQ; the volume, and the settings changed in the menus |
| `checkpoints/`, `export/` | [Checkpoints](using_lua.md#performances-as-tables-and-checkpoints); performances exported for the patch editor |
| `minidexed.log`, `minidexed-crash.log` | The log after a start with problems; what was known of a [crash](configuring.md#after-a-crash) |
| `minidexed.last-good.lua` | The last settings that worked, used if a mistake in `minidexed.lua` stops it from being read |
| `WIRING-REPORT.txt`, `minidexed.before.lua` | What [the look at the wiring](wiring.md) found; the settings from before it changed them |
| `data/` | What the start itself remembers |

### Upgrading from an older MiniDexed

This version doesn't read the `.ini` files of older versions. Convert a copy
of the old card with:

```
python3 tools/ini2lua.py sd /path/to/old/card
```

This writes `minidexed.lua`, `performance.lua` and a `.lua` beside each
performance `.ini`. Copy them to the new card, and your voice banks, `sysex/voice/`, with them. The new card's `performance/`
has banks 001 to 004, 127 and 128 already: give yours other numbers, or take those away. Of two with one number, one is left out.

### Without a display

The log and a command console are on the Pi's serial port: put
`logdev=ttyS1` in `cmdline.txt` and connect a 3.3 V serial adapter to GPIO
14 and 15 at 115200 baud (type `help`). With the network on, the same
console is on telnet, once `network.telnet = true` is set: it is off as the card comes, as it has no password. See [Using Lua](using_lua.md#the-serial-console).
