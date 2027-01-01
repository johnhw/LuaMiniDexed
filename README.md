# LuaMiniDexed

![A LuaMiniDexed build with a small display, two knobs and audio and MIDI sockets](docs/images/Mercury_LuaMiniDexed.png)

**Turn a Raspberry Pi into a DX7-style FM synthesizer, with nine other synths beside it.**
Play classic DX7 voices, layer sounds from several synth parts and shape them with effects
and modulation. Any part can be a sampler, an analogue synth, an electric piano, a drum kit
or [another synth](docs/features.md#the-synths) in place of the DX7. Record what you play, and share your
sounds on a USB drive. LuaMiniDexed boots directly from the SD card. Its Lua scripts let you
customise the menus, controls and MIDI behaviour.

**LuaMiniDexed** is a fork of [MiniDexed](https://github.com/probonopd/MiniDexed) ([what differs](#coming-from-minidexed)).

> **AI disclosure: this Lua fork was primarily authored by Claude Opus 5.5 / 5.6.**

**[Get started](#get-started)** · **[Explore the feature map](docs/features.md)** · **[Try the patch editor in your browser](https://johnhw.github.io/patch_editor/index.html)** · **[Troubleshooting](docs/troubleshooting.md)** · **[Documentation](#documentation)** · **[Downloads](../../releases)**

## Get started

- **Have a ready-made box?** Connect the keyboard and audio, turn on the
  instrument and play. Follow [Plug in and play](docs/quickstart.md#2-plug-in-and-play)
  to find the volume and first sounds.
- **Starting with a Raspberry Pi?** Download the image from [Releases](../../releases)
  and follow the [Quick start](docs/quickstart.md) to write the card and
  choose an audio output. Check the [wiring guide](docs/wiring.md) if you
  are adding a DAC, display or front-panel controls.
- **Want to hear it on your computer first?** Open the
  [browser patch editor](https://johnhw.github.io/patch_editor/index.html)
  and play from your computer keyboard.

## Documentation

| To | Read |
|---|---|
| Set up and play | [Quick start](docs/quickstart.md) |
| See what the instrument can do | [Feature map](docs/features.md) |
| Hear what it can do | The [showcase](examples/performances/README.md), eight performances that play by themselves: bank 126 on the release card |
| Edit sounds in a browser, or the Pi's own sound as it plays | [Patch editor](docs/patch_editor.md) |
| Fix a problem or find the logs | [Troubleshooting](docs/troubleshooting.md) |
| Save sounds, layer or split a keyboard, or set up a gig or DAW project | [Play and organise performances](docs/performances.md) |
| Find the right guide or reference | [User guide index](docs/README.md) |

The source tree may be ahead of the latest release. For the documentation
that matches your download, open the `docs/` folder in its ZIP.

## Coming from MiniDexed

Keep your DX7 `.syx` banks and convert your settings and performances on
a copy of your old card. [Migration steps](docs/quickstart.md#upgrading-from-an-older-minidexed)

- **The settings and performances are Lua files.** [`tools/ini2lua.py`](tools/ini2lua.py) converts your card's `.ini` files, including performances converted from the DX1, DX5, TX816, DX7II and TX802 ([MDX_Vault](https://github.com/BobanSpasic/MDX_Vault)).
- **Check pan by ear.** Here, 0 is left. The original maps the sides the other way, so your stereo balance may be mirrored.
- **Check effects levels.** Reduce the sends if a converted performance has too much reverb or delay.
- **Listen to the reverb tail.** Its modulation is active in LuaMiniDexed.
- **For future updates**, use [`tools/deploy.py`](tools/deploy.py), or copy files to the card.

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
