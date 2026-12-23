# Bug hunt guide

How to run a bug hunt on this project, drawn from the five hunts of December 2026 (tests
`hunt`, `hunt2`, `hunt3`, `hunt4`, and the night of 2026-12-21, whose notes are in
`~/build/hunt-2026-12-21/`). A bug hunt is not a code review (`code-review.md`): it looks
for behaviour that goes wrong, not for code that could be simpler.

## The goal

This is a performance instrument. **It must never crash, hang, go silent, boot-loop or lose
the user's data, even under unreasonable provocation**, and a MIDI panic must always bring
it back to normal. The audio must keep going and keep sounding right while everything else
misbehaves. A hunt flushes out the ways this can fail, reproduces them, and then fixes them.

Assume, as the user's requests have:
- **Any outside source can fail at any moment, or send garbage:** MIDI (serial, USB, RTP,
  UDP), SysEx, the network (FTP, telnet, OSC, mDNS), the SD card (full, missing, slow,
  corrupt files, power lost mid-write), USB devices (unplugged, failing transfers, a card
  reader with no card), I2C and SPI devices, the PC keyboard, and the settings and data
  files.
- **The user does unlikely things at bad moments:** mashing buttons, holding keys, turning
  an encoder fast, saving during a save, unplugging during a write, menus with no items,
  one TG or the most TGs, extreme settings.
- **Scripts misbehave:** errors, endless loops, huge allocations, NaNs, wrong types,
  globals.

Security is not a concern. Performance is: glitches, stalls and anything that makes
behaviour hard to explain all count as bugs. A hunt sometimes comes with a performance task
(boot time, synthesis speed). Do that as its own stream and report it separately.

## The shape of a hunt

Hunts usually run unsupervised overnight, for several hours. **Don't stop to ask for
confirmation:** keep going until there is nothing useful left to find. Questions only the
user can answer go on a list for the morning.

**Never leave the Pi unusable.** Nobody can power-cycle .233 while the user is away.
- Install a kernel only with `tools/deploy.py try`, which boots it once on trial first.
- Boot every kernel in QEMU before it goes to the Pi.
- Remove the test files left on its card afterwards. A file in `SD:/lua/tests/` overrides
  the built-in test.

### 1. Plan

Write a plan before you start: a wishlist of what to attack, by area and by class of
failure (the list below). If the work might outlast the context, keep a resume note beside
the plan, saying where things stand and what comes next. Keep the hunt's notes (the plan,
the hunters' reports, the fix list) somewhere durable, such as `~/build/hunt-DATE/`: the
scratchpad can be cleared by a reboot.

### 2. Hunt: find, don't fix

The latest preference: **iterate fast, find bugs and build a fix list. Fix nothing until
the hunt is over.** Don't let full test suites slow the hunt down.

- **Hunters in parallel, by area.** Areas used before: the engine and the Lua runtime;
  files and the SD card; MIDI; the network; the UI; devices (USB, sound, displays); the
  screen; the docs against the code. Every hunter gets the same brief (below). After the
  first round, a second round goes into new areas with the list of what is already known,
  so nothing is found twice.
- **Hunters are read-only on the tree.** They write host harnesses in their own scratch
  folders and run them there:
  - g++ for C++ pieces taken out or included;
  - the host LuaJIT (`src/luajit-host/src/luajit`) for Lua modules, with `native` stubbed.

  A crash or wrong result reproduced on the host is the best evidence. Hunters don't run
  QEMU or touch the Pi.
- **The main session reproduces the findings** in QEMU and on the Pi, and hunts there
  itself. Mark what the Pi reproduced as HW-confirmed.
- **Be skeptical.** Read the callers before claiming a check is missing: it may be done
  further up. Mark each finding CONFIRMED (reproduced, or certain from the code with the
  path quoted) or PLAUSIBLE.
- **Fuzz intelligently:** weight the input toward what is new or fragile, and mix
  malformed input in with valid input. Random noise alone is not enough.

### 3. The fix list

Put every finding into one `FIXLIST.md`, with an id, a line saying what goes wrong, and the
fix proposed. Triage it:
- **P0:** a halt, hang, boot loop or data loss;
- **P1:** wrong behaviour a player would meet;
- **P2:** minor.

A hunter's halt, hang or corruption is usually P0, and its "wrong" P1, but triage by what
a player would meet: a halt that needs a malformed packet from the LAN still outranks a
wrong label.

Mark the HW-confirmed findings. Put design questions (where the fix is a choice the user
should make) in a section of their own. As the fixes land, keep a STATUS section and one
LEFT line of what remains.

### 4. Fix

- **Order.** Work in priority order, P0 first, and fix regressions from the hunt's own
  changes before anything else.
- **Commits.** One commit per coherent fix, each with its targeted tests (the host tests
  and the QEMU tests for what changed). Group related fixes into one commit message, for
  example "Network and MIDI: fixes from the bug hunt".
- **A regression test.** Write `tests/lua/huntN.lua`, run on the device as `test huntN`,
  which checks each fault as it would have shown. Its header lists what each section
  checks. Freeze its hash in `tests/expected/` and add it to the suite. Where it can, run
  each check against the unfixed code first and see it fail: a regression test that never
  failed proves nothing.
