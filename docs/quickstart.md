# Quick start

Connect your instrument, hear a sound and choose one you want to keep. You can do all three from the front panel.

- **Have a ready-made box with a card?** Start at [Plug in and play](#2-plug-in-and-play).
- **Setting up a Raspberry Pi?** Check [What you need](#what-you-need), then [write the SD card](#1-make-the-sd-card).
- **Want to try the sound first?** Use the [browser patch editor](patch_editor.md#starting) on your computer or phone.
- **Something went wrong?** Start with your symptom in the [troubleshooting guide](troubleshooting.md).

[Menu controls](#3-find-your-way-round) · [Find and save sounds](#4-more-sounds) · [Save a recording](#5-keep-what-you-just-played) · [MIDI learn](#6-use-your-knobs-midi-learn) · [Wi-Fi](#wi-fi) · [Update your card](#updating-to-a-newer-release) · [What's on the card](#whats-on-the-card)

## What you need

| Item | What to use |
|---|---|
| Raspberry Pi and power supply | Start with a Pi 4 if you are choosing a board. It is the most tested model. Use a power supply rated for your model. |
| microSD card | Use a card of 8 GB or more for the release image. Back it up first if it has files you want to keep. |
| A way to hear it | The release is set up for an I²S DAC, a small audio board such as a PCM5102A. Connect its output to powered speakers, an amp or mixer, or use a headphone output if your unit has one. A TV with speakers or a Pi's own headphone jack can work too. Check [Other sound outputs](#other-sound-outputs) before you boot with either. |
| A way to play | Use a USB MIDI keyboard, a USB computer keyboard or a [supported wired gamepad](#play-with-a-game-pad). |
| A way to see the menus (optional) | Use the unit's small display and menu knob, or connect a monitor or TV over HDMI. For a new hardware build, see the [pinout and board presets](wiring.md#pinout). |

See the [feature map](features.md) for other ways to play and connect.

## 1. Make the SD card

1. Download `MiniDexed-VERSION-image.zip` from [Releases](https://github.com/johnhw/LuaMiniDexed/releases).
   Unzip it on your computer to get the `.img` file.
2. Open [Raspberry Pi Imager](https://www.raspberrypi.com/software/). Choose your Pi
   model and select **Use custom** in the OS list. Open the `.img` file.
3. Select the microSD card as storage. Check its name and size before
   proceeding. Writing the image erases the selected drive. Skip any Raspberry
   Pi OS customisation.
4. Let Imager finish writing and verifying the card, then eject it. This can
   take several minutes. [Raspberry Pi Imager instructions](https://www.raspberrypi.com/documentation/computers/imager.html)

Using an unusual card size or updating an existing setup? See [The files zip](#the-files-zip).

## 2. Plug in and play

1. With the power disconnected, insert the card if it is separate. Plug
   your MIDI keyboard into a USB port on the Pi. On a TV setup you can
   use a computer keyboard or gamepad instead.
2. Turn down your amp, headphones output or powered speakers, then connect
   the audio lead. On a ready-made unit, use the builder's audio output.
   On a bare Pi with a DAC, connect to the DAC's output. If you're using the Pi's
   headphone jack or HDMI for sound, check [Other sound outputs](#other-sound-outputs).
3. Connect power. A small display shows a welcome or the sound's name when
   the instrument is ready. On an HDMI screen, the dashboard appears.
4. Play a few notes. On the release card, the starting sound **First Light**
   listens on any MIDI channel. Try the sustain pedal or mod wheel if you have one.

**If the sound is quiet**, turn up the volume knob slowly. With one knob,
press and hold it to go back, or double-click to reach the top menu.
Find **Master Volume**, press the knob to open it, then turn it up.
On an HDMI screen you can also use the computer keyboard's numpad **+**
and **−**. With MIDI activity and no sound, check the
[signal path in Troubleshooting](troubleshooting.md#the-pi-starts-but-i-hear-no-sound).

## 3. Find your way round

For your first session, all you need is **turn to browse, press to open,
hold to go back**. If the welcome message is showing, the first turn or
press of the menu knob dismisses it. Controls on a custom build can be
assigned differently.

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

At the top menu, **Performance** is where you load and save whole sounds.
**Tone** opens the individual parts. **Master Volume** changes the overall
level, and **Record** saves what you've played. The menu wraps round, so you
can turn either way to get there. [Full menu reference](configuring.md#the-menus)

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

1. Open **Performance → Load**. Turn the knob to try the sounds in the
   current bank (a group of sounds). Press and turn to browse another bank.
   On an HDMI keyboard use the **Performance → Bank** menu to pick a bank.
2. Play while you browse. Sounds load as you turn by default. If your unit
   is set to load on selection, press the knob to load the highlighted name.
3. To start with the sound you chose next time, go back to
   **Performance → Save → Use at start**, then confirm **Yes**. To keep a new
   version of an edited performance in the bank, use **Save → New** and give it
   a name. **Overwrite** updates the current file after you confirm.

A **performance** is a whole setup, with its sounds, parts and effects. A
**tone generator** (**TG**) is one part, such as the bass in a split or a
pad underneath a piano. An individual sound assigned to a TG is a **voice**.
When you want to change just one part, use its **Voice** menu under **Tone**.

| Next step | Where to go |
|---|---|
| Find presets that came with the release | The **Performance List** PDF lists the supplied sounds. Bank 127 contains **First Light**, the starting sound on a new card. |
| Use your own DX7 banks | Copy standard 32-voice `.syx` files into `sysex/voice/` as `000001_mybank.syx`, `000002_other.syx`, and so on. In the TG menu, choose **Bank** and **Voice**. |
| Browse a whole collection | Copy your `.syx` files, folders and ZIPs into `sysex/library/`. Use **Library** on a TG to audition voices and **Select** to keep a favourite. [Voice library](configuring.md#the-library) |
| Prepare a split, a set for a gig or a DAW arrangement | Follow the [performance workflows](performances.md). |
| Edit on a computer | Use the [patch editor](patch_editor.md) in your browser and transfer the result to the Pi. |

## 5. Keep what you just played

On a new release card, the recorder keeps up to the last 15 minutes in
memory. Open **Record → Save** and check the duration shown (for example,
**Save 9:40?**). Press again to confirm. Look in `recordings/` on the SD
card, or on the mounted USB drive, for the WAV and any MIDI and performance
files saved with it.

By default the instrument is silent while the files are written. Wait for
saving to finish before you play again or remove the drive. To record a whole
set or keep playing while you save, see [Recording](configuring.md#recording)
and [Recording in the background](configuring.md#recording-in-the-background).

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

Use the [troubleshooting guide](troubleshooting.md) for silence, hanging
notes, missing devices, save failures and boot problems. It also shows
how to find the logs if you need help.

## Going further

| If you want to | Start here |
|---|---|
| See what else the instrument can do | [Feature map](features.md) |
| Build a split or layer, or prepare for a gig | [Play and organise performances](performances.md) |
| Find the setup instructions for your hardware | [Wiring and hardware setup](wiring.md) |
| Look up an audio, MIDI, display or network setting | [Configuring](configuring.md) |
| Try an arpeggiator, looper or another included script | [Example scripts](../examples/scripts/README.md) |
| Write or change a script | [Using Lua](using_lua.md) and [Live coding](live_coding.md) |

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
`-editor.zip`; to use it, `minidexed-editor.html` from the release is all you need). Both release ZIPs include the documentation (`docs/`),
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


If you use a screen reader or have no front panel, you can browse the
current bank with `perf list`, hear a performance with `perf load N`, and
check its name and number with `perf`. For banks, saving and volume, see
[Use the console](performances.md#use-the-console-without-a-display).
