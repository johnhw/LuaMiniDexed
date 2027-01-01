# Tools

Each script's header says how to use it.

## Building, cards and releases

| Script | What it does |
|---|---|
| [`toolchain.sh`](toolchain.sh) | where the Arm toolchains are, and their version; sourced by the others |
| [`soundplantage.sh`](soundplantage.sh) | the performances that a release's card and the tests' have, fetched once at one commit |
| [`sync-to-build-clone.sh`](sync-to-build-clone.sh) | this working tree into a build clone on a Linux filesystem |
| [`submod.sh`](submod.sh) | the submodules, at the commits MiniDexed is built with |
| [`submodules.sh`](submodules.sh) | which of them this build needs, those missing, those moved: from [`.gitmodules`](../.gitmodules), the one list of what others wrote |
| [`build.sh`](build.sh) | the kernel for one Pi model (`RPI=4 tools/build.sh`), as CI builds it |
| [`patches.sh`](patches.sh) | our diffs to Circle, hostap and circle-stdlib: put on, taken out as commits to work on, and written back ([`upstream_patches.md`](../notes/upstream_patches.md#how-they-are-applied)) |
| [`check-setup.sh`](check-setup.sh) | what this computer lacks for a tranche or a release, and how to get it ([`notes/build.md`](../notes/build.md#one-time-setup)); `tests/test.sh` runs it |
| [`circle-build.sh`](circle-build.sh) | circle-stdlib's options, its build and its stamp; sourced by [`build.sh`](build.sh), [`qemu/build.sh`](../qemu/build.sh) and [`submod.sh`](submod.sh) |
| [`clone-built.sh`](clone-built.sh) | a built clone copied in seconds, with nothing built again: one for each agent, or for a suite |
| [`slot.sh`](slot.sh) | runs a command when one of a few places is free: builds and QEMU of several agents on one computer |
| [`build-hw-all.sh`](build-hw-all.sh) | the kernels for every Pi model, or one |
| [`buildinfo.py`](buildinfo.py) | the version, commit and date built into the kernel; every build runs it |
| [`stage-card.sh`](stage-card.sh) | a card's files, all but the kernels: the release's, CI's and [`make-hw-sd.sh`](make-hw-sd.sh)'s |
| [`stage-extras.sh`](stage-extras.sh) | what a release has beside the card's files: the Lua modules, examples, documentation, and the tools for users |
| [`make-image.sh`](make-image.sh) | an empty SD card image |
| [`make-hw-sd.sh`](make-hw-sd.sh) | a Pi 4 development card's image |
| [`synths.sh`](synths.sh) | the synths of a release's kernel, as `SYNTH_CORE` takes them; `-o`: without the one under the GPL version 3 only |
| [`package-release.sh`](package-release.sh) | a release's zips ([`notes/releasing.md`](../notes/releasing.md)); [`release-readme.txt`](release-readme.txt), [`dx7-kernels-readme.txt`](dx7-kernels-readme.txt) and [`editor-readme.txt`](editor-readme.txt) go in them |
| [`getsysex.sh`](getsysex.sh) | fetches voice banks into `sysex/voice/`; it ships on the card |

QEMU's scripts are in [`qemu/`](../qemu/), and the tests' in [`tests/`](../tests/).

## Static checks

| Script | What it does |
|---|---|
| [`listnew.py`](listnew.py) | a new Lua module or test put in the README that lists it, by the first sentence of its header |
| [`lint.sh`](lint.sh) | the C++ looked through by clang-tidy ([`lint.py`](lint.py)) in under a minute, or one file in seconds; then [`audiopath.py`](audiopath.py). What was looked at and is no fault: [`lint-known.txt`](lint-known.txt) |
| [`shared.py`](shared.py) | what two cores, tasks or interrupts touch, and work that a power cut can end between its steps: every `SHARED:` and `STEPS:` mark in the source, with its guard ([`notes/coding.md`](../notes/coding.md#concurrency)). `--changed` lists those that a change touches, `--check` finds what has no mark |
| [`uigraph/`](uigraph/README.md) | the menus walked as a graph: what is far, what cannot be taken back, where a control does something else ([`notes/ui-graph.md`](../notes/ui-graph.md)) |
| [`audiopath.py`](audiopath.py) | the calls followed in the built kernel from where the sound is made: none may allocate, log, wait for a task or touch a file |

The Lua's are the host tests `luasyntax` and `lualint`.

## Pull requests

| Script | What it does |
|---|---|
| [`pr-form.py`](pr-form.py) | a pull request's form, checked: before it is sent, and by CI ([`CONTRIBUTING.md`](../CONTRIBUTING.md)) |

## Working with a Pi

| Script | What it does |
|---|---|
| [`deploy.py`](deploy.py) | files to and from the card over FTP; a kernel, also on trial (`try`); which build an image is (`build`) |
| [`hwconsole.py`](hwconsole.py) | the Lua console, over a serial adapter or telnet |
| [`live.py`](live.py) | live coding: scripts sent as they are saved |
| [`lua-sysex.py`](lua-sysex.py) | scripts and performances over MIDI SysEx; the synth's parameters listed, read, set and watched |
| [`osc.py`](osc.py) | OSC messages, and their answers |
| [`serialmidi.py`](serialmidi.py) | MIDI to the serial input, through a USB serial adapter |
| [`syslogserver.py`](syslogserver.py) | receives the Pi's log (`network.syslog`) |

## Converting and generating

| Script | What it does |
|---|---|
| [`ini2lua.py`](ini2lua.py) | an older MiniDexed's `.ini` files as Lua; it ships on the card, with [`schema.json`](schema.json) |
| [`generate.lua`](generate.lua), [`genlib.lua`](genlib.lua) | **every file that is made from another and committed:** the schemas, the shipped `minidexed.lua`, the effects' rows for the Lua, the defaults and boot modes for the C++, code page 437, the Help page, the pins' picture. A row a file; `--check` says which are stale; the make runs it with `--kernel` |
| [`export-schema.lua`](export-schema.lua) | [`schema.json`](schema.json), for `generate.lua` |
| [`corecheck.lua`](corecheck.lua) | a synth core's description, checked; the build runs it |
| [`corecode.sh`](corecode.sh) | the synth cores' C and C++: a scavenged `engine/` stands alone, and no two cores in a kernel define the same thing; `run-core.sh` and the host test `corecode` run it |
| [`new-core.sh`](new-core.sh) | a new synth core, made of [`new-core/`](new-core/) with its own names |
| [`released.lua`](released.lua) | what performances may have, against the record of every release ([`notes/releasing.md`](../notes/releasing.md)) |
| [`export-editor-schema.lua`](export-editor-schema.lua), [`editor-vectors.lua`](editor-vectors.lua), [`editor-core-vectors.lua`](editor-core-vectors.lua) | the patch editor's schema and its synths' descriptions, and its tests' vectors |
| [`blend-scale.py`](blend-scale.py) | the blend waves' scale table |
| [`editor-single.py`](editor-single.py) | the patch editor as one HTML file a page, to open from a disk with no server: in a release's editor zip, and `docker/mdx editor`'s |
| [`md2html.py`](md2html.py) | the patch editor's Help tab, from [`docs/patch_editor.md`](../docs/patch_editor.md) |
| [`gpio-pinmap.py`](gpio-pinmap.py) | the README's pin map |
| [`make-ansifonts.lua`](make-ansifonts.lua), [`ansi-lettering.lua`](ansi-lettering.lua) | The bundled HDMI letterforms and the tool that draws them for `generate.lua` |
| [`fetch-ansi-font.py`](fetch-ansi-font.py) | Fetch a TheDraw font from MOTD ANSI Logo Maker and convert it for the [HDMI stage display](../docs/hdmi_stage.md) |
| [`ansi2lua.py`](ansi2lua.py), [`ans2png.py`](ans2png.py), [`cp437.py`](cp437.py), [`psf2c.py`](psf2c.py), [`pngfile.py`](pngfile.py) | the HDMI screen's pictures and font |
| [`hear/`](hear/README.md) | a synth core's voices played on the host, into a WAV file |
| [`render/`](render/README.md) | a performance and a score played on the host, into a WAV file |