- **Full testing.** Fixes touch the whole system, so a hunt is one of the times the full
  QEMU suite and the host tests are run: once before the merge into main, and again after
  any re-freeze. Re-freeze a hash only after checking the diff. Bisect if a batch fails.
- **The hardware.** Build for the hardware, install on .233 with `deploy.py try`, and run
  the hardware tests for what changed. Repeat a flaky reproduction several times.

### 5. Report

At the end, report:
- how many bugs were found and fixed, by severity;
- the worst ones, in plain words;
- what is left, and why;
- the design questions for the user;
- the performance results, measured before and after.

Record the lasting parts: what is left and the design questions in `open.md`, the
measurements in `performance.md`, the hunt itself in a line or two of `history.md`.

## Classes of failure to try

- Crashes, asserts and halts. Circle's `assert` and panic stop the whole system.
- Hangs: a Lua loop or pattern stuck in C, a busy wait without a watchdog kick, a lock held
  over a slow call.
- Reads or writes out of bounds; FFI buffers sized at load and resized later.
- Memory that grows without bound: per-error tables, sockets, queues, rings.
- Integer overflow and wrap: clock ticks, sizes, counts, MIDI 14-bit values.
- Missing range checks on values from MIDI, SysEx, the network, files and Lua: NaN,
  infinity, negative numbers, huge numbers, the wrong type, cyclic tables.
- Races between cores. Core 0 runs Lua and the UI; the others run the TGs and audio.
- State that a panic, reset or reload does not restore: hanging notes, delayed events,
  latched effects, script sockets, watchdog settings.
- Corrupt, cut-short, empty or huge input files; a module on the card that replaces a
  built-in.
- Power lost mid-write; the card full or missing; a USB drive pulled mid-save.
- Devices missing, slow or unplugged; a sound device that fails to start.
- Boot: slow steps, the boot watchdog, the fallback levels, boot commands that loop.
- Plain logic bugs: off by one, wrong units, wrong defaults, dead code that should run.

## The tools

- **QEMU:** `tests/run-fuzz.sh` fuzzes three ways:
  - with no argument: menu keys, MIDI and actions;
  - `api`: console commands, settings, OSC, damaged files, SysEx;
  - `ui`: the HDMI screen's UI.

  `tests/run-all.sh NAME` runs single tests. `qemu/run.sh -t` gives a time limit.
- **The Pi:**
  - `tests/hw/midifuzz.py` sends MIDI fuzz through the telnet console's `raw` command.
  - `tools/hwconsole.py` and the console's `lua <code>` run code on the device.
  - `tools/lua-sysex.py` sends scripts by SysEx.
  - `tests/hw/run-hw.sh NAME` runs a test on the device.
  - `tests/hw/load.sh` and the benches measure performance.
  - FTP for the card. Close the connection without `QUIT`: a kernel from before
    the review of 23 December 2026 reboots on it (`testing.md`). Never print or overwrite
    `wpa_supplicant.conf`, and keep Wi-Fi names and keys out of logs.
  - Telnet takes one client at a time: close one session before opening another.
- **The console's watchdog stops any command that runs for more than a second.** Split long
  probes into lines with `wait`.
- **QEMU must end.** Run every QEMU test under a time limit and kill a hung one by its
  PID, never with a `pkill -f` pattern that can match your own shell. Never run QEMU,
  `make-sd.sh` or a build in a clone while a suite runs there.
- **After a hang or reboot on the Pi,** check that it came back: the console answers, the
  build is the one you installed, and the settings are the ones it had. The run-hw tests
  put the settings back; ad-hoc probes must do it themselves.

## The hunters' brief

Adapt this. The tree is read-only for hunters, and a suite may be using it.

> Project: MiniDexed, a bare-metal Raspberry Pi FM synth on Circle, converted so that
> everything not at audio rate is LuaJIT. The source tree is TREE, and it is read-only for
> you: `src/` holds the C++, `src/lua/` the Lua, and `src/patches/` our patches to Circle,
> Synth_Dexed and LuaJIT. Lua reaches C++ through the FFI natives in
> `src/lua_support/luaapi.h`.
>
> Your area: AREA. FIND bugs; do not fix them. [The goal and the classes of failure, from
> this guide.] Already known, so don't report these again: KNOWN.
>
> Rules: edit nothing in any repo. Don't run QEMU, make or the suites, and don't contact
> the network or the Pi. Write host harnesses in SCRATCH/AREA/ and run them there (g++; the
> host LuaJIT with `package.path` set to `src/lua` and `native` stubbed). Read the callers
> before claiming a check is missing. Mark each finding CONFIRMED or PLAUSIBLE.
>
> Output: SCRATCH/AREA.md, most severe first. For each finding, give:
> - an id;
> - file:line;
> - its severity (halt, hang, corruption, wrong or minor);
> - the exact input or user action that triggers it;
> - the consequence;
> - the evidence;
> - an idea for reproducing it in QEMU or on the Pi.
>
> Your final message: the count, and the top five.
