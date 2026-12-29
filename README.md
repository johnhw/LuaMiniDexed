# LuaMiniDexed

![luaminidexed](docs/images/Mercury_LuaMiniDexed.png)

**Turn a Raspberry Pi into a DX7-style FM synthesizer.** Play classic DX7 voices,
layer sounds from several synth parts and shape them with effects and modulation.
LuaMiniDexed boots directly from the SD card. Its Lua scripts let you customise
the menus, controls and MIDI behaviour.

**LuaMiniDexed** is a fork of [MiniDexed](https://github.com/probonopd/MiniDexed) ([what differs](#coming-from-minidexed)).

> **AI disclosure: this Lua fork was primarily authored by Claude Opus 5.5 / 5.6.**

**[Get started](#get-started)** · **[Explore the feature map](docs/features.md)** · **[Try the patch editor in your browser](https://johnhw.github.io/patch_editor/index.html)** · **[Documentation](#documentation)** · **[Downloads](../../releases)**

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
| see what you can do | [Feature map](docs/features.md) |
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
