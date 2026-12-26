# Development notes: the index

For people, and agents, working on this MiniDexed. Users want `docs/` and the top-level
`README.md`.

- **New here?** `philosophy.md`, then `design.md`, `coding.md` and `build.md`.
- **An agent?** `agents.md` first: how work is done here, and the traps others fell into.
- **About to change something?** The table below: what to read, and what to run after.
- **Looking for something to do?** `open.md`.

## By what you are changing

Read the row's notes before the first edit. The tests are the least to run, by the names
`tests/run-all.sh` takes; "host" is `tests/host/run.sh NAME`. `tests/README.md` says what each checks,
`testing.md` when the whole suites are due.

| Changing | Read | Run |
|---|---|---|
| any Lua | `coding.md` (Lua); the module's own header; `src/lua/README.md`, the map | host `luasyntax`; the in-kernel tests named after the module |
| the main loop, resets, faults, the watchdogs | `design.md` (The main loop, Robustness) | `fault`, `watchdog`, `scripts`, `robust`, `recursion` |
| the boot, safe boots, `boot.mode` | `design.md` (Robustness); `performance.md` (The boot) | `boot`, `bootguard`, `readonly`; host `bootguard`, `safeboot` |
| MIDI in and out, SysEx, asking the synth | `design.md`; `core-spec.md` (Asked over MIDI); `docs/using_lua.md` | `midi`, `parse`, `run-remote`, `extsysex`, `perfsysex`; host `sysex` |
| a setting | `coding.md` (Settings); `docs/configuring.md` | `tools/export-schema.sh`; `config`, `configlua`; host `schema`, `config-defaults`, `doclists` |
| what a performance file holds | `coding.md` (Settings: what never changes); `core-spec.md` (The record) | `perffile`, `perflua`, `perfjson`; host `kept`, `released`, `editor-schema` |
| hooks, scripts, actions: what scripts use | `design.md` (Scripts and hooks, Conventions); `docs/lua_api.md` | `hooks`, `examples`, `scripts`, `actions`; host `hooks`, `doclists` |
| a synth core, or the seam | `src/cores/README.md`; `core-spec.md` for the reasons; `engines.md` (SID, sampler, pad) | `SYNTH_CORE=NAME tests/run-core.sh`; host `cores`, `corespec` and the core's own |
| the DX7's engine | `performance.md` (the rule); `synth.md`; `waves.md`, `oversampling.md`; `upstream_patches.md` (Synth_Dexed) | the engine's host tests; `tests/hw/synthbench.lua` on the Pi, before and after |
| effects, the mixer | `design.md` (The split); `coding.md` (Concurrency) | `fx` and the effect's own test; its host test |
| the loops over samples (`src/audio/dsp`) | its header; `performance.md` (The loops over samples) | `dsp`; host `dsp`; timed on the Pi |
| the HDMI screen, panels, themes | `hdmi.md` | `screen`, `panels`, `dashboard`, `themes`, `screenfault`; a picture: `qemu/screenshot.sh` |
| the menus, displays, encoders, buttons | `hdmi.md` (The menus) for the screen's; `src/lua/menu/layout.lua` | `menu`, `ui`, `gpio`, `menuwalk`, `display` |
| recording, USB drives | `recording.md`; `memory.md` | `record`, `usbdrive`; host `recorder`, `bulkfile`; `tests/hw/record.sh` |
| memory, large blocks | `memory.md` | `memory`; host `arena` |
| the network, FTP, telnet, OSC, mDNS | `upstream_patches.md` (Circle); `testing.md` (what differs from QEMU) | `net`, `osc`; host `tcpip`, `net`, `mdns`; `tests/hw/netstorm.py` |
| Circle, LuaJIT or another submodule | `upstream_patches.md`: always as a diff | the diff's host test; every model's build; `deploy.py try` |
| the patch editor, the live page | `patch_editor.md`; `docs/editor_format.md` | `patch_editor/tests/run.sh`; host `editor-schema` |
| the build, tools, CI | `build.md`; `tools/README.md` | a build in a fresh clone |
| only notes or docs | Keeping them neat, below | host `doclists`, `doclinks` |

## How it is built

