# The source of the kernel

All that runs on the Pi. C++ makes the sound and drives the hardware, Lua decides everything else.
[`notes/architecture.md`](../notes/architecture.md) draws how the parts fit, and [`notes/design.md`](../notes/design.md) says why the line is where it is.

| Folder | What |
|---|---|
| [`core/`](core/) | the start, the main loop, the synth with its TGs, effects and output, the HDMI screen |
| [`cores/`](cores/) | the synth cores: how a TG sounds, C++ and Lua together. One or several are built into a kernel |
| [`audio/`](audio/) | the parts of the sound that every core shares: queue, notes, mixer, each effect, recorder |
| [`lua/`](lua/) | the Lua modules, built into the kernel: MIDI, menus, performances, settings, scripts |
| [`lua_support/`](lua_support/) | what runs Lua, and the functions it calls |
| [`midi/`](midi/) | the MIDI devices, keyboards and game controllers |
| [`net/`](net/) | the network and its services |
| [`ble/`](ble/) | MIDI over Bluetooth, an optional part: only in a kernel built with `BLE=1` |
| [`support/`](support/) | small helpers: memory, files, the boot, GPIO |
| [`config/`](config/) | the files that go on the SD card |
| [`patches/`](patches/) | our changes to Circle and LuaJIT, as diffs; the synth cores have theirs in their own folders |

| File | What |
|---|---|
| [`Makefile`](Makefile) | the kernel's C++ files, by folder; `SYNTH_CORE`, the optional parts, `NOLOG`, `DSP_BACKEND`; the check that the kernel fits |
| [`LuaJIT.mk`](LuaJIT.mk) | LuaJIT for the Pi, and the Lua modules made part of the kernel |
| [`optionalapi.sh`](optionalapi.sh) | writes `optionalapi.h`, the natives of the optional parts that a kernel has |
| [`Rules.mk`](Rules.mk) | Circle's rules and libraries |
| [`config.txt`](config.txt) | the Pi firmware's settings, for the card |

## Before a change

- **Build with the scripts,** not `make` here: [`qemu/build.sh`](../qemu/build.sh) for the emulator, [`tools/build.sh`](../tools/build.sh) for a Pi. They
  set up Circle and the submodules first ([`notes/build.md`](../notes/build.md)).
- **A new C++ file** goes in the Makefile's `OBJS`; a synth core's in its `core.mk`. A new Lua module needs nothing: every
  file in `lua/` is built in, a stray one too.
- **Headers are found by name alone:** the folders are on the include path, the built core's too. So no two may
  have the same name. Only `net/` is written out (`"net/network.h"`).
- The build also leaves files here that git ignores: the objects, `kernel*.img`, `luamodules.S`, `luaz/`, `luajit-host/`.
- The coding standard is [`notes/coding.md`](../notes/coding.md). What to read and test for each part is in [`notes/README.md`](../notes/README.md#by-what-you-are-changing).
