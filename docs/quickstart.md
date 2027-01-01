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
| A way to hear it | The release is set up for an I²S DAC, a small audio board such as a PCM5102A. Connect its output to powered speakers, an amp or mixer, or use a headphone output if your unit has one. A TV with speakers works too on a Pi 2, 3 or 4: with the screen on, as on the release card, it has the sound beside the DAC with nothing to set. A Pi 5 sends no sound over HDMI, and a Pi 1 or Zero needs a setting for it. For that, or for a Pi's own headphone jack, see [Other sound outputs](#other-sound-outputs) before you boot. |
| A way to play | Use a USB MIDI keyboard, a USB computer keyboard or a [supported wired gamepad](#play-with-a-game-pad). |
| A way to see the menus (optional) | Use the unit's small display and menu knob, or connect a monitor or TV over HDMI. For a new hardware build, see the [pinout and board presets](wiring.md#pinout). |

If you already have a different Pi, check the [audio options](#other-sound-outputs)
and [synth engine defaults](configuring.md#synth-engine) for your model.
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
4. Try a sound with the control you plugged in.

   | You have | Do this |
   |---|---|
   | A MIDI keyboard | Play a note. **First Light**, the starting sound on the release card, listens on any MIDI channel. |
   | A computer keyboard | Press **Z**. The Z row plays notes, with the Q row an octave higher. |
   | A gamepad | Hold **X** on an Xbox or Switch Pro pad, or **Square** on a PlayStation pad. You should hear a chord. |

**If the sound is quiet**, turn up the volume knob slowly: a new card starts
low, to be kind to your ears. If your box has only one knob, double-click it to
reach the top menu. Find **Master Volume**, press the knob to open it, then turn it up.
On an HDMI screen you can also use the computer keyboard's numpad **+**
and **−**. With MIDI activity and no sound, check the
[signal path in Troubleshooting](troubleshooting.md#the-pi-starts-but-i-hear-no-sound).

## 3. Find your way round

For your first session, all you need is **turn to browse, press to open,
hold to go back** (or choose **Back**, the last row of every list). If the welcome message is showing, the first turn or
press of the menu knob dismisses it. Controls on a custom build can be
assigned differently.

| Do | To |
|---|---|
| Turn | Move through the items, or change a value. Every list goes round: one step back from its first item is its end |
| Click | Choose (go in). On a value: done, back to the list |
| Long press | Back, as the **Back** row that ends every list but the top one |
| Double click | Back to the top |
| Turn while pressed | In a TG's menus, go to the same item of the next TG (an operator's: of the next operator). In Performance → Load, change bank |
| **Volume knob:** turn or click | Turn to set the overall level. Click to mute or unmute. Turning up also unmutes. |
| **Volume knob:** hold | Panic. Stop a stuck note, a loop or an arpeggio. **Panic** in the main menu does the same, on a box with no such knob too |
| Turn while pressed, in a list | To the left: undo the last change made in the menus, wherever it was; to the right: make it again. The display says which it was. **Undo** in the main menu undoes too |

At the top menu, **Performance** is where you load and save whole sounds.
**Tone** opens the individual parts. **Master Volume** changes the overall
level, and **Record** saves what you've played. **Record** is near the end: turn
left from **Performance** to get there sooner. [Full menu reference](configuring.md#the-menus)

A USB computer keyboard works the menus too, and plays notes:

| Key | Does |
|---|---|
| ↑ and ↓ | Move through the items, or change a value, as turning the knob does. |
| → or Enter | Open the highlighted item. |
| ← or Esc | Go back. |
| Home | Go to the top menu. |
| Page Up, Page Down | Change program. |
| Tab, Shift+Tab | Go to the next TG, or the one before. |
| Keypad + and - | Change the master volume. |
| Ctrl+C | Panic: stop every note. |
| Z row, Q row | Play notes, as the patch editor's keys do: from C2 (MIDI 48), and an octave above. The rows over them have the black keys. |
| Keypad * and / | Play an octave higher or lower. |

### Play with a game pad

Plug in an Xbox, PlayStation or Switch Pro pad by its lead ([which pads](configuring.md#game-controllers)). The display says "X plays a chord".

| Do | To |
|---|---|
| Hold X (PlayStation: Square) | Hear a chord. |
| LB or RB (L1, R1), then X | Load the performance before or after, and hear the chord with it. |
| Left stick, while it sounds | Left and right bend the pitch. Up is the mod wheel. |
| LT (L2) | Let the chord ring on, as a sustain pedal does. |
| D-pad | Move through the menus and change values. |
| A (Cross) | Open or choose the highlighted item. |
| B (Circle) | Go back. |
| Start | Stop every note. |

These are the default bindings. To change what a button plays or to use
a different pad, see [Game controller settings](configuring.md#game-controllers).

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
| Ctrl+F | search all the menus, by any words of an item's name or its menu's (`reverb level`), and the settings that only `minidexed.lua` has; Enter goes to what is chosen, and changes nothing. On a voice: the bank's voices; on a bank: the banks; on a performance: the bank's performances |
| Ctrl+Z, Ctrl+Y | undo the last change made through the menus (and show its item), make it again |
| Ctrl+C | panic: every note off, whatever the screen shows |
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

**For a quick tour,** load bank 126, **Showcase**. Its performances play by themselves until
you strike a key, and the display says what to try. [What each shows](../examples/performances/README.md)

1. Open **Performance → Load**. Turn the knob to try the sounds in the
   current bank (a group of sounds). Press and turn to browse another bank.
   On an HDMI keyboard use the **Performance → Bank** menu to pick a bank.
2. Play while you browse. Sounds load as you turn by default. If your unit
   is set to load on selection, press the knob to load the highlighted name.
   Otherwise a press says **Loaded: play**; if you have changed the sound, it asks whether to load it again.
3. To start with the sound you chose next time, go back to
   **Performance → Save → Use at start**, then confirm **Yes**. To keep a new
   version of an edited performance in the bank, use **Save → New** and give it
   a name: it offers that of TG 1's voice. The display says where it went, `Saved 001:123`: bank 1, number 123.
   **Overwrite** updates the current file after you confirm.
   A sound that is saved is not yet the one the Pi starts with: **Use at start** says which that is (`Now: ...`).
4. To put one sound of your own on every part, or build a split from nothing, begin with **INIT-Multitim.** (eight parts, each on
   a channel of its own) or **pure DX7**, numbers 1 and 3 of bank 128, `Laboratory`. The other performances have parts, channels and effects of their own.

A **performance** is a whole setup, with its sounds, parts and effects. A
**tone generator** (**TG**) is one part, such as the bass in a split or a
pad underneath a piano. An individual sound assigned to a TG is a **voice**.
When you want to change just one part, use its **Voice** menu under **Tone**.

| Next step | Where to go |
|---|---|
| Find presets that came with the release | The **Performance List** PDF lists the supplied sounds. Bank 127 contains **First Light**, the starting sound on a new card. |
| Change a whole sound quickly | Open **Performance → Macros** and turn up **Brighter**, **Longer**, **Reverb**, **Echo** or **Darker**. At 0 the sound is as it was. Some performances have macros of their own in their place. [Macros](configuring.md#modulation) |
| Play another kind of synth | In a TG's menu, turn **Synth** from **DX7** to **Sampler**, **Analogue**, **Electric Piano**, **Drums** or [one of the others](features.md#the-synths). Then choose its **Bank** and **Voice**. |
| Hear a beat | Set a TG's **Synth** to **Drums** and its **Channel** to **1**, then **Performance → Scripts → euclid** to **On**. Press **Play** in **Euclid**, at the end of the main menu. [Drums](../src/cores/drums/README.md) |
| Play your own samples | Copy WAV files to `samples/` and SoundFonts to `soundfonts/` on the card, and restart. Choose the **Sampler** as the TG's **Synth**. [Sampler](../src/cores/sampler/README.md) |
| Use sounds from a USB drive | Plug in a drive that has a sound pack on it. Its performance banks come after the card's own, from number 129. [Packs and USB drives](performances.md#share-sounds-packs-and-usb-drives) |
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

The recorder's memory is lost at power off, so save before that. By default the instrument is silent while the files are written. Wait for
saving to finish before you play again or remove the drive. To record a whole
set or keep playing while you save, see [Recording](configuring.md#recording)
and [Recording in the background](configuring.md#recording-in-the-background).

## 6. Use your knobs (MIDI learn)

Your keyboard's mod wheel and sustain pedal already have assignments.
Use MIDI Learn to give an extra knob or fader a job. For example, you can
make a knob change the cutoff of TG 1 while you play.

1. Open **MIDI → Learn → Learn Mode** and turn it **On**.
2. Open **Tone**. If you see groups of parts, open **TG1-8**.
   Then open **TG1 → Cutoff** and turn the MIDI knob you want to use a good way.
   The display names the assignment.
3. Turn **Learn Mode** back **Off**. Play a note and turn the controller
   knob to check that it moves the cutoff.

To assign several knobs, open each target value and move its knob before
you close Learn Mode.

**MIDI → Learn → Learnt CCs** lists the saved assignments. Select one there to
forget it, or to say that it is an encoder and not a knob. On a writable card, mappings are kept between power cycles.
Learn Mode turns itself off after two minutes in which nothing was learnt.
If a knob jumps to its physical value when moved, turn on **MIDI → Learn → Knob Pickup** (a new card has it on).
The knob then waits until it reaches the value, and the display says so: `50, knob 78`.
[MIDI learn, pickup and endless encoders](configuring.md#midi)

## Wi-Fi

You can play without a network. Set up Wi-Fi when you want network
MIDI, file transfer or live coding. The release card enables networking
and waits for you to fill in the Wi-Fi details.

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

Try `MiniDexed.local` or use the address shown on the dashboard.
A Mac, iPad or PC with rtpMIDI can connect for network MIDI. For file
transfer, set `network.ftp = true` and choose your own
`network.ftp_password`. Use FTP on a trusted local network.
[Network and service settings](configuring.md#network)

## Other sound outputs

The release card uses an I²S DAC and a 16×2 LCD at address `0x27`, set
by `board = "luaminidexed"`. If you have a known ready-made board, change
`board` to its [preset name](configuring.md#board-presets) to apply the
audio, display and control settings together.

Most settings are in the file only (oversampling, the engine's type, the inputs): [settings.md](settings.md) lists
them all. What the menus can change is in [the menus](configuring.md#the-menus).

To change a single option, put the card in a computer and open
`minidexed.lua` in a plain text editor. Add the line you need at the end,
then save, eject the card and restart the Pi.

| What you use | What to add |
|---|---|
| A Pi with a built-in headphone jack | `sound.device = "pwm"`. If it is silent, try the other socket: the DAC board has one of its own |
| A TV or monitor for audio on a supported Pi | Nothing, with the screen on (`sound.also_hdmi`). With the screen off, or on a Pi 1 or Zero: `sound.device = "hdmi"`, and the sound goes to the TV alone. A Pi 5 has no sound over HDMI here: it needs another output. |
| A small I²C OLED | `display.type = "ssd1306"` |
| An SPI colour display | `display.type = "st7789"` and the matching SPI pins. [Display setup](configuring.md#displays) |
| A character LCD at a different address | For example, `hd44780.i2c_address = 0x3F`. Use the address of your own board. |
| A parallel character LCD | `hd44780.i2c_address = false` and the matching GPIO settings. [Display setup](configuring.md#displays) |
| No small display | `display.type = "none"`. This leaves the HDMI dashboard available. |

If an edit causes a syntax error, LuaMiniDexed can start using the last
good settings. Check **Problems** to see which file failed.
[Edit the settings file](configuring.md#the-settings-file)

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

The files ZIP and the editor ZIP include `minidexed-editor.html` in
`patch_editor/`. See [Starting the patch editor](patch_editor.md#starting).
Both the image and files ZIPs include the guides in `docs/`, example
scripts in `examples/` and the Lua module sources in `lua-modules/`.

### Updating to a newer release

Writing the new image erases the card. To keep what is yours, copy files to it instead, from the
new release's `MiniDexed-VERSION-files.zip`:

1. Back up the whole card to a folder on your computer. Read the
   new release's README for any extra update steps.
2. Copy `kernel*.img` from the new ZIP's `sdcard/` folder to the card.
3. Update the bundled scripts and presets from `lua/library/` and
   `boards/`, and the showcase, `performance/126_Showcase/`. Keep copies of anything you customised in those folders.
4. Keep your settings, performances, voices, recordings, scripts and Wi-Fi
   file. Boot the new version and check that the usual startup sound,
   controls and output still work.
5. Look in **Performance → Scripts**: one that says *At start* is loaded from
   `lua/scripts/` at every start. If it is an old copy of an example, delete it
   there and set the script to *On* or *Always*, for the newer one in `lua/library/`.

[What changed](changes.md) says what is new.

### What's on the card

| Path | What it is |
|---|---|
| `kernel*.img`, `config.txt`, `cmdline.txt`, boot files | The program and the Pi's boot files |
| `minidexed.lua` | The settings |
| `performance.lua` | The start-up performance |
| `performance/` | More performances, in banks (Soundplantage's). Their PDF list is at the top of the card. Bank 127 has First Light, the one that a new card starts with, and bank 126 the [showcase](../examples/performances/README.md) |
| `boards/` | Presets for known boards (`luaminidexed.lua`: the card's own hardware) |
| `lua/library/` | The example scripts, which performances and settings can load (the HDMI dashboard among them) |
| `lua/scripts/`, `tuning/` | Yours: scripts loaded at every start; Scala files, for a [scale](playing_together.md) |
| `pictures/` | Pictures for the HDMI screen (the logo, for `screen.splash`) |
| `tools/` | `ini2lua.py` and `schema.json`, to convert an older card (below) |
| `getsysex.sh` | Fetches voice banks, on a computer |
| `firmware/`, `wpa_supplicant.conf` | Wi-Fi: the firmware, and your network (to fill in) |
| `sysex/voice/` | Yours: voice banks (`.syx`); none ship (`getsysex.sh` fetches some) |
| `sysex/library/` | Yours: collections of voices, with any names, in folders or zips |

Folders that you can add, for sounds and files of your own:

| Path | What goes there |
|---|---|
| `samples/` | WAV files, for the sampler, the pad and the granular synth |
| `soundfonts/` | SoundFonts (`.sf2`) and SFZ files with their WAV files, for the sampler |
| `controllers/` | [Controller files](configuring.md#controller-files): what is on a keyboard |
| `fonts/` | [Large fonts](hdmi_stage.md#import-a-thedraw-font) for the HDMI screen |

And what MiniDexed writes there as you use it:

| Path | What it is |
|---|---|
| `recordings/` | [Recordings](configuring.md#recording) |
| `midi-learn.lua`, `venue-eq.lua`, `as-left.lua` | The knobs learnt; the venue EQ; the volume, and the settings changed in the menus |
| `checkpoints/`, `export/` | [Checkpoints](using_lua.md#performances-as-tables-and-checkpoints); performances exported for the patch editor |
| `minidexed.log`, `minidexed-crash.log` | The log after a start with problems; what was known of a [crash](configuring.md#after-a-crash) |
| `minidexed.last-good.lua`, `board.last-good.lua` | The last settings that worked, used if a mistake in `minidexed.lua` stops it from being read; the board's, used if its file in `boards/` has gone |
| `WIRING-REPORT.txt`, `minidexed.before.lua` | What [the look at the wiring](wiring.md) found; the settings from before it changed them |
| `voices/` | Your own voices of the synths other than the DX7 |
| `setlist.lua`, `scripts/` | The set list; the settings of scripts that belong to the box and not to a performance |
| `data/` | What the start itself remembers |

### Upgrading from an older MiniDexed

The original MiniDexed keeps its settings and performances in INI files.
LuaMiniDexed reads the converted Lua files. Back up the old card and
run the converter on the copy.

```
python3 tools/ini2lua.py sd /path/to/old/card
```

The converter writes `minidexed.lua`, `performance.lua` and a `.lua`
beside each performance `.ini`. Read the conversion report, then copy
the converted files and your `sysex/voice/` folder to a new card. If you
have a voice library under `sysex/library/`, copy that too. If a bank number
conflicts with one supplied on the new card, give one of the banks a different
number before booting.

Try a few familiar performances. In particular, check left and right
balance and effects sends, which can sound different after migration.
Save any new balance to the converted performance.

### Upgrading from lua-1.6 or before

If there are `.lua` files straight in the card's `lua` folder (or in `lua/menu`) that you never edited, delete them before you
update. They are old copies of the kernel's own modules, and the new kernel would use them in place of its own. Keep
`startup.lua`, the folders `scripts` and `library`, and a module that you did edit. The log warns if one is used.

### Without a display

You can play over MIDI with no display. To browse sounds, adjust volume
or read the instrument's messages, connect a computer to the
[serial or telnet console](using_lua.md#the-serial-console). It works as a
text terminal, including with a screen reader. For telnet, put `network.telnet = true` in `minidexed.lua` first: it is off as it comes, and has no
password. For program changes from a keyboard to pick performances and not voices, also `performance.select_channel = "omni"` (or a channel).

Try `perf list` to browse the current bank, `perf load N` to play one
of its performances, and `perf` to confirm its name and number.
[Console commands for playing and saving](performances.md#use-the-console-without-a-display)