| Note | What |
|---|---|
| `philosophy.md` | what the project values, and why: for deciding what no rule covers |
| `design.md` | the whole: the C++/Lua split, the main loop, robustness, scripts, settings, decisions |
| `divorce.md` | the synth core apart from the rest: what was found, the partition, decisions (how a core is written: `src/cores/README.md`) |
| `core-spec.md` | a synth core described by one file of data (all four are), so that cores and the host upgrade apart; what other plugin formats teach; what may never change. Long: section 4 is the interface, 6 the record, 9 what was tried |
| `synth.md` | what the engine has beyond a DX7, and what is not wanted |
| `memory.md` | the memory in two parts, for large blocks and for the rest; what happens when one is full |
| `engines.md` | the synth cores `sid` (reSID), `sampler` (TinySoundFont) and `pad` (PADsynth): why those, what they cost, how a font loads and a wave is made, what a damaged file does |
| `waves.md` | the operator waves and TX81Z features (the code cites its section numbers: do not renumber) |
| `oversampling.md` | the TGs' sound at 2 to 32 times the rate and back: how, and what it does |
| `hdmi.md` | the HDMI screen: console, panels, menus, Lua console; the sound over HDMI |
| `recording.md` | recording to RAM, the fast save, the files beside it |
| `patch_editor.md` | the editor in the browser, and how it is kept in step with the Pi |
| `upstream_patches.md` | our changes to Circle, Synth_Dexed, LuaJIT, reSID and TinySoundFont, one by one. Long: the summary table finds the diff |

## How to work on it

| Note | What |
|---|---|
| `agents.md` | for agents: the rules, the working loop, what to run, tips and traps |
| `coding.md` | the coding standard, Lua and C++ |
| `build.md` | building for QEMU and every Pi, refreshing a Pi, debugging |
| `testing.md` | what to test when, and the rules for the real Pi |
| `performance.md` | the speed rule, the tools, every measurement |
| `code-review.md` | what a review looks for and how one is run |
| `bug-hunt.md` | how a bug hunt is run, what finds bugs and what misleads |
| `releasing.md` | the release checklist |

## Where it stands

| Note | What |
|---|---|
| `open.md` | everything unfinished, untried or undecided |
| `history.md` | what was done when, the last review, where the old plans are |

## Elsewhere

| Where | What |
|---|---|
| `src/lua/README.md` | the Lua modules, a line each; each module's header is its reference |
| `src/cores/README.md` | how a synth core is written; each core has a README of its own |
| `tests/README.md` | running and adding tests, and what each checks |
| `tools/README.md` | the scripts; each one's header says how to use it |
| `docs/` | the user's side: `configuring.md` (settings), `using_lua.md` and `lua_api.md` (scripts), `live_coding.md`, `patch_editor.md`, `editor_format.md`, `quickstart.md`, `changes.md` (what each release brought) |
| `hdmi-layout/` | the user's sketch of the dashboard |

## Keeping them neat

- **One note a subject, saying what is so now.** Rewrite the paragraph; don't add a dated one
  below it.
- **What is unfinished goes in `open.md`** only, and comes out when it is done.
- **Measurements go in `performance.md`**, unless they belong to one subject's note.
- **A trap that cost an hour goes in `agents.md`**, in a line or two, and comes out when the code no
  longer has it.
- A plan or a progress log lives while the work does. Then its reasons go into the subject's
  note and it is deleted: git keeps it, and `history.md` says where.
- **Every folder has a `README.md`:** what the folder is for, what is in it (a line for each file or group of files), how the
  parts fit together, and which note has the reasons. Whoever opens a folder can start there. It says what is in no
  other place: a file's own header has its details, and a README points to it. A folder that is only
  part of a path (`tests/host/*/inc/circle`), or one test's, is described in the README above it. A new folder comes with its
  README, and a file that comes or goes changes it in the same commit.
- What a user needs goes in `docs/`, and what a function takes in its module's header.
- A new note gets its row here: the host test `doclists` checks it.
- **A file or folder of ours is named by a link,** relative, its name in backticks as the text:
  [`design.md`](design.md), or [`design.md`](design.md#robustness) (Robustness) for a section. Not in a
  heading, a command to type or a code block, nor for a file on the SD card. The host test
  `doclinks` finds the broken ones.
