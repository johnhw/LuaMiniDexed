# For agents working on this

> **Read it** before your first edit, whatever you change; [`README.md`](README.md) then says which note is about your subject.
> **State:** binding. Every trap here happened, most more than once, in December 2026.
> **In short:** never push; keep the real Pi reachable (`tools/deploy.py try` only); one job, one clone, one kernel, each with its own tools; `tests/test.sh light` after every
> commit, `medium` after a run of them or a merge, `full` for a tagged release alone; the Lua is inside the kernel, so build after an edit; stop only what you started; say what was not tested.

**Parts:** [Before the first edit](#before-the-first-edit), [The rules](#the-rules), [The working loop](#the-working-loop),
[Adding hardware](#adding-hardware), [Faults that keep coming back](#faults-that-keep-coming-back), [Traps](#traps), [Working with other agents](#working-with-other-agents), [Reporting](#reporting).

## Before the first edit

1. Read [`claude.md`](../claude.md), [`coding.md`](coding.md), and the index's row for your change.
   On a computer new to you, or new: `tools/check-setup.sh` first ([`build.md`](build.md#one-time-setup)); a test that fails for want of a tool says so in other words.
2. Find where the code runs. **Lua** ([`src/lua/`](../src/lua/)) decides; **C++** makes sound and drives hardware;
   a **synth core** (a folder in [`src/cores/`](../src/cores/)) is reached only through `require "cores"` and
   `CToneGenerator`. If a user might want to change it, it belongs in Lua.
3. Read the module's header, then its callers. The header is its documentation, and is kept true.
4. Look in [`open.md`](open.md) and [`design.md`](design.md#decisions-taken) (Decisions taken): it may be known, or decided.

## The rules

- **Never push, and never publish a release.** The user does. Commit locally, often, each commit
  working. For a pull request, [`CONTRIBUTING.md`](../CONTRIBUTING.md) says what differs, and its form must be followed.
- **The real Pi must stay reachable.** Often nobody is there to power-cycle it. [`testing.md`](testing.md#rules-so-that-the-pi-stays-reachable) (Rules)
  is binding: a new kernel goes on only by `tools/deploy.py try`, after `test.sh light` has passed on its commit; never
  touch `wpa_supplicant.conf`, `firmware/`, `cmdline.txt` or the network settings.
- **It is an instrument.** A fault may cost a feature, never the sound, a held note or the way back.
  Ask of each change what a player hears if it fails.
- **A sound people have saved does not change.** Defaults, names and kinds in performance files are
  promises once released ([`coding.md`](coding.md#settings), Settings). A new behaviour is a new setting.
- **Submodules change only by a diff** in [`src/patches/`](../src/patches/) (made by [`tools/patches.sh`](../tools/patches.sh)), or in a synth core's `patches/`, with its reason and its row in [`upstream_patches.md`](upstream_patches.md).
- **The tests are in [tranches](testing.md#the-tranches), always in this order,** and all that one finds is mended before the next: light after every commit, medium after a run of them or a merge, the others for a tagged release only.
- **Stop only what you started,** by its PID or task id.
- When asked a question, answer it before changing anything. When told to stop, stop.

## The working loop

```
edit, in a clone on a Linux file system          (build.md, Where to build)
src/luajit-host/src/luajit -e 'assert(loadfile("src/lua/X.lua"))'    # it parses
tests/host/run.sh luasyntax lualint NAME...      # seconds; no kernel needed
tests/run-all.sh --host [NAME...]                # the in-kernel tests and suites, here: all in a minute; it builds by itself
tests/run-all.sh --host --san [NAME...]          # ... after a change to C++: the memory checked
qemu/build.sh && tests/run-all.sh NAME...        # what the host cannot show (tests/hostkernel/README.md): cores, interrupts, drivers
tools/lint.sh FILE.cpp                           # after a change to C++: seconds a file
git diff, then git add PATHS, git commit
tests/test.sh                                    # light: 5 minutes. Mend what it finds in the next commit
tests/test.sh medium                             # as the last of a run of commits, or after a merge: 15 minutes more, with the Pi
```

After a **new feature** (not a review, a fix or a refactoring), before it is reported done: the review of what was
awkward in making it, [`feature-review.md`](feature-review.md), in the same report.

- **To see it work,** not only pass: `qemu/run.sh -t 30`, the console's `lua CODE`,
  [`qemu/screenshot.sh`](../qemu/screenshot.sh) for the screen (show the user the picture after a change to it),
  [`tools/render/`](../tools/render/) for a sound without a Pi.
- **On the Pi,** a Lua change needs no kernel: `tools/deploy.py lua FILE`, or [`tools/live.py`](../tools/live.py) for a
  script. Remove the copy afterwards: it hides the built-in module of every later kernel that finds
  it edited.
- **Adding hardware?** Follow the [hardware checklist](#adding-hardware), including a basic host simulation where reasonable.
- **Prove a new test.** Put the fault back and see it fail. Many here passed on the broken code at
  first.
- **A bug fixed** gets a test that failed before; a decision gets a line in the subject's note, in
  the same commit.

## Adding hardware

Use the parts that apply to the device. For a worked example follow
[`display.segments`](../docs/segments.md) from the settings to the [host panel](../tests/hostkernel/README.md).

- [ ] **Choose the boundary.** Keep policy and presentation in Lua. Check the existing
  [GPIO](../src/lua/gpio.lua), [I2C](../src/lua/i2c.lua) and [SPI](../src/lua/spi.lua)
  interfaces before adding a native. Keep waits bounded and off the audio path.
- [ ] **Define the settings.** Give existing cards safe defaults in [the schema](../src/lua/configschema.lua).
  Check types, ranges and combinations in [config.lua](../src/lua/config.lua), including
  multiple devices. Check [boot modes](../src/lua/bootmodes.lua), board presets and safe boots.
  Run `src/luajit-host/src/luajit tools/generate.lua` after schema changes and read the diff.
- [ ] **Reserve pins and addresses.** Account for every pin and bus address even when this
  is the only device on the bus. Check collisions with other devices, controls and LEDs.
  In [pinguard](../src/lua/pinguard.lua), check which outputs need protection before use
  and which shared lines need bus recovery. Test with and without the device configured.
- [ ] **Handle the lifetime.** Connect startup and reset in [main.lua](../src/lua/main.lua).
  Decide which settings apply live (`config.on_change`). On removal or script unload,
  release only the owner's resources. Test a missing or slow device, failed transfers,
  retry and recovery while playing. Avoid repeated warnings for the same outage.
- [ ] **Check the wiring with the user.** In [pinsafe](../src/lua/pinsafe/README.md),
  cover the survey, advice, report and walkthrough where useful. An address alone does
  not identify a chip. Confirm before trying commands on an unknown device. Check that
  skipping or stopping restores the previous settings and that Keep survives a restart.
- [ ] **Simulate and test.** Where reasonable add a basic [host kernel simulation](../tests/hostkernel/README.md).
  Exercise the real driver through its bus or pins. Model only what the tests need.
  Share wiring data where useful, but verify against independent expected bytes or
  visible results. Break the mapping once and check that the test catches it.
  For the panel and wiring, useful checks include `tests/host/run.sh pinsafe bootmodes`,
  `tests/run-all.sh --host --san panel` and `qemu/build.sh && tests/run-all.sh pinguard run-pinsafe`.
- [ ] **Document and verify.** Give wiring, voltage requirements, a minimal configuration
  and troubleshooting in [the user docs](../docs/README.md). Update the
  [small display guide](../docs/lcd_guide.md) for new prompts. Check `doclists`,
  `docsamples` and `generated`. Follow [the working loop](#the-working-loop) and
  [Pi rules](testing.md#rules-so-that-the-pi-stays-reachable). Report separately
  what passed in simulation and what still needs a real device.

## Faults that keep coming back

What the 390 findings of 26 December 2026 had in common. Look for these in your own change first; and when you find one, **look for its twins**: nearly each
was there two or three times (Save over an unreadable performance, then the same in MIDI learn's file and the venue EQ's).

| The pattern | As it was met | So |
|---|---|---|
| What could not be read is taken for empty, and the next save writes that | a bracket missing in `performance.lua`: Save replaced it with the defaults | tell "not there" from "not read" (`lfs.absent (path)`: `lfs.attributes` gives nil for both); the second is never written over |
| A state taken or put back in parts, at different moments | a load undone brought the sound back, but not its scripts, its name, or the TGs this Pi does not play: then Save | one function takes the whole, one puts it back, and a test compares the whole |
| Success is said before the work is done, or without a look | "Saved", "installed", "File renamed", "stored there": each was false | the word comes from the end of the job; what was written is read back where it matters |
| Something shared is cleared, whoever has it | a panel that went took the PC keyboard from the walkthrough: nobody could answer it | what is given away has an owner, and only the owner's going frees it (a list, not one variable) |
| One of several ways in was mended | a panic over MIDI ended the arpeggio; the panic button did not | list every way to ask for it (MIDI, button, OSC, menu, script, reset) and let all go through one function |
| Each value is in its range, and together they are not | an LFO on a filter's cutoff with resonance, all as the menus allow: 600,000 times full scale | fuzz settings with modulation on them, and look at the output's level |
| A device, a packet or a file supplies the value of an `assert` | a key down as a keyboard is plugged in; one line in `wpa_supplicant.conf`; a baud rate | an `assert` is for our own mistakes. All else is refused, with a word |
| It is retried never, or for ever | a USB device whose set-up lost one transfer was gone until replugged; a script that caught its own stop restarted the Pi for ever | say what tries again, how often, and what is left at the end |
| The failure is handled, and what comes after it is not | a card that refused one write: no file could be read any more | in the test, fail one step and then do ordinary things |
| A conversion written twice | an OSC fader reached 2 of 15 choices; the venue EQ jumped by the way it was moved | one function there and back, and a test that every way in gives the same value |
| What another put there since is written over, or gone by | a performance sent by FTP while another played: Overwrite and Undo put the old one back over it; a full card emptied `performance.lua` | before a save, read what is there now and compare it with what was loaded (`performance.lua`'s own_file); write beside it, then replace |
| "Stopped" and "gone" are taken for one | a sequencer's Stop, and a clock that was lost, ended loops, cues and sequences for good, or started them off the bar | for each thing in time, say what it does at Start, Stop, Continue, a jump, and a clock that goes on after Stop or never comes back; test it with each |
| Another thing's time is taken for one's own | the boot guard wrote to the card from the main loop while FTP was in a write: 2.7 s without notes | ask of each call in the main loop whom it may wait for |

## Traps

### "My change does nothing"

- **A synth's own host tests (`tests/host/CORE`) are in medium, not in light.** After a change to what all cores are made with (`src/audio/tg.h`, `tgbase.h`, `tgnotes.h`): `tests/host/run.sh -j 4 @cores`, else they may not even compile for days (1 January 2027: six of them).
- **The Lua is inside the kernel.** After an edit in [`src/lua/`](../src/lua/) run [`qemu/build.sh`](../qemu/build.sh);
  [`qemu/make-sd.sh`](../qemu/make-sd.sh) alone tests the old code. This is the commonest mistake of all. ([`tests/lua/`](../tests/lua/) is
  on the card: there `make-sd.sh`, which [`run-all.sh`](../tests/run-all.sh) does itself, is enough.) Every suite in QEMU refuses
  a kernel older than the Lua or C++ in `src/`, and names what is newer ([`qemu/fresh.sh`](../qemu/fresh.sh); `STALE_OK=1`, and `run.sh`, only say so); `--host` builds its own.
- **A generated file nobody made again.** After a change to the effects' or the settings' tables, or a merge: [`tools/generate.lua`](../tools/generate.lua), and
  [`patch_editor/wasm/build.sh`](../patch_editor/wasm/build.sh) after one to the engine. Read the diff: a generator that no longer understood its source once left two settings out without a word.
- **On the Pi, modules are indexed as Lua starts:** `put` a file, then `reset` on the console.
- **The wrong kernel, or the wrong clone:** [below](#clones-and-kernels).
- **`try` tells builds apart by `git describe` and the synth cores in them,** which it reads from the image: commit before building, or it refuses.
- **The wrong synth core.** `make` builds `dexed` unless `SYNTH_CORE` says otherwise;
  the first line of `src/cores/cores.h` names those of the last build. The DX7's tests fail on another core.
- **After the full tranche, no QEMU kernel:** its last row builds the Pi kernels in the same clone, and `src/kernel8.img` goes. A QEMU test run
  alone then says "QEMU printed nothing": `qemu/build.sh` first.
- **A build of old objects:** after a header is moved or deleted, `make` stops at a stale `.d` file
  naming it. Delete the `.d` and `.o` files that do, not the tree.
- **`make` that never ends** was once `make` beginning again for ever: a file that the Makefile writes as it is read never matched what it was compared
  with (a space at its end). It stops now after five times, and says so. What a Makefile writes, write only when it differs, and compare what comes back from the file.

### Clones and kernels

In December 2026 a kernel of another clone was tested, or installed, at least five times, and its results believed for a while. The rule: **one job, one clone, one kernel, and the tools of that clone.**

- **Run each script from the clone it is for:** `~/build/X/tools/deploy.py`, `~/build/X/tests/hw/run-hw.sh`. They go by the clone that they are in, not by the folder you stand in, and no other clone is a default.
- **A Pi's kernel is built in the clone itself:** `cd ~/build/X && tools/build-hw-all.sh "$PWD" 4`, then `tools/deploy.py try`. Given another clone, `build-hw-all.sh` first copies this tree into it.
- **What refuses:** `deploy.py` a kernel that is of another commit than its own clone's (`--any`), and `run-hw.sh` a Pi that runs one (`ANY_BUILD=1`). If one of these stops you, it is
  most likely right. Commit, build, install, test: in that order, and again after each commit that changes the kernel.
- **Which is it?** `tools/deploy.py build FILE...` for an image; the console's `lua print(require("buildinfo").describe)` for what runs. Dozens of failures at once, or a new function that "is nil", are an
  old kernel until shown otherwise.
- **A new clone** is made with [`tools/clone-built.sh`](../tools/clone-built.sh) `FROM TO BRANCH`: seconds, and nothing is built again. After a plain `cp -a` the builds put the paths right themselves
  (`circle_own_paths`; the host kernel starts afresh): without that they emptied the original's C library, or compiled against its headers.
- **Know what each is for.** Name a clone after its job (`~/build/w-usbaudio`), its branch the same, and delete it when its branch is merged. `~/build/MiniDexed` is for releases.
- **Simulated Pis (`sim.sh`) are started some seconds apart:** each makes `cores.h` again, and four at once in one clone undid each other's build.
- **The Pi is one, too:** one run at a time. A run that was cut short leaves a test's settings on the card: the first line of its `minidexed.lua` says so, and where the card's own are.

### Tests that mislead

- **A busy computer fails tests that watch the clock.** Don't build, fuzz or render while a suite
  runs. A failure in `debug`, `boot`, `watchdog`, `record`, `screen` or `screenfault`: run it alone
  before looking for a cause ([`open.md`](open.md) has the list). One that also fails alone, or on the code
  from before, is real.
- **"Flaky" is a guess until shown.** Twice it was a real bug: a panic applied out of order, and a
  freeze behind fuzz runs that "did not reach quit". Run it ten times, alone, on both versions.
- **One clone, one job.** The suite, ad-hoc QEMU, builds and syncs share `qemu/out` and the objects. Edit nothing in a clone while its suite runs.
- **A test that passes only on a busy host proves as little** as one that fails there. One passed for its author, with eleven others building, and never on an idle computer.
- **A pass says what was tested.** 69 of 69 host tests passed on the code in which the review and the hunt of 26 December 2026 then found 390 things to mend, eighteen of them halts or lost work.
- **An old log looks like a new result.** `ALL PASSED` at the end of a log may be yesterday's. A
  suite is over when its process has ended with status 0.
- **A frozen hash is evidence.** Before `FREEZE=1`, explain every difference. To show that a hash
  changed only for your new setting, take the setting out and get the old hash. After it,
  look at `git status`: freezing a suite rewrites its other files too, and an empty one was once compared for a
  week.
- **A frozen list can lose a part unseen.** The menus' walk was frozen with all of Edit Voice missing, as an item before it had a new name: `diff` the old and the new, and explain
  each line that went, not only those that came.
- **A name in a menu is in many tests:** the walks (`tests/gen-menu-tests.py`, `tests/host/menus/`), `tests/lua/`, and each synth core's (`tests/core-*.sh`), which light does not run. After
  renaming an item or its unit: `for c in dexed pad sid ...; do SYNTH_CORE=$c tests/run-core.sh --host; done`, too.
- **"did not pass", with no failed check in its log,** is a test that ran out of time: the limits are in `tests/lib.sh` (inkernel_limit). A Pi plays in real time: one that passes here in a minute can take two there.
- **Never hash what varies:** addresses, random names, times, the unit's name, floats from a race
  with the audio core, the card's contents. Hash pass or fail.
- **What a harness puts to rest, it hides.** One rested the filters before it listened, and so missed that a DX7's volume took five seconds to come: found by hand.
- **A stand-in goes old.** A host test's copy of a Circle class stops compiling, or worse still compiles, when a patch changes the real one. Compile the real file
  and make up only what is beyond it (the registers, the wire, the card).
- **Let things settle.** Voices, polyphony and effects take effect at the next audio chunk, and a
  performance load is a job of many passes. A note struck between a voice's load and the next chunk
  loses its attack. Wait for the state, with a time limit, not for a number of milliseconds.
- **QEMU has 8 TGs in its tests, a Pi 3's USB, buttons that read as pressed, no sound DMA and no
  Wi-Fi.** A fix to a driver that passes there has not been tested. A real sound device hangs it:
  `sound.device = "null"`.
- **`command | tail` hides the exit status.** Redirect to a file and look at `$?`.

### Lua

- **LuaJIT is Lua 5.1:** no `//`, `&`, `|`, `~`, `<<`, `>>`. Write `math.floor(a / b)`, `bit.band`.
- **`a and f()` keeps one result.** So do `(f())` and an `f()` that is not last in a list. Code that
  returns `value, why` or `op, field` loses the second. Write an `if`.
- **`x and false or y` is always `y`:** switches could not be turned off because of it. And `0` is
  true in Lua.
- **`local function` before its use,** or it is a global that is nil, found only when that path
  runs.
- **200 locals at the top of a file are the most,** and `menu.lua` is at it: one more, and the kernel says that "built-in module 'actions' is corrupt". `loadfile` says the
  true reason; a new part goes in a module of its own ([`src/lua/menu/`](../src/lua/menu/README.md)).
- **A second `function M.name` in a file takes the first one's place,** with no word from lint: a question on the display lost its performance's name so. `grep` the name before you add it.
- **`ffi` is not a global in the kernel,** though lint lets it pass: `local ffi = require "ffi"`, or the line fails when it first runs.
- **An empty table is `[]` or `{}` in JSON:** say which (`json.object`).
- **`tostring(1.0)` is `1`,** and a whole float sent by OSC is an int (`osc.float`).
- **A 64-bit value from a native is cdata:** `tonumber` it before arithmetic, `string.format` or use
  as a key.
- **`sched.now()` is in microseconds.** `sched.after` takes milliseconds.
- **Natives count from 1**, as users do. TG 0 is none: a test with it passes by doing nothing.
- **No garbage per note** ([`coding.md`](coding.md#the-hot-paths), The hot paths), and no file work of more than a few ms in
  one pass: notes wait for the main loop. [`tests/hw/notelag.lua`](../tests/hw/notelag.lua) measures it.
- **`luajit -bl` needs `LUA_PATH`** to reach `LuaJIT/src/jit/`; `loadfile` is enough to check that a
  file parses.

### C++ and Circle

- **A failed `assert`, a data abort or a panic stops the synth.** Everything from Lua, MIDI, a file
  or a packet is checked before it is used ([`coding.md`](coding.md#the-natives-lua_support), The natives).
- **A new native** is one row in [`lua_support/luaapi.h`](../src/lua_support/luaapi.h), which both sides read; so is a number that both must agree on. A type and a
  function there cannot share a name; nor can a row lack its trailing backslash.
- **Circle is not a C library:** its `CString::Format` lacks `%.*s` and more, `strdup` is not there,
  and Circle's own code has no `snprintf`.
- **Large static arrays** count against `KERNEL_MAX_SIZE` (the build says what is left). Use the
  heap, or the arena ([`memory.md`](memory.md)).
- **`sound.chunk_size` counts both channels:** 256 is 128 frames, 2.7 ms at 48 kHz. A host test of the engine runs chunks of 64, 128 and 256 frames: one with 256 alone passed a fault that the Pi has. Timings came out
  at half their cost because of it.
- **Compile for the others.** A Pi 5 lacks some I2C calls and a Pi 1 and 2 are 32-bit
  (`std::min (int, long)`). After a change to such code build every model before the merge (`tools/build-hw-all.sh "$PWD"`, 20 minutes): the tranches do it only for a release.
- **Speed is measured, not reasoned.** Estimates here were out by a factor of two and more. The same
  code at another address differs by up to 2%, and a Pi drifts from day to day: compare in one
  session, with a duplicate as the noise. A field added in the middle of `Dexed` cost 0.5%: new
  state goes at its end.

### Patches

- **Circle's, hostap's and circle-stdlib's are worked on as commits:** `tools/patches.sh out`, commit in the submodule, `in` ([`upstream_patches.md`](upstream_patches.md#how-they-are-applied)).
  An edit in a submodule that is neither committed on that branch nor in a diff is lost at the next build: it resets the tree.
- **The order is `series`'s,** for a synth core's too ([`sid`'s](../src/cores/sid/patches/series)). `git apply` moves a hunk whose lines have moved, and may put it in the
  wrong place: one meant for `disk_write` was once applied, with no complaint, inside `disk_read`. A commit rebased is not.
- **Three repositories:** hostap is a submodule inside Circle, which is one inside circle-stdlib. Each has its own branch while the diffs are out.

### Git

- **`git add` by path. Never `commit -a`:** the submodules always show as modified (our diffs are on
  them), and their pointers must not move by accident. Add a new file before the tests: `doclinks` sees
  only what git knows, and `doclists` asks for a new test's name in `tests/lua/README.md`.
- **Read `git show --stat` after each commit.** Generated files, a submodule's pointer and half of
  another change have all been committed by accident.
- Commit messages say what is so now and why, in a sentence, as the log does. Claim only what was
  tested.

### WSL and a synced folder

If the repository is on a Windows drive or in Dropbox ([`build.md`](build.md#where-to-build), Where to build):

- Edit and commit in a Linux clone, and fetch from it. There is no kernel, submodule or `luajit` in
  the Windows tree.
- **The Windows tree's `.git` is synced too.** A merge into it seconds before the user committed on another
  computer put the merge's files under their message. Bring work in once a stage, say when, and look at `git status -sb` and
  the last commits first.
- "Permission denied" on a rename, an index or a pack is the sync's lock: try again. Leave another
  program's `index.lock` alone until you know that nothing is running.
- Don't pipe a script into bash (`tr -d '\r' < x.sh | bash`): most find the repository from `$0`.
  The sync script is the exception.
- **Stripping CRs corrupts binaries:** `tests/expected/*.gz`. Check with `gzip -t`.

### Shells and background work

- **Never `pkill -f NAME`, nor wait with `pgrep -f NAME`:** both match your own shell. The first
  kills it, the second waits for ever (six such loops once ran for hours). Use the PID, or wait for
  a line in a log.
- **Every wait has an end.** QEMU runs go under `-t` or `timeout -k 5`.
- **A command that reads its input waits for ever:** `cat > FILE` with nothing piped in held up a build for ten minutes.
- **Edit scripts must assert.** A Python or `sed` replacement that matches nothing says nothing.
  Check that the text occurs exactly once, write only if all did, and read the file before opening
  it for writing: `open(p, "w").write(f(open(p).read()))` empties it.
- **No wildcard `rm`, and no `find /`.**
- Python under `timeout` or a pipe prints nothing until it ends: `python3 -u`.

### The Pi

- **`421 Maximum number of connections`:** it takes one FTP session and one telnet client. It is
  rebooting, or your last session, or a background `hwconsole.py log`, is still there. Wait and try
  again; don't open another.
- **The way back first.** Before a kernel that touches Wi-Fi, USB or the boot: a note over serial MIDI, seen in `trace midi on`. Then `try`.
- **A long pass of the main loop:** `blackbox.events()` has each over 50 ms, with its time and Lua's part. Look at the *time* first: one of 2.7 s was blamed on performance loads, and the
  fix changed nothing; it came 60 s after each start, which is when the boot guard writes to the card. Which tasks ran meanwhile, a count in Circle's `CScheduler::Yield` says.
- **A restart with no reason may be the power.** Compare the clocks first: a log's times run from the start, `sched.now()` from the last full reset, 15 s apart in one run, which made a sudden reset look like a hang that the watchdog ended.
  Then make the fault on purpose, and compare: `ffi.cast("void(*)(unsigned)", ADDRESS)(40000)` with `CTimer::SimpleMsDelay`'s address (`nm` on the kernel's `.elf`) is a hang of the main loop.
- **The main loop waits for the card in every read of Lua's,** and lets FTP on meanwhile: what works with the card in another task does so inside a `CFTPWorker::CWithCard`, and what can wait asks `md_card_busy`.
- **Wait for it to go down, then to come up.** A check too soon after `reboot` reaches the old boot:
  look at the uptime.
- **The console stops a command after 1 s,** and telnet takes lines of up to 1,000 bytes. Longer
  things: a file on the card (`dofile`), or several lines with `wait` between. In QEMU a command
  file is limited to 2 KB.
- **The console echoes your command,** so a search for its output finds the command. Print the
  marker in two halves.
- **Put back what you changed,** and compare it byte for byte. A test cut short leaves its settings
  on the card, and [`run-hw.sh`](../tests/hw/run-hw.sh) then refuses to start.
- Old files on the card (a test, an example, a module) explain most of the failures seen only there.

## Working with other agents

- **Give each its own clone, branch and scratch folder** ([`tools/clone-built.sh`](../tools/clone-built.sh)). Shared folders lost work. Builds and QEMU go through [`tools/slot.sh`](../tools/slot.sh). `JOBS=2`, say, before any build or test script
  is how many it runs at once.
- **An agent may be cut off at any moment,** and so may you: a commit for each thing done, a report kept as it goes, and a RESUME file with what is next. One fixer
  ended in mid-sentence, and nothing was lost.
- Pass on the rules above that matter to it: read-only or not, no `pgrep -f`, no Pi, no push. The
  briefs in [`bug-hunt.md`](bug-hunt.md) and [`code-review.md`](code-review.md) have them.
- **A report is a claim.** Check the important findings against the code before acting on them, and
  run the merged result: clean merges have left a stray `end` behind.
- Two fixing the same thing is common: compare the branches' files before merging.
- **A merge without a conflict can be wrong.** Of twelve branches, three such: a constant renamed in one and used in another, a variable that had gone, two records of the same held
  notes (each note off sent twice). After each merge: `luasyntax`, `lualint`, a build; then the tests.

## Reporting

- Lead with what is so now: what changed, what was run, what passed. A failure is reported with its
  output.
- **Say what was not tested,** and what could not be: QEMU has no Wi-Fi and no ears.
- Correct your own earlier claims in plain words as soon as you know. Say whether a figure was
  measured or reckoned.
- What only the user can judge (how it sounds, how it looks) goes in [`open.md`](open.md) for them.
- Plain English in the notes, the docs and to the user: short sentences, British spelling, no jargon
  the reader has not been given.
