# Tools

Each script's header says how to use it.

## Building, cards and releases

| Script | What it does |
|---|---|
| `toolchain.sh` | where the Arm toolchains are, and their version; sourced by the others |
| `sync-to-build-clone.sh` | this working tree into a build clone on a Linux filesystem |
| `submod.sh` | the submodules, at the commits MiniDexed is built with |
| `build.sh` | the kernel for one Pi model (`RPI=4 tools/build.sh`), as CI builds it |
| `circle-build.sh` | circle-stdlib's options and patches; sourced by `build.sh`, `qemu/build.sh` and `submod.sh` |
| `build-hw-all.sh` | the kernels for every Pi model, or one |
| `buildinfo.py` | the version, commit and date built into the kernel; every build runs it |
| `stage-card.sh` | a card's files, all but the kernels: the release's, CI's and `make-hw-sd.sh`'s |
| `make-image.sh` | an empty SD card image |
| `make-hw-sd.sh` | a Pi 4 development card's image |
| `package-release.sh` | a release's zips (`notes/releasing.md`); `release-readme.txt` and `editor-readme.txt` go in them |
| `getsysex.sh` | fetches voice banks into `sysex/voice/`; it ships on the card |

QEMU's scripts are in `qemu/`, and the tests' in `tests/`.

## Working with a Pi

| Script | What it does |
|---|---|
| `deploy.py` | files to and from the card over FTP; a kernel, also on trial (`try`) |
| `hwconsole.py` | the Lua console, over a serial adapter or telnet |
| `live.py` | live coding: scripts sent as they are saved |
| `lua-sysex.py` | scripts and performances over MIDI SysEx; the synth's parameters listed, read, set and watched |
| `osc.py` | OSC messages, and their answers |
| `serialmidi.py` | MIDI to the serial input, through a USB serial adapter |
| `syslogserver.py` | receives the Pi's log (`network.syslog`) |

## Converting and generating

| Script | What it does |
|---|---|
| `ini2lua.py` | an older MiniDexed's `.ini` files as Lua; it ships on the card, with `schema.json` |
| `export-schema.sh`, `export-schema.lua` | `schema.json` and `src/config/minidexed.lua`, from the settings' schema |
| `export-editor-schema.lua`, `editor-vectors.lua` | the patch editor's schema, and its tests' vectors |
| `gen-fxparams.py` | `src/lua/fxparams.lua`, from the effects' C++ tables |
| `blend-scale.py` | the blend waves' scale table |
| `md2html.py` | the patch editor's Help tab, from `docs/patch_editor.md` |
| `gpio-pinmap.py` | the README's pin map |
| `ansi2lua.py`, `ans2png.py`, `cp437.py`, `psf2c.py`, `pngfile.py` | the HDMI screen's pictures and font |
| `render/` | a performance and a score played on the host, into a WAV file |
