# LuaMiniDexed

![luaminidexed](docs/images/Mercury_LuaMiniDexed.png)

**Turn a Raspberry Pi into a DX7-style FM synthesizer: dozens of emulated DX7s at once, layered, with modern effects and powerful modulation and control.**

With just a RPi (ideally a RPi4) and the LuaMiniDexed SD card image, you can plug in a MIDI keyboard and start playing a powerful FM synthesizer. (FM is the sound of the Yamaha DX7 of 1983: glassy electric pianos, bells, punchy basses, and much that sounds like nothing else.) There is no operating system and the device acts like a hardware instrument: near instant boot, constant low-latency playback without glitches. If you wish to tinker, everything but the sound engine is an editable Lua script on the card: the menus, the controls, the MIDI handling and the settings can all be changed, even during playback.

**LuaMiniDexed** is a fork of [MiniDexed](https://github.com/probonopd/MiniDexed) ([what differs](#coming-from-minidexed)).

> **AI disclosure: this Lua fork was primarily authored by Claude Opus 5.5 / 5.6.**

**[Get started](#get-started)** · **[Try the patch editor in your browser](https://johnhw.github.io/patch_editor/index.html)** · **[Documentation](#documentation)** · **[Downloads](../../releases)**

## What it does

| Feature | What you get |
|---|---|
| **DX7 sound** | Plays DX7 voices and `.syx` banks exactly as the DX7 would. |
| **Many at once** | 16 independent DX7s at once ("tone generators", or TGs) on a Pi 4 as the card comes, 32 or more by a setting, to layer, split or play on separate MIDI channels. |
| **Beyond the DX7** | The TX81Z's waves, CZ-style morphing waves, noise, more algorithms, DX7II features |
| **Filters and effects** | Filter and saturation on each TG. Overdrive, phaser or flanger, two reverbs, delay, chorus, EQ, stereo width, compressors |
| **Modulation** | LFOs, envelopes, velocity, pedals and any controller, to nearly any parameter |
| **Tuning** | Microtuning from Scala files, for each TG if you like; unison |
| **Performances** | Save every TG's sound, mix and effects, and recall them from the menus or by MIDI. The Soundplantage performances are included |
| **MIDI** | USB, DIN and network. MIDI learn, MIDI clock, thru |
| **Ways to control it** | Knobs and buttons, a small LCD or OLED, a PC keyboard, game pads (which play notes too, once set up), OSC from a tablet |
| **HDMI screen** | A dashboard of everything on a TV or monitor |
| **Patch editor** | Edit whole performances in your browser, with the same sound as the Pi: one HTML file, no installation |
| **Recording** | To WAV and MIDI, on the card or a USB drive |
| **Sound output** | An I2S DAC, the headphone jack or HDMI. Optional oversampling. |
| **Network** | Wi-Fi or Ethernet, all optional: MIDI, OSC, and files over FTP |
| **Scripting** | Arpeggiators, chords, loopers and your own ideas, in Lua; live coding |
| **Built for the stage** | A script that fails is stopped and the notes go on; settings that will not run give way to the last that did |

Each is described [further down](#features-in-detail).

## What it looks like

**On an HDMI monitor or TV:** the dashboard, here on a Pi 4 playing the Soundplantage performance *Piano + Pad*, four times oversampled, with a loop being recorded. A screen is optional.

![The dashboard on the HDMI screen: audio, MIDI and OSC activity, the recorder, the configuration, the TGs playing, the menus, a Lua console, the notes on an 88-key strip and the system log](docs/images/dashboard.png)

**In a browser:** the patch editor, a single file to open: no installation, no server, no Pi. [Try it online](https://johnhw.github.io/patch_editor/index.html) first if you like: it plays the Pi's own sound engine, so you can hear the synth before you build one.

![The patch editor: TG 1 of a performance, with its voice, operators and envelopes](docs/images/patch_editor.png)

**In Lua:** a whole arpeggiator. Hold a chord, and its notes play one at a time, in time with the music.

```lua
local hooks = require "hooks"
local midi = require "midi"
local tempo = require "tempo"

local held = {}                 -- the keys that are down
local note = 0

hooks.on("midi.note_on", function(channel, key)
  held[key] = true
  return true                   -- don't play the chord itself
end)

hooks.on("midi.note_off", function(channel, key)
  held[key] = nil
end)

tempo.every(1/4, function()     -- on every sixteenth note
  if next(held) == nil then return end
  repeat note = (note + 1) % 128 until held[note]
  midi.note_on(1, note, 100)
  midi.note_off(1, note, tempo.ms(1/8))
end)
```

Save it in `lua/scripts/` on the card and it runs from the next start, or send it over MIDI or the network to run at once. [More to try](examples/scripts/).

## What you need

- **A Raspberry Pi, ideally a Pi 4** (16 TGs as the card comes, 32 and more by a setting). A Pi 400 or 5 is as good, a Pi 2, 3 or Zero 2 plays 8, and a Pi 1 or Zero plays one. Testing has focused on the Pi 4, so other models may have issues.
- **A microSD card** of 8 GB or more, and the Pi's power supply.
- **Something to listen through.** Best is a [DAC board](https://github.com/probonopd/MiniDexed/wiki/Hardware#i2s-dac) (PCM5102A or PCM5122), which the card is set up for. The headphone jack is good on a Pi 4 and noisy on older ones (the Pi 5, 400 and Zero have none); HDMI works too, directly or through an [audio extractor](https://github.com/probonopd/MiniDexed/wiki/Hardware#hdmi-to-audio), but not on a Pi 5, which therefore needs a DAC.
- **A USB MIDI keyboard.** A computer keyboard plays notes too.
- **Optional:** a 16x2 LCD and two rotary encoders ([how to wire them](#pinout)), or a monitor.

## Get started

1. Download `MiniDexed-VERSION-image.zip` from [Releases](../../releases) and unzip it.
2. Write the `.img` file to the card with [Raspberry Pi Imager](https://www.raspberrypi.com/software/) (**Use custom**) or balenaEtcher.
3. Put the card in the Pi, connect the keyboard and the DAC, and switch it on.
4. Play. A new card starts quiet: turn it up with the volume knob, with Master Volume in the menus, or on your amplifier. From then on it starts as you left it.

No DAC, or no display to turn it up with? Put the card in your computer, open `minidexed.lua` in a plain text editor, and add lines at its end:

```lua
sound.device = "pwm"         -- the headphone jack; "hdmi" for a monitor's or a TV's speakers
sound.master_volume = 64     -- as a new card starts, 0 to 127; it comes as 27
```

### Built your own hardware? Let it check itself

**Recommended for every new build** with a display, knobs, buttons, LEDs, a DAC or a MIDI socket. It finds wrong wires, says which ones, and corrects what it can.

1. Put the card in your computer and open `minidexed.lua` in a plain text editor, such as Notepad.
2. Add **one** of these lines at the very end, and save:

   ```lua
   debug.walkthrough = true   -- tries each part with you, step by step (start with this one)
   debug.pinsafe = true       -- only looks at the wiring, and writes a report
   ```
3. Put the card back and switch the Pi on. Follow what the monitor or the small display says: turn this, press that, is this LED lit? Three answers are all you need: **Y** yes, **N** try again, **D** switch it off for now.
4. At the end, let it keep what it found. The next start is then a normal one.

- **Nothing to read it on?** The Pi's green LED shows that it is alive: a slow blink means that it waits for you, two quick blinks that all is well, and counted long blinks that so many things are wrong. Then switch off, and read `WIRING-REPORT.txt` on the card.
- **Only an LCD?** That is enough. Have the [guide for a small display](docs/lcd_guide.md) beside you, on a phone or printed: it explains each of the few words that the LCD has room for.
- You can switch off at any time: nothing breaks. [Wiring](docs/wiring.md) has the rest.

The **[Quick start](docs/quickstart.md)** has all this step by step, with the menus, other hardware, adding voices, and what to do if there is no sound.

## Documentation

| To | Read |
|---|---|
| set it up and play | [Quick start](docs/quickstart.md) |
| change settings, controls, performances and voices | [Configuring](docs/configuring.md), and [every setting](docs/settings.md) |
| find out why a knob, a display or the sound does not work | [Wiring](docs/wiring.md), and the [guide for a small display](docs/lcd_guide.md) |
| make sounds in a browser | [The patch editor](docs/patch_editor.md) |
| use the scripts that come with it | [The example scripts](examples/scripts/README.md): an arpeggiator, chords, a looper, a set list... |
| write scripts | [Using Lua](docs/using_lua.md), and the [Lua API at a glance](docs/lua_api.md) |
| play one box together, or let loops and drones run | [Playing together](docs/playing_together.md) |
| change scripts while you play | [Live coding](docs/live_coding.md) |
| see what is new | [What changed](docs/changes.md) |
| build or develop it | [Development notes](notes/README.md) |

These pages are the newest source's, and may be ahead of the last release. Each release has its own copy, in `docs/` in its zip.

## Pinout

All devices on Raspberry Pi GPIOs are **optional**. This map shows one full setup: an I2S DAC, serial MIDI in and out, two rotary encoders, and a display on I2C or SPI. The encoders' pins are clear of every display's, so the same wiring takes any of them. The pins marked free are for LEDs and buttons.

![The GPIO header: a DAC on I2S, MIDI on the UART, two encoders, I2C, SPI, and the free pins](docs/images/gpio-pinmap.svg)
<!-- docs/images/gpio-pinmap.svg is drawn by tools/gpio-pinmap.py, from the pins of hwconfig/luaminidexed.lua -->

The settings for this wiring are the board preset [`hwconfig/luaminidexed.lua`](hwconfig/luaminidexed.lua) (`boards/luaminidexed.lua` on the card): a DAC on I2S, the I2C LCD, and the two encoders, the menus' on GPIO 5, 6 and 13 and the volume's on 12, 16 and 26. The release's card has them already, by the line `board = "luaminidexed"` in `minidexed.lua`. Without them (a card of your own), the menu encoder's default pins are GPIO 10, 9 and 11, as upstream MiniDexed has them. Those are SPI's pins, so they can stay there only without an SPI display.

The other displays, and the free pins, for example:

```lua
-- display.type = "ssd1306"                                    -- an OLED on I2C
-- display.type = "st7789"; st7789.data = 9; st7789.reset = 25 -- on SPI 0
fault_led.pin = 23
midi_led.pin = 24
controls.buttons = { { pin = 27, click = "panic" } }
```

An I2C backpack made for 5 V pulls SDA and SCL up to 5 V. Power it from 3.3 V, or remove its pull-ups, so the Pi's pins only ever see 3.3 V. If something does not work, MiniDexed can find the wiring fault itself: [Wiring](docs/wiring.md). [Configuring](docs/configuring.md) has every pin setting, the actions, and the board presets for ready-made boards. The original MiniDexed [wiki](https://github.com/probonopd/MiniDexed/wiki) has more wiring details.

## Features in detail

### Sound

- **Tone generators:** each has its own voice, channel, key and velocity range, filter, compressor and polyphony (a pad 32 notes, a bass 4). A Pi 4 or 5 starts with 32 TGs of 32 notes (the release's card: 16 on a Pi 4, made at twice the sample rate, for less aliasing), a Pi 2 or 3 with 8 of 16; these are settings, not limits. More than 16 is for layering, as MIDI has 16 channels. 64 TGs get 24 notes each, and are less tested. [TG presets](docs/configuring.md#tg-presets) pick the TGs and the sample rate by one name.
- **Oversampling:** the TGs can run at 2 to 32 times the sample rate and be filtered back down, which takes away the aliasing of bright, high notes ([Configuring](docs/configuring.md#oversampling)).
- **Filters:** the classic lowpass, a state-variable filter (lowpass, bandpass, highpass or notch) and a ladder (1 to 4 poles). The two new ones have a drive, and self-oscillate at the top of the resonance.
- **Overdrive:** up to 60 dB of gain into a warm saturation for each TG, before its volume and filter, with the level made up again.
- **Effects:** an overdrive and a phaser or flanger, a plate and a Dattorro reverb (long tails, freeze), a feedback delay, chorus, a five-band EQ, stereo width and position, and a compressor on the whole mix. Parameters are in ms, Hz and dB. Each performance can have its own, and they can be reordered.
- **Expression:** velocity layers and splits, hard or [cross-faded](docs/configuring.md#soft-layers), response curves for velocity and each controller, poly aftertouch for each note, a delay for each TG, and [MPE](examples/scripts/mpe.lua) from a script.
- **Microtuning** from Scala files (`.scl`, `.kbm`), one for all or one for each TG, and unison from a TG's menu.

### Beyond the DX7

A voice that uses none of these sounds exactly as it does on the original engine, bit for bit. See [Configuring](docs/configuring.md#beyond-the-dx7).

- **Waves:** each operator can play more than a sine.
  - `W1`-`W8`, the TX81Z's eight: hollower, buzzier, more nasal, and much brighter as modulators.
  - `even`, `odd`, `rich`: the sine with some 2nd or 3rd harmonic, by an amount you can play with velocity or the mod wheel.
  - `all`, `odds`, `evens`, `res`: saw-like, square-like, or with a resonant peak.
  - `czsaw`, `czsquare`, `czpulse`, `czdouble`: the sine turning into another shape, in the spirit of the CZ-101.
  - `pdsaw`, `pdsquare`, `pdpulse`, `pddouble`, `pdsawpulse`, `wsodd`, `wseven`, `wstilt`, `wtscan`: the same in eight steps, by phase distortion and waveshaping, so that the high harmonics open last.
  - `noise`: from a breathy whistle to a hiss, for wind, hats and cymbals.
- **From the TX81Z:** its frequency ratios, fixed frequencies and EG shift.
- **From the DX7II and TX802:** key curves, the pitch envelope's range and velocity switch, random pitch.
- **[Algorithms of your own](docs/using_lua.md#algorithms-of-your-own)** (33 to 128): any arrangement of the operators, with feedback loops through several of them.
- These extras are saved with a performance, and beside a `.syx` bank, which stays an ordinary DX7 bank. The mki and opl engines play `W1`-`W8`, and the other waves as a sine.

### Playing and controlling

- **Modulation matrix:** LFOs (in Hz or in beats), envelopes, controllers, eight named macros and other TGs' loudness to any TG setting, operator level, wave amount or effect parameter, in every performance.
- **MIDI:** [one map](docs/configuring.md#midi) says what each CC does. MIDI learn works on any value in the menus, with endless encoders and pick-up. Up to 32 thru routes.
- **Tempo:** its own or an incoming MIDI clock's, with swing. LFOs and scripts follow it, and it can be sent out.
- **Controls:** several encoders, GPIO buttons, MIDI buttons and a PC keyboard, each mapped to any action. [Game controllers](docs/configuring.md#game-controllers) (wired Xbox, PS3, PS4, Switch Pro and generic pads) work the menus, play notes and modulate.
- **Undo** for what you change in the menus: press and turn the menu knob in a list.
- **Displays:** HD44780, SSD1306 and ST7789. [Board presets](docs/configuring.md) set up a ready-made board, such as the Pirate Audio.
- **The [HDMI screen](docs/configuring.md#hdmi-screen):** the menus with search, a Lua console, the system log and colour themes. The layout is a script you can rearrange. The sound goes to the monitor as well as the DAC.
- **OSC:** notes, and any parameter by name (`/tg/1/cutoff`), from TouchOSC or Open Stage Control.

### The patch editor

It edits whole performances: every TG's voice, envelopes and settings, and the effects. It plays them from the PC keyboard, a MIDI keyboard or a MIDI file.

**To use it, download `minidexed-editor.html` from [Releases](../../releases)** (from lua-1.7 on) and open it in Chrome or Edge. That one file is the whole editor, sound engine included; it needs no installation, no server and no network. The [live page](docs/patch_editor.md#the-live-page), which changes the Pi's sound as it plays, is `minidexed-live.html`: keep the two in one folder.

- Every change can be undone, and any value dragged or typed.
- It reads and writes DX7 `.syx` files and MiniDexed's performances.
- It has a library: whole collections of `.syx` files and zips, searched by name and heard as you step through.
- It sends a performance to the Pi over MIDI, and gets the Pi's back.
- It has a choice of themes, and layouts for a wide screen and for a phone.

It is also [online](https://johnhw.github.io/patch_editor/index.html), where it may be older than the newest release. From this repository, `python3 tools/editor-single.py` makes the file (in `patch_editor/out/`), and `python3 patch_editor/serve.py` runs the editor as a site. Its [help](docs/patch_editor.md) is also its Help tab, and the [file format](docs/editor_format.md) is documented. Any DX7 editor that speaks SysEx, such as Dexed, works with the Pi too.

### Recording

- **[Record](docs/configuring.md#recording)** from a start to a stop, or keep the last minutes and save them when something good happens. It saves as 32-bit float or 16-bit WAV. As it comes, it records to memory, and the sound stops while it saves, about 2 seconds a minute; [saving in the background](docs/configuring.md#recording) writes to the card or a USB drive as you play, with no stop and as long as there is room.
- **Beside each WAV:** a MIDI file of what came in and what each TG played, and the performance as it was. It can also record the TGs without the effects.
- **[A MIDI file player](docs/using_lua.md#playing-a-midi-file)** plays a recording again, through the same sound or a new one.

### Lua

- **Settings and performances** are plain Lua tables. Most settings change while it runs; the others say they need a restart.
- **[Your own scripts](docs/using_lua.md)** load from the card, over MIDI SysEx or over FTP. They can filter or make notes, add menus, actions and response curves, and change performances. Unloading one removes everything it added, and a performance can name the scripts it needs.
- **[Ready to use](examples/scripts/):** transposition, chords, an arpeggiator, voice morphing, mix scenes, a set list, chance, a looper with four tracks and more.
- **[Live coding](docs/live_coding.md):** save a file and it runs at once, on the next bar line if you like. If it fails, the last one comes back.
- **The built-in modules** can be replaced too: a copy on the card is used in place of the one in the kernel.
- **Your own hardware:** scripts can drive GPIO, I2C and SPI devices.

### Reliability and network

- **It keeps playing.** Scripts are isolated and watched, and the CPU guard plays fewer notes before the sound can break up. A panic or System Reset restores normality. After several failed boots it starts in a safe mode. For the stage, the SD card can be locked, so that a power cut cannot damage it, and all that a performance does not need turned off, down to a box that only turns MIDI into sound ([Read-only, iron and lockdown](docs/configuring.md#read-only-iron-and-lockdown)).
- **It says what is wrong:** a setting, performance or script that could not be used is shown on the display, in a Problems menu and in a log on the card.
- **Checkpoints** keep the whole state in a slot, to go back to.
- **Network,** on once your Wi-Fi's name and key are on the card: RTP-MIDI (AppleMIDI), MIDI over UDP, OSC, FTP, mDNS, a telnet console and syslog, each with its own switch.

## Coming from MiniDexed

Your `.syx` banks work as they are, and whole collections, zips too, go in `sysex/library`, to browse and search. What differs:

- **The settings and performances are Lua files.** [`tools/ini2lua.py`](tools/ini2lua.py) converts your card's `.ini` files, including performances converted from the DX1, DX5, TX816, DX7II and TX802 ([MDX_Vault](https://github.com/BobanSpasic/MDX_Vault)).
- **Pan is the right way round:** 0 is left. The original has the sides swapped, so a performance balanced by ear comes out mirrored.
- **Effects are louder:** turn a performance's sends down if it is too wet.
- **The reverb's tail moves:** its modulation never worked before.
- **Not carried over:** the original's `updater.py`; use [`tools/deploy.py`](tools/deploy.py), or copy files to the card.

[What changed](docs/changes.md) has each release's changes. The original's [wiki](https://github.com/probonopd/MiniDexed/wiki) is still useful for hardware, and [MiniDexedLibrarian](https://github.com/BobanSpasic/MiniDexedLibrarian) for managing voices.

## Building and testing

See [notes/build.md](notes/build.md) to build it, and [tests/README.md](tests/README.md) and [notes/testing.md](notes/testing.md) for the tests, on your computer, in an emulator and on a real Pi. [A Docker image](docker/README.md) has all the tools, and a simulated Pi to try. [notes/architecture.md](notes/architecture.md) has diagrams of how it fits together.

## Acknowledgements

This project stands on the shoulders of giants: [MiniDexed](https://github.com/probonopd/MiniDexed) by [probonopd](https://github.com/probonopd) and its contributors, and the projects it builds on. Special thanks to:

- [Mike Pall and the LuaJIT team](https://luajit.org/) for LuaJIT, the Lua interpreter that makes Lua fast and interoperable with C++.
- [The Lua developers](https://www.lua.org/) for Lua.
- [raphlinus](https://github.com/raphlinus) for the [MSFA](https://github.com/google/music-synthesizer-for-android) sound engine
- [asb2m10](https://github.com/asb2m10/dexed) for the [Dexed](https://github.com/asb2m10/dexed) software
- [dcoredump](https://github.com/dcoredump) for [Synth Dexed](https://codeberg.org/dcoredump/Synth_Dexed), a port of Dexed for embedded systems
- [rsta2](https://github.com/rsta2) for [Circle](https://github.com/rsta2/circle), the library to run code on bare metal Raspberry Pi (without a Linux kernel or operating system) and for the bulk of the MiniDexed code
- [smuehlst](https://github.com/smuehlst) for [circle-stdlib](https://github.com/smuehlst/circle-stdlib), a version with Standard C and C++ library support
- [Banana71](https://github.com/Banana71) for the sound design of the [Soundplantage](https://github.com/Banana71/Soundplantage) performances shipped with MiniDexed
- [BobanSpasic](https://github.com/BobanSpasic) for the [MiniDexedLibrarian](https://github.com/BobanSpasic/MiniDexedLibrarian) software, [MiniDexed performance converter](https://github.com/BobanSpasic/MDX_PerfConv) and [collection of performances for MiniDexed](https://github.com/BobanSpasic/MDX_Vault)
- [diyelectromusic](https://github.com/diyelectromusic/) for many [contributions](https://github.com/probonopd/MiniDexed/commits?author=diyelectromusic)
- [dwhinham/mt32-pi](https://github.com/dwhinham/mt32-pi) for creating networking support for Circle
- [omersiar](https://github.com/omersiar) for porting networking support to MiniDexed
- [soyersoyer](https://github.com/soyersoyer) for sound and other improvements, and for debugging

## Contributing

Pull requests are welcome, under an AI policy that is the reverse of most:

- **No AI, or would rather not use it? [Open an issue](https://github.com/johnhw/LuaMiniDexed/issues) instead of a pull request.** Say what is wrong or what you would like, in your own words. That is as welcome, and needs no AI and no form.
- **Every pull request must use AI,** and declare the model used, such as `Opus 5.6 High`.
- **No automated pull requests.** A person must have had a part in each, and say what it was.
- **The agent must follow the [agent notes](notes/agents.md) strictly,** and fill in the [pull request form](.github/pull_request_template.md).
- **Patches written by a person** are accepted only once an agent that follows those notes has reviewed them and filled in the form.
- **This project's own AI [reviews every pull request](notes/pr-review.md)** before it is considered for merging.

Read [CONTRIBUTING.md](CONTRIBUTING.md) before you start, and point your agent at it.
