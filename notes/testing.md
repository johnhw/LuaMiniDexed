# Testing

> **Read it** to know which tests to run when, and before you touch the real Pi: its [rules](#rules-so-that-the-pi-stays-reachable) are binding. How to run and add tests, and what each checks: [`tests/README.md`](../tests/README.md).
> **State:** the user's rule for the tranches, of 27 December 2026; what the Pi 4 has shown so far is at the end.
> **In short:** while you work, test what you touch, on this computer first. `tests/test.sh light` after every commit, `medium` after a run of commits or a merge, `full` and `endurance` for a tagged release only, always in that order; `ui` when asked for.
> A frozen output changes only on purpose. A kernel goes on the Pi by `tools/deploy.py try` alone.

## The approach

- **Equivalence first.** Every piece moved from C++ to Lua was checked against the C++
  it replaced, with generated test cases (`tests/gen-*-tests.py`), edge cases included.
  The outputs recorded then are the frozen expected outputs in [`tests/expected/`](../tests/expected/): the
  `trace:` lines of a run, or an in-kernel test's hash.
- **A frozen output changes only on purpose.** When a change is meant to alter one,
  check that the difference is that change and nothing else (for a hash, by running the
  test with the change taken out and getting the old hash), then re-freeze it and say why
  in the commit. What can be frozen as text is (`log "= ..."`, as `test config` does with the settings that differ from the defaults): the diff then says what changed.
  A test that only checks things has no frozen output: it says PASS or FAIL.
- **On this computer first.** `tests/run-all.sh --host` runs the in-kernel tests and most suites in the kernel built as a program
  ([`tests/hostkernel`](../tests/hostkernel/README.md)): a minute for all, so run all. `--san` after a change to C++. A new test is an in-kernel one
  ([`tests/lua/`](../tests/lua/README.md)): it then runs here, in QEMU and on a Pi.
- **Look before you run.** The static checks cost the kernel nothing and find what no test happens to run: [`tools/lint.sh`](../tools/lint.sh)
  for the C++ (all of it in under a minute, a file in seconds; `--fetch` first), the host tests `luasyntax` and `lualint` for the Lua. Both start from
  nothing found, so whatever they say is new. A false alarm goes into [`tools/lint-known.txt`](../tools/lint-known.txt) with its reason, not into a habit of
  reading past it. What each looks for, and what was tried: [below](#the-static-checks).
- **QEMU runs must end,** and the suite wants an idle computer and a clone to itself: [`agents.md`](agents.md#tests-that-mislead) (Tests that mislead; [Shells](agents.md#shells-and-background-work)).

## The tranches

The user's rule (27 December 2026). [`tests/test.sh`](../tests/test.sh) runs them, in a Linux build clone; [`tests/tranches.txt`](../tests/tranches.txt) is the one list of what is in
each, with its time (`tests/test.sh --list`). No test is in two.

| | When | At most | What |
|---|---|---|---|
| `light` | after every commit | 5 minutes | the quick host tests, the kernel's own tests in the host kernel with the memory checked, the patch editor's |
| `medium` | when asked for; when a run of commits that belong together is done; after a merge | 15 minutes | the longer host tests, what every synth core must do (`run-core.sh --host`), the static checks, the four fuzzes for half a minute in the host kernel with the sanitizers (seed 7), again with the card failing (seed 11), and three in one kernel for a minute; the Pi's in-kernel tests on a simulated Pi, the host kernel on the network with the sanitizers (`run-hw.sh --sim`: no Pi needed); on the Pi 4 the new kernel, its speed and load, and the in-kernel tests |
| `full` | for a tagged release, in its [checklist](releasing.md) | 2 hours and a half (it took 3 and a quarter in December 2026; `fuzz-host-long` is 20 minutes since, not 55, as the user decided) | all the rest: the whole QEMU suite, every synth core, the fuzz (QEMU's, and the host kernel's for 1100 s each from three new seeds at once, 1200 s with the card failing, and 1200 s three in one kernel), valgrind, every Pi's kernel, every in-kernel test on the Pi, each after a restart of its own |
| `endurance` | for a tagged release, after full | 24 hours | the Pi 4 played for a night and loaded for hours, with files and hostile clients on the network; long fuzz runs here: QEMU's, and on the Pi an hour of MIDI fuzz (`midifuzz.py`) and the notes fuzz's episodes in the night |
| `ui` | only when the user asks for it | 2 hours and a half | how it is to use: the menus as a graph ([`ui-graph.md`](ui-graph.md)) and the persona review ([`tests/personas`](../tests/personas/README.md)), by agents, at the cost of many tokens |

**A row that hangs is ended,** after three times what the table says, five minutes at the least. A second counts by the share of the computer that the run had (its load, and `JOBS`), so other agents' builds end no sound test, and the clock's time says less than it seems: over its budget on a busy computer is no fault.

- **Light, medium, full, endurance: in this order, always,** and each only when the one before has nothing left to mend: `test.sh full` begins with light and stops at the first tranche with a failure.
  So a slow test never finds what a quick one would have.
- **`ui` is by itself:** it runs none of the others, and none runs it. Normally `full` has passed first, so that the fuzz has found the UI's plain faults; if not, it says so and goes on.
  Its rows leave reports to weigh, not a verdict. A later test of the UI of that kind gets a row there; one that passes or fails goes into light or medium.
- **What has passed is not run again** while no file has changed (`--again` does). After a mend, all of light runs again.
- **A new test** goes into light by itself, or, on the Pi, into full. One that takes over some 10 seconds of a processor goes into medium: name it there in `tranches.txt`.
  A tranche that takes longer than its budget says so, and which rows took longer than the table has for them.
- **Medium's rows run in four lanes at once:** the host tests; the host kernel's long runs; the simulated Pi, which mostly waits; the Pi 4. A new row goes into a lane whose folders and locks it shares
  ([`tranches.txt`](../tests/tranches.txt) says which those are), or it waits for them, or spoils them. The lanes of this computer are to end at about the same time.
- **Where a test can run in several places** (an in-kernel test: here, in QEMU, on a Pi), light has it here.
- **On the Pi, medium runs every in-kernel test in one boot** (`run-hw.sh --one-boot`: Lua starts again before each, in a second); full restarts the Pi before each (30 s), so that
  C++ and the drivers are new too. One that fails in medium only: look at what ran before it.
- What needs somebody there is in no tranche: the release's checklist has it.
- **After a mend, run what failed, alone,** not the tranche: a row's log ends with `FAILED: NAME...`, and `tests/run-all.sh NAME...` runs
  those (a whole row of QEMU is 32 minutes). The tranche once more at the end. On a new computer, `tools/check-setup.sh` first.

## The static checks

| Check | What it finds |
|---|---|
| [`lualint`](../tests/host/lualint/lualint.lua) (light, 1.5 s) | the Lua, each file as a tree with its scopes: its header has the list |
| [`tools/lint.sh`](../tools/lint.sh) (medium, 20 s) | clang-tidy over the C++ ([`src/.clang-tidy`](../src/.clang-tidy)): among the rest, an answer of the card's (FatFs) that is not looked at. A `(void)` says that it need not be |
| [`audiopath.py`](../tools/audiopath.py) (with lint, 2 s) | in the built kernel: what the audio's path calls, a new effect's too; a function that takes over 40 KB of stack at once |

**A new check has to earn its place** (28 December 2026): it finds a fault that is there, or one that was. For Lua that can be asked: each was run on
the 912 commits that had changed Lua. A check goes in the tool that is there, starts from nothing found, and is seen to find the fault put back.

Tried then, and left out. Do not try them again without a new reason:

| Tried | Why not |
|---|---|
| shellcheck (174 scripts), ruff (its pyflakes, bugbear and pylint rules) | 127 and 72 findings, no fault |
| luacheck 1.2 | what it adds is locals never read, which `lualint` has now; its "value never used" is 111 findings of the tests' `ok, why = ...` |
| lua-language-server 3.19 | blind to the FFI and to functions that are replaced: 396 findings, no fault |
| clang-tidy's other groups (cert, cppcoreguidelines, misc, performance, readability) | constructors that leave their arrays to a Clear, `snprintf`'s result, style: no fault |
| gcc's `-fanalyzer`, `-Wnull-dereference`, `-Wformat-truncation`, `-Wduplicated-*`, `-Wlogical-op` | it does not know that our `new` never gives NULL, nor our checks: 92 and 27 findings, no fault |
| cppcheck; clang's `nonblocking` | 201 findings, no fault; an attribute on some 50 functions, Circle's among them, to say what `audiopath.py` reads from the kernel |
| a native's pointer not compared with NULL, by its text | 29 of 112, all looked at one call further down |
| Lua: settings' names in `config.get` and `cfg.a.b`, a field that nobody defines, a key twice in a table, too few arguments, `gsub`'s second result handed on | nothing in any commit but false alarms: such a slip shows at its first run |
| Lua: hook points' names | `hooks.on` says so itself as it runs |
| Lua: what a note reaches that makes garbage | nearly all is on the rare way (a failure, SysEx, a panic); measure it instead |
| Lua: a value of 64 bits as a key or in a format | no native gives one any more: a `double` instead |

## Hardware tests (a Pi 4)

The tools reach the Pi over the network: set `network.ftp = true` and `network.telnet = true`
on its card, and `MINIDEXED_IP`; for [`hwconsole.py`](../tools/hwconsole.py) by itself, `MINIDEXED_SERIAL=tcp:IP`.

| Tool | What |
|---|---|
| [`tools/deploy.py`](../tools/deploy.py) | files over FTP: `kernel`, or `try` for a Pi nobody can power-cycle (.233 always); `lua`, `get`, `put`, `put-dir`, `ls`, `rm`, `reboot` |
| `tools/hwconsole.py send -t SECS CMD...` | the Lua console, over telnet or a serial adapter on GPIO14/15 (`logdev=ttyS1` in `cmdline.txt`) |
| `tools/serialmidi.py -p PORT` | MIDI to the serial input through a USB serial adapter |
| `tests/hw/midibridge.py SERIAL` | that adapter both ways, as MIDI over UDP on this computer, for [`tools/lua-sysex.py`](../tools/lua-sysex.py) and [`patch_editor/tests/live-pi.mjs`](../patch_editor/tests/live-pi.mjs) |
| `tests/hw/run-hw.sh [NAME...]` | smoke, queue and the in-kernel tests, compared with QEMU's outputs (below); all of them take an hour |
| `tests/hw/load.sh [TGS [NOTES]]` | the longest audio chunk with every note and effect on, against the time it plays for; each engine, wave, and a soak with FTP traffic. It needs `fast=true` in `cmdline.txt` |
| [`tests/hw/synthbench.sh`](../tests/hw/synthbench.sh) | the engine alone: ns a note, and a hash of its output ([`performance.md`](performance.md)) |
| [`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua) | what any synth core costs: each factory voice, then every TG with all its notes (the script says how) |
| [`tests/hw/notelag.lua`](../tests/hw/notelag.lua) | how long a note waits while voices, performances and soundfonts are loaded, the menus used, files saved, FTP goes on and more (36 rows); what the longest pass was made of; and whether the audio came late: for any synth core (the script says how) |
| [`tests/hw/record.sh`](../tests/hw/record.sh) | recording: saved, fetched and checked; an abort, loop mode, underruns |
| [`tests/hw/endurance.py`](../tests/hw/endurance.py) `HOURS` | the Pi played for hours with nobody there: ordinary, busy, every note at once, notes with everything changed under them, quiet. Restarts (with what came before each), late sound, notes that hang, errors, a leak. `-m 5 0.05` is a trial of three minutes. It says passed, failed, or incomplete: something was not seen |
| [`tests/hw/netstorm.py`](../tests/hw/netstorm.py) | badly behaved FTP, telnet, OSC and UDP clients: the Pi must not restart |
| [`tests/hw/usbport.py`](../tests/hw/usbport.py) | a USB port's power off and on, as if the plug were pulled |
| [`tests/hw/boottime.py`](../tests/hw/boottime.py) | the boot from the reset itself, timed by the PC on the Pi's serial line; with `-t`, other firmware on trial |
| [`tests/hw/midifuzz.py`](../tests/hw/midifuzz.py) | random and malformed MIDI through the serial parser |
| [`tests/hw/wavedemo.sh`](../tests/hw/wavedemo.sh) | the operator waves, by ear |
| [`tests/hw/filterbench.lua`](../tests/hw/filterbench.lua), [`screenbench.lua`](../tests/hw/screenbench.lua) | the cost of the TG filters and of the screen |

### Rules, so that the Pi stays reachable

- Never write `wpa_supplicant.conf`, `firmware/`, `cmdline.txt` or the network settings, never
  print the first, and keep Wi-Fi names and keys out of logs. `config.txt` only with the
  card's own backed up and put back.
- A kernel goes on the card only by `deploy.py try`, and after `test.sh light` has passed on its commit. QEMU has no
  Wi-Fi: a change to its driver is known to work only once `try` has passed.
- Settings changed for a test start from the card's own file, which is put back after. So
  are files left by a test: one in `SD:/lua/tests/` overrides the built-in test.
- One telnet client at a time.
- **A read-only card** (`boot.mode`) refuses every copy: `tools/deploy.py reboot normal` opens it
  for one boot. To try a mode, ask for it for one boot (`reboot iron` on the console): any
  reboot undoes it. **The lockdowns have no network: only ever `reboot lockdown 3`, with minutes,** never in the card's
  settings. The Pi is back by itself.
- **When the network is dead but the Pi is not,** serial MIDI still answers: the reboot SysEx is
  `F0 7D 4D 44 0A 00 F7`, and Lua code can be sent as SysEx ([`docs/using_lua.md`](../docs/using_lua.md)), its answer
  coming back the same way.

### What differs from QEMU

[`run-hw.sh`](../tests/hw/run-hw.sh) gives the Pi 8 TGs, as QEMU has, and puts the current tests, the example scripts and the
tests' start-up performance on the card first (`--no-upload`: not); the card's settings and
performance go back after. On a card refreshed from `tools/make-hw-sd.sh -t`'s image these tests
differ all the same, and pass their own checks but where said. Each value they hash was compared
with QEMU's (`HASH_TRACE=1`).

[`known.txt`](../tests/hw/known.txt) is the list of the tests that do not match for all that, each with its reason; `run-hw.sh` fails for the others only. A line there hides a test's
frozen output, not its checks: keep it short.

- **"Did not reach 'quit'"** may still be a pass: the Pi restarts before TCP sends the last line
  again. Look at the test's log, then at the uptime on the next test's `> reboot` line: about
  96 s means a restart at once, as after `quit`; some 15 s less, the watchdog after a hang.
- In a clone where the QEMU suite runs, give it a folder of its own (`QOUT=$PWD/qemu/out/pi`, as `tranches.txt` does): both write `test-NAME.log`.
- A card left from an older version fails many more: refresh it first.

The last run was on 27 December 2026, in one boot, of the kernel with Circle 51 and the card in RAM (6a31f2cd): 109 tests, and only those in `known.txt` differed.

## What the Pi 4 has shown (December 2026)

Its speed, latency and boot time are in [`performance.md`](performance.md); what has not been tried is in [`open.md`](open.md).

- **By ear** (I2S DAC and the headphone jack): the plate (before it was modulated) and Dattorro
  reverbs, the delay and the chorus, alone and together, play cleanly. Settings liked: Dattorro
  with the performance's reverb size 90, high damp 30, low pass 75, level 65, and
  `reverb.dattorro.size` 1.5, predelay 50; the delay at level 0.8, tone 10000, feedback 0.5; the
  chorus at level 0.6. A sustained voice hides the effects; an electric piano or a harp shows them.
- **Overnight:** Lua's memory steady, no faults. Every performance of a full card loads.
- **On a real monitor:** the splash (then on by default), the dashboard and its indicators.
- **`boot.mode`:** `readonly` and `iron` last through reboots and a crash with no block written to
  the card; telnet, FTP and serial MIDI each opened it for one boot. In `iron` a keyboard and a pad
  taken away came back. In `lockdown` and `headless-lockdown` notes, CCs, program changes, bend and RPNs on serial MIDI went through
  (by thru) and no SysEx did, with the network gone; one boot ended by itself after its 2 minutes, one by the reboot SysEx.
- **mDNS:** another host's claim answered with the animal's name in a second; the name back after a
  full reset; the services withdrawn before a reboot.
- **A display changed while running:** only ones that are not there; each said so, the sound
  went on.
- **A hostile network:** three minutes of [`netstorm.py`](../tests/hw/netstorm.py)'s clients, and over a million MIDI messages
  over RTP and UDP, some damaged: no restart, no sound lost, no note left on. An RTP client that
  vanishes is let go after its minute, with its notes.
- **USB errors:** a port's power cut under a keyboard and a gamepad, up to twice in a second,
  with MIDI streaming: each was set up again within a second or two.
- **Lua that will not stop** is ended at 10 s, and the sound goes on. **A panic with notes held:**
  a restart, its reason kept.
- **Sound at the edges:** 64 kHz (HDMI off, as it cannot carry it) and 192 kHz with chunks of 128;
  there, 213 System Resets in 15 s with chords held lost no buffer and left no note on.
- **Recording:** a loop of 14.5 minutes saved as 16-bit in about 45 s, on 512-byte clusters; one too
  large for the card refused, and kept.
