# Bug hunt guide

> **Read it** when asked for a bug hunt, or to brief a hunter; its list of what finds bugs, and what misleads, also serves whoever looks for one. For code that could be simpler: [`code-review.md`](code-review.md).
> **State:** a guide, drawn from the seven hunts of December 2026 (their tests: `hunt` to `hunt4`, `hunt5-AREA`).
> **In short:** the instrument must never crash, hang, go silent, boot-loop or lose work, whatever is done to it. Find first and fix nothing; then one list, by what a player would meet; then fix, each with a test that failed before.
> Our newest code is the worst. Never leave the Pi unusable.

**Parts:** [The goal](#the-goal), [The shape of a hunt](#the-shape-of-a-hunt), [What finds bugs](#what-finds-bugs),
[Classes of failure to try](#classes-of-failure-to-try), [The tools](#the-tools), [The hunters' brief](#the-hunters-brief).

The last hunt's harnesses are in `~/build/hunt-2026-12-26/work/`, to be copied and built on.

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
- Before that, `tests/test.sh light` has passed on its commit; a kernel that changes the boot has booted in QEMU too.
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
- **Then hunters that cut across the areas.** On 24 December 2026 three of them
  (concurrency; our patches to Circle; long uptimes and a new user's first hour) added 30
  findings to the ten area hunters' 155. A few were the same; most lay between two areas,
  each sound from the inside.
- **After a review, or beside one.** On 26 December 2026 a review of 21 readers had 233 findings, and a hunt that knew them all found 160 faults more, twelve of them halts or lost work: reading finds
  what is wrong in a file, running what is wrong between them. The same faults found by two hunters who did not know of each other (three that time) are certain.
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
- **Say what was looked at and found sound,** at the end of each report: the next hunt starts
  elsewhere.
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
- **Fixers in parallel** (nine on 24 December 2026, about 190 findings in an afternoon; twelve on the 27th, 390 in some three hours): each in a
  clone of its own, on one branch name, with a file saying which ids are done.
  - **Split by files, not by findings.** A list says who owns which files and which ids, and a script checks that each id has exactly one owner. What a fix needs
    in another's file is a few lines, named in the report.
  - The fixer reproduces the finding first: about one in seven of the proposed fixes that were tried was wrong or not enough ([`code-review.md`](code-review.md)).
  - Give a fault that several reports name to one fixer, and tell the others. Two wrote the same
    FatFs function, and two the same GPIO native.
  - Each needs its own scratch folder and a git identity; [`tools/clone-built.sh`](../tools/clone-built.sh) makes its clone.
  - Merge their commits into one integration clone as they come, and keep a copy of it (fetched into another clone: nothing is pushed).
    A hash that conflicts is made again at the end, never picked.
  - Builds and QEMU wait for a place ([`tools/slot.sh`](../tools/slot.sh), three on 8 cores). Even so timing tests failed for no fault, and only the run on an idle host at the end counts.
  - **What always conflicts:** `docs/changes.md` (`docs/changes.md merge=union` in `.git/info/attributes`, then read it through), the tables of the READMEs (row by row), the
    hashes (take either, keep a list, make them again at the end).
- **Nothing in a clone changes while a suite runs there,** sources included: the SD card tests
  compare the tree with the kernel.
- **A regression test,** `tests/lua/huntN-AREA.lua`, run on the device as `test huntN-AREA`, which checks each fault as it would have shown; its header lists what each section checks. Its checks go through
  [`tests.check`](../tests/lua/check.lua), with no hash to freeze ([`tests/README.md`](../tests/README.md#adding-a-test)). See each fail against the unfixed code: a regression test that never failed proves nothing.
- **All of it tested.** `light` after each commit, `medium` for the merge into main ([`testing.md`](testing.md#the-tranches)). Fixes touch the whole system, so run the QEMU suites of all that they touched as well, by name:
  `medium` has none. The whole QEMU run is the next release's. Re-freeze a hash only after checking the diff. Bisect if a batch fails.
- **The hardware.** Build for the hardware, install on .233 with `deploy.py try`, and run
  the hardware tests for what changed. Repeat a flaky reproduction several times.

### 5. Report

At the end, report:
- how many bugs were found and fixed, by severity;
- the worst ones, in plain words;
- what is left, and why;
- the design questions for the user;
- the performance results, measured before and after.

Record the lasting parts: what is left and the design questions in [`open.md`](open.md), the
measurements in [`performance.md`](performance.md), the hunt itself in a line or two of [`history.md`](history.md).

## What finds bugs

What worked, with what each found on 24 December 2026.

**Where to look**

- **Our newest code first, and the last hunt's fixes above all.** The worst faults were
  ours, and days old at most: a USB fix that halted the Pi at a USB MIDI keyboard's first
  message, an FTP time limit that left a half-closed listener to halt it, a tidying that
  left out every display's start sequence. Read a fix as harshly as the fault it was for.
- **What happens after the failure.** Detecting an error is usually right; the recovery has
  often never run. For each error path, follow the next three steps: is it asked again, can
  that work, who still holds a pointer to what went? Then do it 300 times: a request lost at
  each unplug would have halted the Pi at about the 250th.
- **Every `assert` and panic, as a list.** For each, ask who supplies the value. If it is a device,
  a packet, a file or a setting, it is a halt waiting for bad luck. Circle is written for hardware
  that works.
- **Every wait, as a list:** what ends it if the other side never answers? Look at the order too: a
  full reset waited for the Wi-Fi chip before it silenced the notes.
- **A table of who resets what.** Each piece of state against panic, System Reset, performance
  load, script unload, full reset and restart. The empty cells are the bugs (Hold, sostenuto, the
  lower key of a mono TG, half the TG settings after a full reset).
- **All that is shared, and all that can be cut in between,** is marked: `tools/shared.py` lists it (some 160 lines), with the guard, or what a cut leaves. Try to break each line's promise, on all of its sides.
- **Two owners of one thing:** a pin, a lock, a global, a file's temporary name, an error stack.
  Search for each and count who writes it.
- **Limits in combination.** Each setting was checked by itself; the halts came from pairs (a sample
  rate and HDMI, a clock rate and a watchdog's time, a memory reserve and the Pi's size).

**How to look**

- **Run the real code against a made-up world.** The best evidence came from compiling the actual
  source on the host against a stand-in for what is beyond it: a USB controller, a lossy network, a
  card, a Pi that boots again and again (a process a boot, its RAM and card kept in files). QEMU
  has few faults to offer; a stand-in has any you like. Keep it as a host test (`xhci`, `tcpip`,
  `fatfs`, `bootguard`).
- **Try every moment, not a random one.** Cut the power at each sector write in turn; reset at each
  yield. A window of milliseconds is found at once (a full reset during an FTP transfer to a USB
  drive halted at 45 of 60 moments).
- **Ask for a law, not for a crash.** The best finds of 26 December came from things that must be equal, tried on some 1,800 random sessions:
  - saved, and loaded into a fresh instrument: the same state, and the same sound;
  - A loaded and then B: the same as B alone (what does A leave behind?);
  - each change undone: exactly what was before; redone: what was after;
  - there and back (mute, volume, transpose, another synth): as if nothing had been;
  - every way to one value (CC, NRPN, OSC, menu, script) gives the same;
  - what Lua thinks a parameter is, and what the engine has;
  - nothing held: silence, and every voice free;
  - the quick way and the slow way: the same bits. One synth core and another: the same notes obeyed.
- **The whole instrument on the host.** The real Lua on the real engine, a folder as the card and a clock that only the sound moves, needs no boot and no QEMU, so that hundreds of sessions can be
  compared ([`tests/host/menus`](../tests/host/menus/) and [`tests/host/perfs`](../tests/host/perfs/) are smaller ones of the kind).
- **Fail each step in turn.** The n-th transfer, sector, allocation or packet fails, for every n: then the ordinary thing is done again. A keyboard's set-up had 21 moments, and at 11 it was lost.
- **Fuzz against a model, not for crashes.** Keep the notes that should sound beside those that do:
  after everything is let go, nothing may be down. Add slow changes to the mix (a channel, a map, a
  pedal, a device), as the bugs are in what changes while a key is held.
- **Clients that behave badly in ordinary ways:** connect and leave at once, stop reading,
  die half way, come back late. Several kinds at once halted the Pi five times in a couple
  of minutes, one of them through our own patch. [`tests/hw/netstorm.py`](../tests/hw/netstorm.py) is those clients.
- **Be a person.** A new user editing a setting on a PC, 20 seconds a try; a card with no LCD; a
  first bank that fills up; a value typed with curly quotes. No fuzz finds a message that is
  missing, or work that is lost by doing the obvious thing.
- **Be a week.** Clocks that wrap (71.6 minutes in microseconds), sockets nobody reads, tables that
  grow at each reload. To tell a leak from a high-water mark, run the same load several times:
  a leak goes on falling, the other stops.
- **An hour of the endurance run, with files** ([`tests/hw/endurance.py`](../tests/hw/endurance.py) `-f -r`), belongs to each hunt: it showed the card's pause, which no test on the host can.
- **Break the hardware from software.** On the Pi, [`tests/hw/usbport.py`](../tests/hw/usbport.py) switches a USB
  port's power off and on; send serial MIDI at the wrong baud rate; kill a client with notes
  held. In QEMU, [`tests/usbmididev.py`](../tests/usbmididev.py) is a USB keyboard that fails on request.
- **Try what the documents say.** Each promise is a test: "Undo brings them back" did not.

**What misleads**

- **A quiet result from the wrong place.** QEMU has no Wi-Fi, no sound DMA and a Pi 3's USB. A fix
  that passed everything there kept the Pi off its network. List what QEMU cannot show, and take
  each such change to the Pi as soon as it compiles, not at the end.
- **A busy host.** With nine fixers building, tests that watch the clock failed for no
  fault. Run the same test on the code from before: if that fails as well, it is the load.
  Decide on an idle host.
- **"Passed" from a test that cannot fail.** Put the fault back, or a new one, and see it caught. Of 21 faults put into the notes' shared code, the tests saw 3.
- **A difference that is expected.** After a merge, look at each changed hash's cause before
  it is frozen. Six tests failed in the merged suite, each for a change made on purpose; but
  one of those, scripts no longer sharing globals, is something users will meet, and had to
  be in [`docs/changes.md`](../docs/changes.md).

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

- **QEMU:** [`tests/run-fuzz.sh`](../tests/run-fuzz.sh) fuzzes four ways:
  - with no argument: menu keys, MIDI and actions;
  - `notes`: notes while all under them changes, against a model of what is held; what hangs is made short;
  - `api`: console commands, settings, OSC, damaged files, SysEx;
  - `ui`: the HDMI screen's UI.

  `--host [--san]` runs them in the host kernel, 15 to 40 times as fast, and with the sanitizers: hours of fuzz in minutes. Its first long runs
  (December 2026) found what QEMU's 60 s never had: a NaN taken as a GPIO pin or an encoder's slot, an encoder count that held the main loop, a DX7 voice
  let go that was never set up, and two faults of the fuzz itself (a System Reset from OSC that stopped it unseen after 11 s, a reboot it could send).
  Later the same day, with seeds that replay: an OSC float or double that is a NaN with a payload crashed the kernel (LuaJIT does not
  canonicalize a double read through the FFI, and with GC64 its bits were taken for a pointer: `lj_ffh_tonumber`). Seen twice in 3000 s
  runs of fuzzapi, then replayed from seed 27299 with each step logged (`run-fuzz.sh ... api 1400 27299 nil 300000`): the last step was the packet.

  `tests/run-all.sh NAME` runs single tests. `qemu/run.sh -t` gives a time limit.
- **The Pi:** the tools and the rules are [`testing.md`](testing.md#hardware-tests-a-pi-4)'s. For a hunt above all [`midifuzz.py`](../tests/hw/midifuzz.py), [`netstorm.py`](../tests/hw/netstorm.py) (badly behaved network clients),
  [`usbport.py`](../tests/hw/usbport.py) (a USB port off and on), the console's `lua CODE`, and `run-hw.sh NAME`.
  - **When its network is dead,** serial MIDI still answers: the reboot SysEx, and Lua sent as
    SysEx. Check that this works before the first risky test, not after.
- **The console's watchdog stops any command that runs for more than a second.** Split long
  probes into lines with `wait`.
- **QEMU must end,** and nothing else runs in a clone while its suite does ([`agents.md`](agents.md#shells-and-background-work), Shells; Tests that mislead).
- **After a hang or reboot on the Pi,** check that it came back: the console answers, the
  build is the one you installed, and the settings are the ones it had. The run-hw tests
  put the settings back; ad-hoc probes must do it themselves.

## The hunters' brief

Adapt this. The tree is read-only for hunters, and a suite may be using it.

> Project: MiniDexed, a bare-metal Raspberry Pi FM synth on Circle, converted so that
> everything not at audio rate is LuaJIT. The source tree is TREE, and it is read-only for
> you: `src/` holds the C++, `src/lua/` the Lua, and `src/patches/` our patches to Circle
> and LuaJIT, `src/cores/` the synths. Lua reaches C++ through the FFI natives in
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
> Write each finding down as you go. End with what you looked at and found sound, and what you
> did not get to: that is where the next one starts.
>
> Your final message: the count, and the top five.
