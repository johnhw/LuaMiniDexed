# Development notes: the index

For people, and agents, working on this MiniDexed. Users want [`docs/`](../docs/) and the top-level
[`README.md`](../README.md). **Each note opens with a summary:** when to read it, its state, and what you must know.

## With one minute

What binds every change, in this order:

1. [**The rules**](agents.md#the-rules): never push; the real Pi stays reachable; a sound people have saved does not change; submodules change only by a diff.
2. [**The working loop**](agents.md#the-working-loop): the commands, from the edit to the commit. The Lua is inside the kernel: build after an edit.
3. [**The tranches**](testing.md#the-tranches): `tests/test.sh light` after every commit, `medium` after a run of them or a merge, `full` and `endurance` for a tagged release only.
4. [**The coding standard**](coding.md), its part for your language.
5. [**The traps**](agents.md#traps): skim the headings now, and read the part when something is odd. [Clones and kernels](agents.md#clones-and-kernels) before you build for a Pi.
6. **The row of the table below** for what you are changing.

Then, as it applies:

- **New here?** [`philosophy.md`](philosophy.md), [`architecture.md`](architecture.md) (the whole, drawn), [`design.md`](design.md), [`build.md`](build.md).
- **Before you touch the Pi:** [its rules](testing.md#rules-so-that-the-pi-stays-reachable).
- **Sending a pull request?** [`CONTRIBUTING.md`](../CONTRIBUTING.md): the AI policy, and the form. **Reviewing one?** [`pr-review.md`](pr-review.md).
- **Looking for something to do?** [`open.md`](open.md).
- **The Docker image** ([`docker/README.md`](../docker/README.md)): for other developers and users, not ours to work in. Checked once a release.

## By what you are changing

Read the row's notes before the first edit. The tests are the least to run, by the names
[`tests/run-all.sh`](../tests/run-all.sh) takes; "host" is `tests/host/run.sh NAME`. [`tests/README.md`](../tests/README.md) says what each checks,
[`testing.md`](testing.md#the-tranches) when more is due.

| Changing | Read | Run |
|---|---|---|
| any Lua | [`coding.md`](coding.md#lua-srclua-examplesscripts-the-data-files) (Lua); the module's own header; [`src/lua/README.md`](../src/lua/README.md), the map | host `luasyntax`, `lualint`; the in-kernel tests named after the module |
| the main loop, resets, faults, the watchdogs | [`design.md`](design.md) ([The main loop](design.md#the-main-loop-and-latency), [Robustness](design.md#robustness)) | `fault`, `watchdog`, `scripts`, `robust`, `recursion`, `hunt4`, `hunt5-runtime` |
| the boot, safe boots, `boot.mode` | [`design.md`](design.md#after-a-crash-the-black-box-the-boot-guard-safe-boots) (After a crash; [The boot's modes](design.md#the-boots-modes)); [`performance.md`](performance.md#the-boot) (The boot); [`src/lua/bootmodes.lua`](../src/lua/bootmodes.lua) | `boot`, `bootguard`, `readonly`, `hunt5-boot`; host `bootguard`, `bootmodes`, `safeboot`, `blackbox` |
| the SD card: its lock, the card in RAM (`boot.sdram`), files saved whole | [`design.md`](design.md#the-card-in-ram) (The card in RAM); [`src/support/README.md`](../src/support/README.md) | `sdram`, `readonly`, `fscache`; host `fatfs`, `card` |
| MIDI in and out, SysEx, asking the synth | [`design.md`](design.md); [`remote.md`](remote.md) (asking the synth); [`docs/using_lua.md`](../docs/using_lua.md) | `midi`, `parse`, `run-remote`, `extsysex`, `perfsysex`, `hunt5-midi`; host `sysex` |
| a MIDI or USB device's C++ | [`src/midi/README.md`](../src/midi/README.md); [`upstream_patches.md`](upstream_patches.md#circle) (Circle) | `midi`, `run-usbmidi`; host `helddevice`, `applemidi`, `xhci`, `gadget` |
| a setting | [`coding.md`](coding.md#settings) (Settings); [`docs/configuring.md`](../docs/configuring.md); [`docs/settings.md`](../docs/settings.md) is made from the schema | [`tools/generate.lua`](../tools/generate.lua); `config`, `configlua`; host `generated`, `doclists` |
| what a performance file holds | [`coding.md`](coding.md#settings) (Settings: what never changes); [`compatibility.md`](compatibility.md) | `perffile`, `perflua`, `perfjson`, `hunt5-files`, `hunt5-synthlua`; host `kept`, `released`, `generated` |
| hooks, scripts, actions: what scripts use | [`design.md`](design.md) ([Scripts and hooks](design.md#scripts-and-hooks), [Sequences](design.md#sequences), [Conventions](design.md#conventions-scripts-side)); [`docs/lua_api.md`](../docs/lua_api.md) | `hooks`, `examples`, `scripts`, `actions`, `hunt`, `hunt2`, `hunt3`; host `hooks`, `doclists` |
| a synth core, or the seam | [`src/cores/guide.md`](../src/cores/guide.md), [`common.md`](../src/cores/common.md) (what every synth does alike, and the exceptions), [`api.md`](../src/cores/api.md); [`core-design.md`](core-design.md) for the reasons; [`engines.md`](engines.md) (SID, sampler, pad, retro); a new one, or where one lives: [`synthcores.md`](synthcores.md) | `SYNTH_CORE=NAME tests/run-core.sh`; host `cores`, `corespec` and the core's own |
| the DX7's engine | [`performance.md`](performance.md#the-rule-the-users-22-december-2026) (the rule); [`synth.md`](synth.md); [`waves.md`](waves.md), [`oversampling.md`](oversampling.md); [`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (what is ours in the engine) | the engine's host tests; [`tests/hw/synthbench.lua`](../tests/hw/synthbench.lua) on the Pi, before and after |
| effects, the mixer | [`design.md`](design.md#the-split) (The split); [`coding.md`](coding.md#concurrency) (Concurrency) | `fx` and the effect's own test; its host test |
| the loops over samples ([`src/audio/dsp`](../src/audio/dsp/)) | its header; [`performance.md`](performance.md#the-loops-over-samples-25-december-2026) (The loops over samples) | `dsp`; host `dsp`; timed on the Pi |
| the HDMI screen, panels, themes | [`hdmi.md`](hdmi.md) | `screen`, `panels`, `layouts`, `dashboard`, `themes`, `screenfault`, `hunt5-screenui`; a picture: [`qemu/screenshot.sh`](../qemu/screenshot.sh) |
| adding a hardware device | [hardware checklist](agents.md#adding-hardware), [host simulation](../tests/hostkernel/README.md) | the driver and simulated device together, then the relevant rows below for wiring and controls |
| the menus, displays, encoders, buttons | [`hdmi.md`](hdmi.md#the-menus-on-the-screen) (The menus) for the screen's; [`src/lua/menu/layout.lua`](../src/lua/menu/layout.lua) | `menu`, `ui`, `gpio`, `menuwalk`, `display`, `hunt5-screenui` |
| the menus' structure, or what a control does in them; a name, a value's look, a message, a question | [`ui-design.md`](ui-design.md), the rules; [`ui-graph.md`](ui-graph.md); [`design/`](design/README.md) for whom | [`tools/uigraph/uigraph.sh`](../tools/uigraph/uigraph.sh), with the change (`-c`) and without; host `uigraph`, `menus` |
| the wiring's protection and its faults found ([`pinguard`](../src/lua/pinguard.lua), [`pinsafe`](../src/lua/pinsafe.lua)) | [`design.md`](design.md#bad-wiring) (Bad wiring); [`docs/wiring.md`](../docs/wiring.md) | `pinguard`, `run-pinsafe`; host `pinsafe`, `encoder` |
| recording, USB drives | [`recording.md`](recording.md); [`memory.md`](memory.md) | `record`, `usbdrive`; host `recorder`, `bulkfile`; [`tests/hw/record.sh`](../tests/hw/record.sh) |
| memory, large blocks | [`memory.md`](memory.md) | `memory`; host `arena` |
| MIDI over Bluetooth ([`src/ble`](../src/ble/)) | [`src/ble/README.md`](../src/ble/README.md); [`ble.md`](ble.md) | host `ble`, `ble-long`; [`run-bluetooth.sh`](../tests/run-bluetooth.sh) |
| what only some kernels have: a new part, or how one is built in | [`optional-parts.md`](optional-parts.md) | host `ble`, `cores`, `lualint`; a build with it, and one without |
| the network, FTP, telnet, OSC, mDNS | [`src/net/README.md`](../src/net/README.md); [`upstream_patches.md`](upstream_patches.md#circle) (Circle); [`testing.md`](testing.md#what-differs-from-qemu) (what differs from QEMU) | `net`, `osc`, `hunt5-net`; host `tcpip`, `net`, `mdns`, `wpa` (Wi-Fi); [`tests/hw/netstorm.py`](../tests/hw/netstorm.py) |
| Circle, LuaJIT or another submodule | [`upstream_patches.md`](upstream_patches.md): always as a diff | the diff's host test; every model's build; `deploy.py try` |
| the patch editor, the live page | [`patch_editor.md`](patch_editor.md); [`docs/editor_format.md`](../docs/editor_format.md) | [`patch_editor/tests/run.sh`](../patch_editor/tests/run.sh); host `generated` |
| a test, or the host kernel | [`tests/README.md`](../tests/README.md#adding-a-test); [`tests/hostkernel/README.md`](../tests/hostkernel/README.md); [`agents.md`](agents.md#tests-that-mislead) (Tests that mislead) | the test, seen to fail on the fault; host `doclists` |
| the build, tools, CI | [`build.md`](build.md); [`tools/README.md`](../tools/README.md) | a build in a fresh clone; host `deploy`, `release`, `ini2lua` |
| user-facing documentation | [`doc-writing.md`](doc-writing.md) | host `doclinks`, `doclists`, `docsamples`, `generated`, `release` as applicable |
| development notes | [Keeping them neat](#keeping-them-neat) | host `doclists`, `doclinks` |

## How it is built

| Note | What |
|---|---|
| [`philosophy.md`](philosophy.md) | what the project values, and why: for deciding what no rule covers |
| [`architecture.md`](architecture.md) | diagrams: the parts and what goes between them, and the way of a note; which Lua modules need each other, and why |
| [`design.md`](design.md) | the whole: the C++/Lua split, the main loop, robustness, scripts, settings, decisions |
| [`core-design.md`](core-design.md) | the synth cores: what is theirs and what the host's, how each TG has one of its own, why a core is described by one file of data; what each core showed, what is left out |
| [`synthcores.md`](synthcores.md) | where the cores live, all of a synth in one folder; the two ways to bring in another project's synth (submodule and diff, scavenge and wrap); what keeps it tidy; the first by the second way, an electric piano: a plan, not built; the sources to come (DaisySP not; Mutable Instruments' modules and `stmlib`) |
| [`optional-parts.md`](optional-parts.md) | what only some kernels have (`BLE=1`): the folder, its `feature.mk`, and all that a new one needs |
| [`compatibility.md`](compatibility.md) | what may never change once it is released: files, names, defaults; what a file holds of a synth; the record of the releases; what other plugin formats teach |
| [`remote.md`](remote.md) | the synth asked over MIDI for its parameters and values: why it is so, what it takes |
| [`synth.md`](synth.md) | what the engine has beyond a DX7, and what is not wanted |
| [`memory.md`](memory.md) | the memory in two parts, for large blocks and for the rest; what happens when one is full |
| [`engines.md`](engines.md) | the synth cores `sid` (reSID), `sampler` (TinySoundFont), `pad` (PADsynth), `retro` (old chips), `analog` (analogue, on a DX7's frame), `epiano` (an electric piano), `piano` (waveguides) `grain` (granular) and `drums` (a kit): why those, what they cost, how a font loads and a wave is made, what a damaged file does |
| [`waves.md`](waves.md) | the operator waves and TX81Z features (the code cites its section numbers: do not renumber) |
| [`oversampling.md`](oversampling.md) | the TGs' sound at 2 to 32 times the rate and back: how, and what it does |
| [`hdmi.md`](hdmi.md) | the HDMI screen: console, panels, menus, Lua console; the sound over HDMI |
| [`usb-audio.md`](usb-audio.md) | sound to a USB audio interface (experimental): how it is built, what was tested, and what to do on the day that a real one is plugged in |
| [`ble.md`](ble.md) | MIDI over Bluetooth LE (experimental, in no usual kernel): how it is built, what it is worth to a player, why no console, and the trial on a real Pi |
| [`recording.md`](recording.md) | recording to RAM, the fast save, the files beside it |
| [`background-saving.md`](background-saving.md) | recordings written while they are played (`record.save = "background"`): why a task, the order of the writes, how each ends |
| [`patch_editor.md`](patch_editor.md) | the editor in the browser, and how it is kept in step with the Pi |
| [`editor-cores.md`](editor-cores.md) | the patch editor for every synth core, made from its description: what is built, what each next one needs, and the plan |
| [`upstream_patches.md`](upstream_patches.md) | our changes to Circle, Synth_Dexed, LuaJIT, reSID and TinySoundFont, one by one. Long: the summary table finds the diff |

## How to work on it

| Note | What |
|---|---|
| [`agents.md`](agents.md) | for agents: the rules, the working loop, what to run, tips and traps |
| [`coding.md`](coding.md) | the coding standard, Lua and C++ |
| [`doc-writing.md`](doc-writing.md) | write and review user guides, with a checklist for prose, behaviour and release files |
| [`build.md`](build.md) | building for QEMU and every Pi, refreshing a Pi, debugging |
| [`testing.md`](testing.md) | what to test when, and the rules for the real Pi |
| [`performance.md`](performance.md) | the speed rule, the tools, every measurement |
| [`feature-review.md`](feature-review.md) | after a new feature: what was awkward in making it (repetition, bureaucracy, workarounds, doc gaps, traps), reported and then fixed |
| [`code-review.md`](code-review.md) | what a review looks for and how one is run |
| [`pr-review.md`](pr-review.md) | how a pull request is reviewed: the form, spam, whether it belongs, every note, robustness, the tests |
| [`simulated-users.md`](simulated-users.md) | thousands of made-up users, careful to hostile, played on the host ([`tests/simusers`](../tests/simusers/) for the walkthrough): how, what to count, the traps |
| [`ui-design.md`](ui-design.md) | the rules of the user interface: names, units, line 1, messages, questions and undo, the patterns, what is always within reach |
| [`ui-graph.md`](ui-graph.md) | the menus as a graph of states and actions, walked by [`tools/uigraph`](../tools/uigraph/README.md): the model, the measures (after Thimbleby), what they found, what to change, what they leave out |
| [`bug-hunt.md`](bug-hunt.md) | how a bug hunt is run, what finds bugs and what misleads |
| [`releasing.md`](releasing.md) | the release checklist |

## Where it stands

| Note | What |
|---|---|
| [`open.md`](open.md) | everything unfinished, untried or undecided |
| [`plan-1.8.md`](plan-1.8.md) | what lua-1.8 is to have, in order, as agreed with the user; not begun |
| [`history.md`](history.md) | what was done when, the last review, where the old plans are |

## Elsewhere

| Where | What |
|---|---|
| [`src/README.md`](../src/README.md) | the map of the source; each folder there, and nearly every other, has a README of its own |
| [`src/lua/README.md`](../src/lua/README.md) | the Lua modules, a line each; each module's header is its reference |
| [`src/cores/README.md`](../src/cores/README.md) | the synth cores, and how to write one: [`quickstart.md`](../src/cores/quickstart.md), [`guide.md`](../src/cores/guide.md), [`common.md`](../src/cores/common.md), [`faq.md`](../src/cores/faq.md), [`api.md`](../src/cores/api.md); each core has a README of its own |
| [`tests/README.md`](../tests/README.md) | running and adding tests, and what each checks |
| [`tools/README.md`](../tools/README.md) | the scripts; each one's header says how to use it |
| [`patch_editor/README.md`](../patch_editor/README.md) | the patch editor's files |
| [`docs/`](../docs/) | the user's side: [`configuring.md`](../docs/configuring.md) (settings), [`using_lua.md`](../docs/using_lua.md) and [`lua_api.md`](../docs/lua_api.md) (scripts), [`live_coding.md`](../docs/live_coding.md), [`patch_editor.md`](../docs/patch_editor.md), [`editor_format.md`](../docs/editor_format.md), [`quickstart.md`](../docs/quickstart.md), [`changes.md`](../docs/changes.md) (what each release brought) |
| [`hdmi-layout/`](hdmi-layout/) | the user's sketch of the dashboard |
| [`design/`](design/README.md) | the people it is for: [`personas.md`](design/personas.md), 25 of them, and [`scenarios.md`](design/scenarios.md), their walks step by step and how they are analysed, to design and test the UI by; [`priorities.md`](design/priorities.md), what to change first for them (drafts) |

## Keeping them neat

- **Each note opens with its summary,** a quote right under the title, of 40 to 130 words, a few lines: `> **Read it**` when, and what else to read in its place; `**State:**` built, a plan, a guide, a record;
  `**In short:**` what one must know, so that whoever reads only this acts rightly. Put in it what would do harm if it were missed, not a list of the contents. `doclists` checks the form. A note with many
  headings has a line `**Parts:**` after it. A README of a folder says what the folder is for in its first sentence, and needs no more.
- **One note a subject, saying what is so now.** Rewrite the paragraph; don't add a dated one
  below it.
- **Said once.** One place has it, the others link to it. What the code or a header says better is left to them. What stays, always: a decision and its reason, a trap, a measurement that something still rests on.
- **What is unfinished goes in [`open.md`](open.md)** only, and comes out when it is done.
- **Measurements go in [`performance.md`](performance.md)**, unless they belong to one subject's note.
- **A trap that cost an hour goes in [`agents.md`](agents.md)**, in a line or two, and comes out when the code no
  longer has it.
- A plan or a progress log lives while the work does. Then its reasons go into the subject's
  note and it is deleted: git keeps it, and [`history.md`](history.md) says where.
- **Every folder has a `README.md`:** what the folder is for, what is in it (a line for each file or group of files), how the
  parts fit together, and which note has the reasons. Whoever opens a folder can start there. It says what is in no
  other place: a file's own header has its details, and a README points to it. A folder that is only
  part of a path (`tests/host/*/inc/circle`), or one test's, is described in the README above it. A new folder comes with its
  README, and a file that comes or goes changes it in the same commit: `doclists` checks that each folder has one, and that it
  names its files. [`src/README.md`](../src/README.md) is where to start. Not in `patch_editor/site/`, which is published, nor in
  `.github/`, whose README GitHub would show as the project's.
- What a user needs goes in [`docs/`](../docs/), and what a function takes in its module's header.
- A new note gets its row here: the host test `doclists` checks it.
- **A file or folder of ours is named by a link,** relative, its name in backticks as the text:
  [`design.md`](design.md), or [`design.md`](design.md#robustness) (Robustness) for a section. Not in a
  heading, a command to type or a code block, nor for a file on the SD card. The host test
  `doclinks` finds the broken ones.
- **The diagrams in [`architecture.md`](architecture.md)** change in the same commit as the parts they name.
