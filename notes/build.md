# Building MiniDexed and running it in QEMU

Working notes for this fork. The commands assume Linux (or WSL2) on x86_64,
Debian or Ubuntu. To just run the tests, `tests/test.sh` does all of this; see
`tests/README.md`.

## Where to build

Build in a clone on a Linux filesystem, with LF line endings:

* Bash can't run scripts with CRLF line endings. A checkout made by git on
  Windows, or kept in a Windows folder, usually has them.
* Building on a Windows drive from WSL (`/mnt/c/...`) is slow.

If you edit in a Windows checkout, keep a Linux clone for building and copy
your edits into it:

```
notes/sync-to-build-clone.sh                       # -> ~/build/MiniDexed-qemu
notes/sync-to-build-clone.sh ~/build/MiniDexed     # -> hardware clone
```

The sync script copies tracked files and untracked files that aren't ignored,
uncommitted changes included. It converts CRLF to LF and rewrites only files
whose content changed. It doesn't touch submodules. If the script itself has
CRLF line endings, run it with
`tr -d '\r' < notes/sync-to-build-clone.sh | bash -s -- [DEST]`.

Two clones help if you build both kernels:

| Clone | Purpose |
|---|---|
| `~/build/MiniDexed` | hardware kernels for all Pi models (same steps as CI) |
| `~/build/MiniDexed-qemu` | QEMU kernel (Pi 3, circle-stdlib configured with `--qemu`) |

circle-stdlib is configured in place, so switching one clone between hardware
and QEMU forces a full circle-stdlib rebuild every time. The paths are only
defaults: every script takes the clone as an argument or works from its own
checkout.

## One-time setup

### Packages

```
sudo apt-get install -y make gcc g++ git wget xz-utils python3   # usually there already
sudo apt-get install -y texinfo                         # makeinfo: newlib build fails without it
sudo apt-get install -y qemu-system-arm dosfstools mtools  # QEMU + SD image tools
sudo apt-get install -y gdb-multiarch                   # GDB for AArch64 (see Debugging)
sudo apt-get install -y gcc-multilib                    # gcc -m32: LuaJIT host tools for 32-bit builds
```

### Toolchains (Arm GNU 13.3.rel1, same as CI)

```
mkdir -p ~/toolchains && cd ~/toolchains
for t in aarch64-none-elf arm-none-eabi; do
  wget -q https://developer.arm.com/-/media/Files/downloads/gnu/13.3.rel1/binrel/arm-gnu-toolchain-13.3.rel1-x86_64-$t.tar.xz
  tar xf arm-gnu-toolchain-13.3.rel1-x86_64-$t.tar.xz && rm arm-gnu-toolchain-13.3.rel1-x86_64-$t.tar.xz
done
```

* `aarch64-none-elf` builds the Pi 3, 4 and 5 kernels (64-bit), and the QEMU kernel.
* `arm-none-eabi` builds the Pi 1 and 2 kernels (32-bit).

The scripts look in `~/toolchains` by default; set `TOOLCHAIN_DIR` or put the
toolchain on `PATH` to use another.

### Clones

```
mkdir -p ~/build && cd ~/build
git clone -b lua <this repository> MiniDexed
(cd MiniDexed && bash ./submod.sh)             # fetches submodules at pinned commits
cp -a MiniDexed MiniDexed-qemu                 # second clone, submodules included
```

### LuaJIT submodule

`./submod.sh` fetches LuaJIT with the other submodules. To follow a new LuaJIT
pin in an existing clone, check it out directly:

```
git -C LuaJIT checkout <pinned commit>   # git ls-tree HEAD LuaJIT shows it
```

`make` applies `src/patches/luajit-baremetal.diff` to the checkout
automatically. The checkout then shows as modified; that's expected.

## Refreshing a Pi during development

**The Lua modules on the SD card take the place of the kernel's built-in ones,
even when they come from an older build.** A card made by `notes/make-hw-sd.sh`
(or a release) has a copy of every module in `SD:/lua/`. A new kernel alone,
with the old copies on the card, runs the new C++ with the old Lua: new
settings and performance fields are skipped (with only a warning in the log),
and new Lua functions are missing. The kernel warns about the mismatch in the
log only, which on HDMI or with no serial console nobody sees.

For a clean refresh, every time:

1. Build from a clone that matches the repository exactly. The sync script
   removes files deleted from the repository; a stray file in `src/lua/` is
   built into the kernel and the card.
   ```
   notes/sync-to-build-clone.sh ~/build/MiniDexed
   ~/build/MiniDexed/notes/build-hw-all.sh ~/build/MiniDexed 4
   ```
2. Deploy the kernel and the modules together:
   ```
   MINIDEXED_IP=<address> tools/deploy.py kernel
   ```
   It makes the modules from the same clone, refuses if their build stamp is
   not the kernel's, replaces the card's unedited copies (saving them in
   `~/build/MiniDexed/sdcard/lua-backup-TIME/`), keeps edited ones with a
   warning, writes `SD:/lua/BUILD` and `SD:/lua/MANIFEST`, then reboots.
3. After a change to the Lua modules only (no kernel build), use
   `tools/deploy.py lua-sync`. It still checks the modules against the
   clone's kernel, so rebuild the kernel first if `src/lua/` changed:
   the built-in modules are the fallback when a card module fails.
4. To check what the Pi is running without a serial console, have
   `SD:/lua/startup.lua` write a file a few seconds after boot
   (`require("sched").after(5000, ...)`) with what you need, e.g.
   `require("synth").params.delay.max` (the kernel's C++) and
   `type(require("synth").eq)` (the Lua), and fetch it with
   `tools/deploy.py get`. Put the normal `startup.lua` back afterwards.
5. **CPU headroom:** `tests/hw/load.sh [-s MINUTES [-q] [-H]] [TGS
   [POLYPHONY]]` (default 16 and 32) does exactly that with
   `tests/hw/load.lua`. It plays every voice of every TG with every effect
   on, and reports the longest audio chunk of each step against the time a
   chunk plays for (2666 us at 256 samples and 48 kHz), with the SoC's
   temperature and the measured CPU clock. `-s` adds a soak (every note
   struck again twice a second, a 3 MB file to the card and back over FTP
   all the while; `-q` without the FTP, `-H` with the notes held). It
   restores the card's files afterwards. On a Pi 4 (2026-12-12, no
   heatsink): 16 TGs of 32 notes 1247 us at worst (47%); 32 of 24 1954 us
   (73%); 32 of 32 2506 us (94%).
   - A soak needs `fast=true` in `cmdline.txt`: without it, the first time
     the SoC passes `socmaxtemp` (default 60 C, after about a minute)
     Circle sets 600 MHz for good, and every chunk takes 2.45 times as
     long (32 of 24: 4268 us, 160%). Upstream's card has the same flaw.

`SD:/lua/MANIFEST` lists each module's SHA-1 as the release has it: that is
how `deploy.py` tells an unedited copy from your own edit. The kernel uses it
too: with a `BUILD` that is not its own, it skips the modules that still
match the MANIFEST and uses its built-in ones, so a kernel deployed without
its modules still runs its own Lua (edited modules are used, with a warning). Cards made before
it existed have only `BUILD`; their modules are all taken as unedited copies
(and backed up before they are replaced).

To run only the built-in modules, delete `SD:/lua/*.lua` except your own
files (`startup.lua`, `scripts/`); with `lua.restore_modules = true` the
kernel writes them back, matching it, at the next boot.

## Hardware build (all Pi models)

```
~/build/MiniDexed/notes/build-hw-all.sh            # all models, ~20 min
~/build/MiniDexed/notes/build-hw-all.sh ~/build/MiniDexed 4   # Pi 4 only
```

This calls `build.sh` once per model, as CI does. `build.sh` rebuilds
circle-stdlib from scratch each time. The kernels end up in
`~/build/MiniDexed/sdcard/`:

| Model | Kernel |
|---|---|
| Pi 5 | `kernel_2712.img` |
| Pi 4 | `kernel8-rpi4.img` |
| Pi 3 | `kernel8.img` |
| Pi 2 | `kernel7.img` |
| Pi 1 / Zero | `kernel.img` |

A full SD card also needs the Circle boot files, `config.txt`, `minidexed.lua`,
`performance.lua`, the performances and the WLAN firmware.
`notes/make-hw-sd.sh` makes a Pi 4 card image with all of them (see its usage).

## QEMU (headless boot, startup and debug testing)

Scripts are in `qemu/`. Run them from inside the QEMU clone:

```
cd ~/build/MiniDexed-qemu
qemu/build.sh            # configures circle-stdlib for QEMU if needed (~5 min first time), then builds src
qemu/make-sd.sh          # creates qemu/out/sd.img (FAT32, 64 MB) from src/config/minidexed.lua and src/config/performance.lua
qemu/run.sh -t 30        # boot for 30 s; log on the terminal
```

* `qemu/build.sh` uses the same options as `build.sh` with `RPI=3`, minus
  `USE_SDHOST` (QEMU doesn't emulate that SD controller), plus `configure --qemu`.
  `--full` forces a circle-stdlib rebuild. Otherwise only `src` is rebuilt
  (about a minute).
* `qemu/make-sd.sh` sets `sound.device = "null"`. Arguments change settings,
  named as in the old `minidexed.ini` (`tools/ini2lua.py config --set`):
  `qemu/make-sd.sh ProfileEnabled=1 MIDIDumpEnabled=1`. Files in
  `qemu/extra/` are copied to the image root, e.g. `qemu/extra/sysex/voice/*.syx`.
* `qemu/run.sh` options:

| Option | Effect |
|---|---|
| `-t SECS` | stop after SECS seconds (non-interactive) |
| `-l FILE` | write the serial log to FILE instead of the terminal |
| `-g` | start halted and wait for GDB on `:1234` |
| `-d` | write QEMU guest errors and unimplemented-device accesses to `qemu/out/qemu-debug.log` |
| `-m SOCK` | QEMU monitor on a unix socket |
| `-L N` | Circle log level (default 4, debug) |

  Without `-t`, the serial port and QEMU monitor share the terminal:
  `Ctrl-A X` quits, `Ctrl-A C` toggles the monitor.
* The underlying command:

  ```
  qemu-system-aarch64 -M raspi3b -kernel src/kernel8.img \
    -drive file=qemu/out/sd.img,if=sd,format=raw -serial stdio -display none \
    -semihosting -append "logdev=ttyS1 loglevel=4 exit=semihost"
  ```

  `-append` becomes the kernel command line, which is `cmdline.txt` on hardware.
  `exit=semihost` lets the console's `quit` end QEMU; without it `quit` reboots.

### A good boot looks like this

```
logger: Circle 50.0.1 started on Raspberry Pi 3 Model B 1GB (AArch64)
emmc: Found a valid version 2.00 SD card
minidexed: Null sound device (no audio output)
ui: LCD initialized
serialmididevice: Serial MIDI disabled: UART is used for logging (logdev=ttyS1)
Performance: Loaded Default Performance Bank - Last Performance: 1
mcore: CPU core 1 started   (cores 2 and 3 too)
minidexed: CMiniDexed::Initialize: InitNetwork() called
```

`partm: Drive has no supported partition` is harmless: the image has no
partition table, and Circle mounts the FAT volume directly.

With `ProfileEnabled=1`, a `GetChunk: Maximum duration ...` line every few
seconds shows the audio loop is running. QEMU emulates the CPU in software,
2–6× slower than a real Pi, so the percentage means nothing for real-time
performance.

### Limits

* Only the Pi 3 model is used. QEMU 8.2 has no `raspi4b`, and no QEMU version
  emulates a Pi 5. Problems specific to the Pi 4 or 5 won't show up.
* No PWM, I2S or HDMI audio emulation, so audio must use `SoundDevice=null`.
* QEMU emulates USB (`-device usb-kbd` etc.), but USB MIDI hasn't been tried.
  Networking needs a patched QEMU; see
  `circle-stdlib/libs/circle/doc/qemu.txt`.

## Source changes that made QEMU work (fork-local)

1. **`SoundDevice=null`** (`src/nullsoundbasedevice.{h,cpp}`, selected in
   `src/core/minidexed.cpp`). Without it, QEMU hangs completely during
   `CMiniDexed::Initialize`, inside `CDMASoundBuffers::Start()`. The cause:
   * QEMU's BCM2835 DMA model runs a transfer immediately, ignoring the
     PWM/I2S pacing signal (DREQ).
   * Circle's sound buffers chain their DMA control blocks in a loop, so the
     transfer never ends. QEMU runs it inside the guest's register write while
     holding its global lock (BQL).
   * The QEMU main loop is starved, so the monitor doesn't answer, SIGTERM is
     ignored (only `kill -9` works), and the serial port goes quiet.

   The null device drains the sound queue at the sample rate from a 100 Hz
   timer handler, so MiniDexed's audio loop runs at real-time pace.
2. **Opt-in serial debug logging** (`src/core/circle_stdlib_app.h`). This used to be
   disabled with `#if 0`. With `logdev=ttyS1` on the command line, the PL011
   UART is set up at 115200 baud as the log device, and stdout (printf,
   std::cout, e.g. `MIDIDumpEnabled` and profiler output) goes there too.
   Otherwise nothing changes: the log goes to the screen.
3. **Serial MIDI yields the UART** (`src/serialmididevice.{h,cpp}`). Serial MIDI
   uses the same UART (device 0, GPIO14/15). If `ttyS1` is already registered
   for logging, serial MIDI creates no UART driver and logs that it's disabled.
   Two drivers for UART 0 would fail an assertion; assertions are on, because
   Circle doesn't define NDEBUG.

These changes also apply on real hardware:
* `SoundDevice=null` runs MiniDexed without a DAC.
* Adding `logdev=ttyS1` to `cmdline.txt` gives a serial debug log on GPIO14
  (TX) and GPIO15 (RX) at 115200 baud 8N1, through a 3.3 V USB-TTL adapter.
  Serial MIDI is off while it's set.

## LuaJIT (the `lua` branch)

**Current state:** Lua runs all the non-audio work, always; the Step 4
cleanup removed the C++ it replaced and every switch between the two
(see `devplan.md`). The phase sections below are a record of the migration:
the settings and console commands they mention for running C++ and Lua side
by side (`LuaMIDI`, `LuaPerformance`, `LuaSynth`, `route`, `perf on`,
`synth on`, `synth verify`) and the `md_test_*` reference copies in
`luatest.cpp` no longer exist.

`CLAUDE.md` describes the plan: everything except audio moves to LuaJIT
scripts. Step 1 (LuaJIT running on bare metal) is done:

* **Build:** `src/LuaJIT.mk` cross-builds the `LuaJIT/` submodule (v2.1) with
  LuaJIT's own Makefile into `LuaJIT/src/libluajit.a` (`TARGET_SYS=Other`,
  static). Its host tools need the target's pointer size, hence
  `gcc -m32` (`gcc-multilib`) for Pi 1/2. `make clean` cleans LuaJIT too,
  since `build.sh` switches architecture between models.
* **Bare-metal settings:** `LUAJIT_USE_SYSMALLOC` (no `mmap`),
  `LUAJIT_NO_UNWIND` (no DWARF unwinder), `LUAJIT_SECURITY_PRNG=0`,
  `LUAJIT_MCODE_EXTERNAL` + `LUAJIT_SECURITY_MCODE=0` (see below).
* **JIT and executable memory (64-bit only):** Circle maps everything above
  `_etext` as non-executable. `src/lua_support/execmem.cpp` allocates a 2 MB pool early
  (so it's within the ±128 MB branch range of LuaJIT's interpreter) and
  clears PXN in its page-table entries. `src/patches/luajit-baremetal.diff`
  adds `lj_mcode_ext_alloc`/`lj_mcode_ext_free` hooks to LuaJIT for this,
  used by the JIT and by FFI callbacks.
* **32-bit (Pi 1/2):** interpreter only (`LUAJIT_DISABLE_JIT`), no FFI
  callbacks. Enabling the JIT there needs execmem support for the 32-bit
  page tables, and a real cache sync: `__clear_cache` does nothing on
  bare-metal `arm-none-eabi`.
* **FFI:** `ffi.C.name` can't find symbols (no `dlopen`). C++ hands
  function pointers to Lua instead (the natives: `CLuaAPI::Register`,
  `lua/native.lua`).
* **Engine:** `CLuaEngine` (`src/luaengine.{h,cpp}`) is a member of
  `CKernel` and is set up right after logging and the SD card, before
  config loading. Lua's `print` goes to the Circle log (module `lua`).
  Errors are logged with a traceback. Use it from core 0 only.
* **Self test:** the boot logs the LuaJIT version and whether the JIT
  compiler is on. The console command `test jit` checks that a hot loop is
  compiled, times it, and checks an FFI callback (until Step 6 this ran in
  C++ at every boot). `SD:/lua/startup.lua`, if it exists, runs at the start
  of `main.start` and may change the boot steps. To try scripts in QEMU, put
  them in `qemu/extra/lua/` and rerun `qemu/make-sd.sh`.
  `io.open("SD:/...")` works from Lua.
* **Expected log in QEMU:**

  ```
  execmem: 2048 KB at 0x8d0000
  lua: LuaJIT 2.1.... initialized, JIT compiler on
  ```

* **Kernel size:** `build.sh` and `qemu/build.sh` set `KERNEL_MAX_SIZE`
  (0x600000, 6 MB, since phase G; 4 MB before), which covers code, data and
  bss. The build checks it and prints what is left (`kernelcheck`). Change
  both scripts together; `qemu/build.sh` reconfigures Circle when the value
  differs from the configured one.

### Lua modules

* **Source:** `src/lua/*.lua` (and `src/lua/*/*.lua`). They are built into the
  kernel compressed: `src/lua/embed.py` writes each module as raw deflate
  (zlib level 9) to `src/luaz/NAME.z` and generates `src/luamodules.S`
  (`.incbin`, rules in `src/LuaJIT.mk`, run on every build, both ignored by
  git). The build needs `python3`.
  * `CLuaEngine::EmbeddedSearcher` inflates a module when it is required
    (`src/support/inflate.c`, a small decoder written for this) and checks its size
    and FNV-1a hash.
  * `tests/test-inflate.sh` tests the decoder on the host. It round-trips
    the Lua modules and generated data at every zlib level and strategy
    (1040 streams), and feeds it truncated and corrupted streams under the
    address and undefined behaviour sanitizers. A wrong length table entry
    makes 81 streams fail.
* **`require` order:** `SD:/lua/name.lua` or `SD:/lua/name/init.lua` first
  (`CLuaEngine::SDSearcher`), then the built-in module
  (`CLuaEngine::EmbeddedSearcher`). The release puts every module on the SD
  card (`lua/embed.py --sd`, with `SD:/lua/BUILD`, the build stamp), to be
  edited without a rebuild; `qemu/make-sd.sh` does the same, so the tests run
  from the SD card's copies. A module on the SD card that does not load (a
  syntax error) is logged and the built-in one is used. A `BUILD` that is not
  the kernel's (modules of an older release) logs a warning; with a
  `SD:/lua/MANIFEST`, the modules whose SHA-1 still matches it are skipped
  (the built-in ones are used), and the edited ones are used. Safe mode uses
  only the built-in modules. Tracebacks name built-in modules `lua/name.lua`
  and the SD card's `SD:/lua/name.lua`. With `lua.restore_modules = true`,
  each boot (not in safe mode) writes the built-in modules whose files are
  not in `SD:/lua/` at all, as the release has them (and `BUILD`, if no
  module was there); files that are there, edited or broken, are kept.
  `tests/run-sdlua.sh` tests this.
* **Calling Lua from C++:** push the arguments, then
  `m_Lua.CallFunction ("module", "function", nArgs, nResults)`.
* **Host testing:** a host LuaJIT, with `ffi`, is built in
  `~/build/luajit-host` (`make` in a plain clone of the same LuaJIT commit).
  Run modules with
  `cd src && ~/build/luajit-host/src/luajit -e 'package.path="lua/?.lua;"..package.path' test.lua`.

### Step 2: configuration (`minidexed.ini`) in Lua

* `src/lua/properties.lua` is an exact port of Circle's properties parser and
  `GetNumber`/`GetString`/`GetIPAddress`, quirks included. Its `strtoul`
  follows newlib, including the size of `long`, so negative numbers behave as
  in C++ on both 32 and 64 bit.
* `src/lua/config.lua` holds the settings as a table (name, type, default)
  plus the derived values. `config.load(path, platform)` returns a table of
  resolved values.
* `CConfig::Load (&m_Lua)` (`src/core/config.cpp`) calls it and copies the values
  C++ needs into its members. The `CONFIG_FIELDS` X-macro in `config.h` lists
  those settings with their defaults, and makes the members and getters.
* If `config.lua` fails, `CConfig::LoadFallback()` reads each of those
  settings straight from the file with Circle's parser, so the hardware still
  comes up as configured (only the derived values keep their defaults).
  (Since Step 11 the settings are `minidexed.lua`: `CConfig::LoadBuiltIn`
  runs the built-in `config.lua` instead, and the last file that loaded,
  `minidexed.last-good.lua`, stands in for one that fails.)
* **Test:** `test config` (`tests/lua/config.lua`) loads `minidexed.ini` and
  every `SD:/test/config/*.ini` and hashes the results; the hash is frozen in
  `tests/expected/`. It was frozen while the old C++ loader, since removed,
  still agreed on all 30 files.
  * `qemu/make-sd.sh` generates the test files with
    `tests/gen-config-tests.py`, which takes the key names from
    `config.lua`. They cover syntax errors, sections, CRLF, number formats,
    IP formats, limits and every key.
  * The files are generated, not committed, so that the CRLF and binary
    cases aren't changed by git or the sync.
  * The 32-bit `long` cases haven't been run on target yet.

### Phase A: console, tracing and the native API

See `notes/lua-plan.md` for the plan.

* **Native API:** `src/lua_support/luaapi.h` lists every C function Lua can call, once, in
  `LUAAPI_FUNCTIONS`. `lua/native.lua` turns them into FFI function pointers:
  `require("native").md_keydown(0, 60, 100)`.
  * To add a function, add a line to the list and implement it, in
    `luaapi.cpp` (generic) or `synthapi.cpp` (synthesizer).
  * Shared structs go in `LUAAPI_TYPES`.
* **Main loop:** `CKernel::Run` calls `CLuaEngine::Tick()` once per pass, which
  calls `main.tick()` (`lua/main.lua`). It drains the event queue, then runs
  the console.
* **Event queue:** every MIDI message any `CMIDIDevice` receives is copied into
  the queue (`CLuaAPI::PushMIDI`, IRQ-safe). Lua drains it in `events.lua`.
  For now the C++ handler still acts on each message; Lua only counts them.
* **Console:** when the log goes to ttyS1 (QEMU), the same UART reads commands.
  * `help` lists them. The main ones are `midi [DEVICE] HEX...`, `wait MS`,
    `trace CATEGORY on|off`, `lua CODE`, `run FILE`, `stats` and `quit [CODE]`.
  * `SD:/test/boot.cmd` runs at boot if present.
  * Interactively: `qemu/run.sh -L 3`, then type commands. There's no echo
    while typing; each command is logged as `lua: > ...` when it runs.
* **Tracing:** `trace: <category> ...` lines (`src/support/trace.h`, `lua/trace.lua`).
  The categories are `synth` (every `CMiniDexed` setter), `midi` (messages
  received), `event` (drained by Lua), `lcd` and `menu`.
  * Lines are buffered and written from the main loop. Circle's serial driver
    drops anything written with IRQs off, which includes everything under
    `m_MIDISpinLock` and USB MIDI in an IRQ.
* **Tests:** `tests/run-qemu.sh tests/cmd/NAME.cmd [tests/expected/NAME.trace]`
  sends a command file to QEMU and collects the trace lines into
  `qemu/out/NAME.trace`. With an expected file, it diffs them.
  * `smoke.trace` is the C++ reference output for `smoke.cmd`.
  * `queue.cmd` overflows the event queue (512 events) and checks the drop
    count.
* **`lfs`:** `lua/lfs.lua` provides the LuaFileSystem API (`dir`, `attributes`,
  `mkdir`, `rmdir`) over FatFs.
* **Third-party libraries:** in `lua/3rdparty/`, embedded under their own
  names. So far only `inspect`. The `lua` console command uses it to print
  results.

### Phase B: performance files in Lua

* `src/lua/perf.lua` ports `CPerformanceConfig`. It covers loading, saving
  (`serialize` gives the exact text C++ writes), listing banks and listing
  the performances in a bank. The C++ quirks are kept, for example:
  * a syntax error leaves the previous performance's settings in place;
  * `*.ini` also matches the 8.3 name, so `000005_x.inibak` lists as `x.in`;
  * a directory named `000009_Dir.ini` counts as a performance;
  * `000003_.ini` has an empty name: it isn't a performance, but it still
    moves "last";
  * hidden banks are listed, hidden performance files aren't.
* **Not ported yet:** creating, naming and deleting performances. They change
  the live `CPerformanceConfig` state that `CMiniDexed` owns, so they move with
  the control layer (phase H). `perf.lua` isn't used by the running synth yet
  either.
* **A C++ crash found:** a bank directory or performance file whose number
  part has no digits (e.g. `abc_Bank`) makes `std::stoi` throw. With
  exceptions disabled, C++ aborts. The Lua version logs and skips the entry.
* **Equivalence test:** run `tests/run-qemu.sh -t 240 tests/cmd/perf.cmd`. It
  takes about 40 s in QEMU. `tests/lua/perf.lua` (on the SD card as
  `SD:/lua/tests/perf.lua`, run with the console command `test perf`) compares:
  * the loaded settings for every performance file on the card;
  * the saved files, byte for byte;
  * the bank and performance lists.

  The C++ side comes from `src/lua_support/luatest.cpp` (the `md_test_*` functions, to be
  removed in Step 4).
  * Test data: `tests/gen-perf-tests.py` writes the single-file cases
    (`SD:/test/perf/`) and edge-case banks (`SD:/performance/005_Edge` and
    others). `qemu/make-sd.sh` adds the Soundplantage performances that CI
    ships, from `~/build/Soundplantage`. Clone it with
    `git clone --depth 1 https://github.com/Banana71/Soundplantage ~/build/Soundplantage`.
  * Result: 409/409 files load the same, 408/408 save the same, and the
    listing matches (521 lines). Three deliberate faults in `perf.lua` were
    each caught: signed numbers, the 8.3-name match, and empty names.
* **Adding a Lua equivalence test:** put `tests/lua/NAME.lua` returning
  `{ run = function(log) ... return passed end }`, plus a
  `tests/cmd/NAME.cmd` that runs `test NAME`. `run-qemu.sh` fails on
  `test NAME: FAIL`.

### Phase C: voice banks in Lua

* `src/lua/voices.lua` ports `CSysExFileLoader`. It scans `SD:/sysex/voice`
  and up to three levels of subdirectories, reads 32-voice `.syx` banks (and,
  with headerless set, bare 4096-byte data), names banks, finds the next bank
  up and down, and unpacks voices into an FFI `uint8_t[156]`. The built-in
  bank (`src/voices.c`) is `src/lua/voices_rom.lua`, generated from it. The C++
  quirks are kept, to be fixed in Step 7:
  * a bank name ends at its first space and is cut to 30 characters
    (`0002_With Space.syx` is "With"), as `sscanf "%u_%30s"` reads it;
  * with headerless set, *any* file of 4096 bytes or more that isn't a valid
    bank is loaded as raw data, including one with a bad header;
  * the substatus, byte count and checksum aren't checked;
  * the first file in directory order wins a duplicate bank number;
  * hidden files count.

  Found in C++ but not copied, so out of the test:
  * `GetVoice` accepts voice 32 and reads past the bank;
  * a directory nested too deep is never closed, which leaks a directory
    handle;
  * a bank number of 2^32 + n wraps to n.
* **Not switched over yet:** the synth still uses `CSysExFileLoader`; that
  happens with the control layer (phase H).
* **Equivalence test:** run `tests/run-qemu.sh -t 300 tests/cmd/voices.cmd`. It
  takes about 4 s in QEMU and compares `md_test_voices` (`src/lua_support/luatest.cpp`) with
  `voices.lua` on three trees: `SD:/test/sysex` (generated by
  `tests/gen-voice-tests.py`, 85 entries of edge cases plus 40 spread banks),
  the empty `SD:/sysex`, and a missing directory. Each tree is loaded with and
  without headerless. For every valid or probed bank the test compares the
  bank name, the next bank up and down, the voice names and a hash of every
  unpacked voice.
  * Result: all six match (57 and 62 banks, about 2000 dump lines each). Lua and
    C++ load equally fast, about 15 ms per bank in QEMU, where SD access
    dominates. Four deliberate faults were each caught: the name truncation,
    value clamping, the headerless size rule, and the built-in bank.

### Phase D0: note on/off in Lua, latency

* **Routing:** `md_midi_route(device, mask)` (in `luaapi.cpp`) chooses, per
  device or for all (`"*"`, which includes devices that appear later), which
  message types Lua handles instead of the C++ MIDI handler. `PushMIDI`
  decides once per message as it queues it and stores the decision in
  `md_event.routed`, so exactly one side plays each message, even while the
  routing changes.
  * A full queue sends the message back to C++, so no note is lost.
  * If Lua stops, `CLuaAPI::ResetRoutes` gives all MIDI back to C++.
  * **Removed after Step 11** (see devplan.md, "The C++ note fallback
    removed"): every message is queued for Lua, and C++ plays none itself;
    the routing, `md_event.routed` and `md_midi_route` are gone.
* **Using it:**
  * `src/lua/midi.lua` plays the routed note on/off and keeps latency
    statistics (`midi.latency`).
  * The setting was `LuaMIDINotes=*`; since D1 it is `LuaMIDI=*` and routes
    all messages.
  * Console commands:
    * `route [DEVICE|* [on|off]]` changes the routing.
    * `latency [reset]` shows the note latency and the main loop timing.
    * `gen DEVICE MS COUNT` starts a kernel-timer (IRQ) note source that
      stands in for a USB device.
    * `perf load N|bank N|save` triggers a performance change or save in
      the synth.
* **Equivalence test:** `tests/run-notes.sh` (replaced in D1 by
  `tests/run-midi.sh`) compared the synth trace of note cases played by C++
  and by Lua: channels, omni, velocity 0, a 2-byte note, velocity 128 and
  note 255. They matched (19 lines).
  * The console's `midi` command now drains the queue right after injecting,
    as an IRQ would be handled at once. Without that, a later message that
    C++ handles overtakes an earlier note that Lua handles.
  * **This ordering is a real issue while only notes go through Lua:** a CC
    or pitch bend sent just after a note can reach the synth before it. D1
    fixes it by sending all messages through Lua in order.
* **Latency:** `tests/run-qemu.sh -t 120 tests/cmd/latency.cmd` sends notes
  every 10 ms from a timer IRQ, 300 per phase. The measured span runs from
  the IRQ to `keydown`/`keyup`. Results in QEMU (64-bit, JIT):

  | phase                   | mean   | p99      | max   | main loop: longest gap outside Lua |
  |-------------------------|--------|----------|-------|------------------------------------|
  | idle                    | 111 us | < 2 ms   | 2 ms  | 7 ms                               |
  | during 4 perf loads     | 368 us | < 20 ms  | 15 ms | 19 ms                              |
  | during 3 perf saves     | 922 us | < 50 ms  | 42 ms | 45 ms                              |

  * Lua's own dispatch is fast: about 290 of every 300 notes take under
    250 us.
  * The long delays happen while the main loop is stuck in C++
    `CMiniDexed::Process`, loading or saving (in QEMU, the SD writes are
    slow).
  * QEMU's timing jitter is large: one idle run had a 39 ms outlier. Real
    numbers need the Pi 4. There, use `LuaMIDINotes=*`, a USB keyboard and
    the `latency` command on the serial console.

### Phase D1: all MIDI dispatch in Lua

* **What moved:** for a routed device, `CMIDIDevice::MIDIMessageHandler` now
  only logs and traces the message and queues it; `src/lua/midi.lua` does
  everything else:
  * MIDI thru (`MIDIThru`, `MIDIThru2` and the ignore-clock/active-sensing
    settings); moved back to C++ in D2, see below;
  * the TX816 channel SysEx and master volume SysEx;
  * the performance select channel (bank select, CC 7 as master volume,
    program change) and the global expression channel;
  * the system CCs (`MIDISystemCCVol/Pan/Detune`);
  * MIDI buttons (passed through C++ with `md_ui_midi` until Step 6; now
    `midi.lua` calls `ui.midi_button`);
  * every per-TG channel message and CC, omni and mono/poly modes;
  * the TX816 performance parameters and Dexed voice SysEx (voice load,
    parameter change, operator enable, dump requests).
* **Settings:** `LuaMIDI=*` (or device names) in `minidexed.ini`, or
  `route * on` on the console. Off by default. Lua reads the MIDI settings
  once at start (`midi.configure(cfg)`, which can be called again).
* **New natives:** one setter per CMiniDexed method the handler calls
  (`LUAAPI_TG_SETTER_LIST` in `luaapi.h`), so Lua and C++ produce the same
  trace lines; `md_midi_send` (thru and SysEx replies, traced as
  `midi send ...`), `md_midi_prev_channel` (for Omni Off), `md_sysex_check`,
  `md_voice_load`, `md_voice_data`, `md_voice_dump`, `md_op_mask`,
  `md_perf_bank_msb/lsb`, `md_perf_program` and `md_ui_midi` (removed in Step 6).
  `md_panic` and `md_notes_off` take the CC value now.
* **Equivalence test:** `tests/run-midi.sh` runs the cases of
  `tests/gen-midi-tests.py` (about 400 commands: notes, every CC at its
  limits, short and stray messages, omni on/off, master volume, the
  performance select channel set to 1, omni and off, all TX816 parameters,
  voice and bank SysEx good and bad, dump requests, MIDI buttons, three
  devices) with C++ (`midi-cpp.cmd`) and with Lua (`midi-lua.cmd`), under
  three sets of settings (thru on several ports; system CC maps, global
  expression, IgnoreAllNotesOff and no program change; other maps). The
  `synth`, `midi` and `menu` trace lines must match.
  * Result: all three match (2194, 937 and 1666 lines). Smoke, queue,
    voices and perf still pass. The Pi 4 kernel is 4,000,528 bytes (about
    190 KB left under 4 MB).
  * The first run caught a bug: an FFI function called with more arguments
    than it takes raises an error. `run-qemu.sh` now also fails on any Lua
    error in the log.

### Phase D2: transport parsing in Lua

* **MIDI thru is in C++ again.** `MIDIMessageHandler` sends thru before it
  hands a routed message to Lua, as before D1, so thru keeps the latency of
  the IRQ (USB) or the main loop (serial) and does not wait for Lua.
* **Raw input:** the serial MIDI bytes and the USB PC keyboard's key reports
  are queued for Lua as raw events (`md_event.kind` `MD_EV_BYTES`,
  `MD_EV_KEYS`) when the device is routed with `MD_ROUTE_RAW`
  (`midi.parse(device, on)`, the console's `parse DEVICE|* [on|off]`, or
  `LuaMIDI`, which now routes and parses). Otherwise the C++ parsers run
  (`CSerialMIDIDevice::ParseRaw`, `CPCKeyboard::ParseRaw`), as before.
  (Later: MIDI bytes are parsed only in C++ since Step 9, and key reports
  only in Lua since the note fallback went: `CPCKeyboard` just queues them.)
  * `src/lua/midiparse.lua` is the serial running-status parser and
    `src/lua/pckeyboard.lua` the key map (`pckeyboard.Keys`, now data that
    can be changed).
  * Parsed messages go back through the C++ handler (`md_midi_inject`), for
    its trace and thru; if the device is routed, they come back to Lua as
    messages in the same `events.drain()`.
  * USB MIDI still arrives as messages: Circle delivers USB-MIDI packets,
    and C++ joins the packets of a SysEx, which thru needs whole.
* **Other changes:**
  * The channel a TG had before omni (for Omni Off) is now kept once, by
    `CMiniDexed::SetMIDIChannel`, not per MIDI device. A device created
    later (UDP) used to start with a wrong copy.
  * The serial device gets the TG channels also when serial MIDI is off (in
    QEMU), so injected messages behave as on hardware.
  * The C++ serial parser no longer writes past its buffer when a SysEx has
    more than 4104 F0 bytes.
  * The console's `raw DEVICE HEX...` command injects raw input.
* **Equivalence test:** `tests/run-parse.sh` feeds the cases of
  `tests/gen-parse-tests.py` (serial byte streams in UART-sized chunks:
  running status, real-time bytes inside messages, system common, stray
  bytes, SysEx split, interrupted or too long, F0 inside messages, a voice
  and a bank dump, 40 chunks of seeded random bytes; and PC keyboard
  reports) with thru on from both devices:
  * parsed by C++ and by Lua, handled by C++: the traces match (821 lines);
  * parsed and handled by Lua: the synth lines (267) and the midi lines (554)
    match. They interleave differently, as a chunk's messages are all parsed,
    traced and sent thru before the first reaches the synth.
* **Test runner fix:** `qemu/run.sh` fed the command file through a pipeline
  ending in `sleep TIMEOUT`, and bash waits for every part of a pipeline, so
  each run took its full time limit even when the guest quit in seconds. The
  feeder is now a process substitution, killed when QEMU exits, and
  `timeout -k 5` SIGKILLs a hung QEMU. The regression set
  (`tests/run-all.sh`) takes about 1.5 minutes instead of about 25.
* **Pi 4 kernel:** 4,011,072 bytes (about 180 KB left).

### Phase E: UI input in Lua

* **Button state machine:** `src/lua/buttons.lua` ports `CUIButton`, quirks
  included. `test buttons` (`tests/lua/buttons.lua`) steps it and a real
  `CUIButton` (`md_test_button`) through generated press sequences: 147
  cases, 1.4 million steps, the same events. A debounce fault (19 steps
  instead of 20) makes 99 of them differ.
* **UI input:** `src/lua/ui.lua`, switched on by `LuaUI=1` or the console's
  `ui on`, does what `CUIButtons` and `CUserInterface` did:
  * builds the GPIO and MIDI buttons from the settings, in the C++ order;
  * steps them every main-loop pass at least 100 us apart, reading GPIO pins
    with `md_gpio_read`;
  * handles MIDI buttons (CCs or notes, on the MIDI button channel);
  * maps button events to menu events (`ui.ButtonEvents`, data);
  * handles the encoder: turn, press and turn (which resets the shortcut
    button), and reboot after 120 s of holding.
  * Menu events still go to the C++ menus (`md_menu_event`), until phase F.
* **How C++ hands over:** the UI registers an event device `"ui"`. When it is
  routed with `MD_ROUTE_RAW`:
  * `CUserInterface::Process` stops polling the buttons;
  * MIDI button messages and encoder events are queued for Lua as `MD_EV_UI`
    events instead of being handled.
  * If Lua stops, `ResetRoutes` gives the UI back to C++. (Later the C++ UI
    went, and with the routing the input is always Lua's.)
* **Tracing:** `CUIMenu::EventHandler` writes `menu event N` for input events
  (Select and above).
* **Console:** `ui [on|off]`, and `encoder cw|ccw|down|up|hold [SECONDS]`,
  which injects an encoder event.
* **Equivalence test:** `tests/run-ui.sh` runs `tests/cmd/ui-body.cmd`:
  * all 11 MIDI buttons as CCs, values 63 and 64, another channel, a long
    hold;
  * MIDI buttons as notes;
  * encoder turns, press and turn, hold.

  It runs with C++, with Lua, and with Lua also dispatching the MIDI, under
  two sets of settings (CCs on omni; notes on channel 2). The menu lines and
  the synth lines each match (53 and 42 lines; 15 and 32).
  * They interleave differently: when C++ dispatches the MIDI, Lua sees a
    MIDI button message only when the queue drains.
  * GPIO buttons are off in this test, because QEMU reads every GPIO pin as 0
    (pressed). Their logic is the state machine that `test buttons` covers.
* **Pi 4 kernel:** 4,023,840 bytes (about 170 KB left).

### Phase F: menus in Lua

* **Menus:** `src/lua/menu.lua` ports `CUIMenu`, switched on by `LuaMenu=1`
  or the console's `menu on` (which switches Lua's UI input on too).
  * The menus are tables of items (`name`, `handler`, `menu`, `param`); each
    parameter has a range and a formatter (`menu.GlobalParameters`,
    `TGParameters`, `VoiceParameters`, `OPParameters`, `menu.Format`).
  * The handlers (`menu.handlers`) are the C++ ones: navigation, parameter
    editing, TG and OP shortcuts, text entry, performances (load, save, save
    as new, delete, bank), program/bank/TG up and down, master volume.
  * The "Completed" messages go back after 1.5 s from `menu.tick()` (C++
    used kernel timers, in interrupt context).
  * The synthesizer's state is still C++'s: new natives read and change it
    (`md_voice_param_*`, `md_voice_name*`, `md_bank_*`, `md_perf_*`,
    `md_master_volume_*`), and `md_display_write` writes the display.
* **How C++ hands over:** `menu.lua` routes the `"ui"` device with
  `MD_ROUTE_MENU` as well as `MD_ROUTE_RAW` (both gone since; the menus are
  only Lua's). Then `ParameterChanged` and
  `DisplayChanged` only note a redraw; `md_menu_pending` returns it, and
  Lua redraws after each menu event and in `menu.tick()`.
  * So a change from outside the menus (MIDI, a performance load) redraws
    once per main-loop pass, where C++ redrew after every parameter.
* **Tracing:** `CUserInterface::DisplayWrite` writes an `lcd` trace line:
  `MENU|PARAM|VALUE|<>`, with control characters and bytes above 126 as
  `\xNN`.
* **Console:** `menu [on|off|EVENT [COUNT]]` (events: `Select`, `Back`,
  `Home`, `StepUp`, `StepDown`, `PressAndStepUp`, ..., `TGDown`).
* **Pi 4 kernel:** 3,981,376 bytes (about 210 KB left).
* **Equivalence test:** `tests/run-menu.sh` runs `menu-body.cmd`
  (generated by `tests/gen-menu-tests.py`: 900 commands, about 18,000 menu
  events) with each menu system, on a new SD image each time (it saves and
  deletes performances), with performances loaded on selection and on
  Select (`PerformanceSelectToLoad`).
  * It visits every menu and item, sweeps every parameter past both limits,
    covers every operator frequency display (ratio and fixed), the shortcuts,
    voice and performance names, save, save as new, save as default, delete,
    and program/bank/TG up and down with the performance select channel off
    and on.
  * The lcd, menu and synth traces are identical (about 20,700, 18,300 and
    23,700 lines).
  * Faults planted in a copy of `menu.lua` on the SD card are found: the
    frequency in double precision (42 lines differ), the pan marker (16),
    ignoring stale menu stack entries (188), the OP shortcut limit (4).
  * GPIO buttons are off: QEMU reads every pin as pressed, which sent stray
    Back events.
  * Only 8 TGs: the QEMU build is a Pi 3 one. 1 TG (no multicore) and 16 TGs
    (Pi 4) need checking on hardware.

### Phase G: the display in Lua

* `lua/display.lua` formats what the menus show (`display.write`: PARAM and
  MENU on the first line, the value with `<` and `>` on the second) and draws
  the boot screen (`display.boot`). Both write bytes, escape sequences
  included, with `md_lcd_write` to the display's character device; the
  drivers stay in C++.
* **Boot:** `CUserInterface::Initialize` calls `display.boot` through
  `CLuaAPI::CallHook` (which calls a Lua function from C++, outside any FFI
  call). If that fails, C++ draws its own boot screen.
* **Width:** the `LCDColumns` setting, or `display.columns` set at run time.
* **Tracing:** category `display`: the bytes sent to the display device, as
  `\xNN` for control and high bytes.
* **Tests:** `test display` (`tests/lua/display.lua`) compares
  `display.format` with the C++ formatter (`md_test_display` in
  `luatest.cpp`) on 20,000 generated writes at 1–40 columns. The menu test
  also compares the `display` lines. A planted off-by-one in the clear-to-end
  test is found (5,921 cases differ).
* **Trace ring:** 256 KB (was 32 KB, which dropped lines in the menu test's
  bursts), allocated on the heap when tracing is first switched on. `tests/run-qemu.sh` fails a run that drops trace lines. Flushing
  the ring synchronously when full was tried and rejected: it slowed
  performance loads and moved a timing-dependent redraw in the MIDI test.
* **Kernel size includes static data.** A static 256 KB ring made the kernel
  hang at boot with no output: the image and its `.bss` together must fit in
  `KERNEL_MAX_SIZE` (the stacks follow), and Circle checks neither. The
  default make goal is now `kernelcheck` (`src/Makefile`), which fails the
  build if `_end - _start` exceeds the limit and otherwise prints
  `SIZE  kernel8 with static data: USED of MAX bytes, N left`.
* **Sizes after phase G** (image plus static data, of 4,194,304): Pi 5
  4,046,744 (147,560 left), Pi 4 4,072,744 (121,560 left), Pi 3 4,029,544
  (164,760), Pi 2 3,283,820, Pi 1 3,441,036. The "about 210 KB left"
  given for phase F counted only the image file.

### Phase J: the boot sequence in Lua

* `main.boot` is the list of start-up steps that `main.start` runs.
* With `LuaSynth=1`, `synth.boot` sets the start-up state from
  `synth.defaults`; C++ skips `ApplyGlobalDefaults` and `ApplyTGDefaults`.
* `md_test_engine(tg)` dumps the engine's own state (for `tg < 0`, the
  reverb and the master volume); `synth dump` includes it, so
  `tests/run-boot.sh` compares it. The mixer and the reverb gained test
  getters (`getMultiplier`, `getPanorama`, `get_state`).

### Phase I: the network bring-up in Lua

* With `LuaSynth=1`, C++ leaves the network to `lua/net.lua`: `net.start`
  from `main.start`, and `net.tick` from `main.tick`, which waits while a
  performance loads. The steps are `CMiniDexed::Net*` methods with natives
  (`md_net_*`), traced as `net` by C++ whoever calls them.
* The paths, the FTP login, the syslog port and the mDNS services are
  fields of `net.lua`. Set them before `net.start`.
* Console: `net` shows the state; `net link down|up|real` forces the link
  state seen by C++ and by Lua (tests).
* `trace=MASK` on the kernel command line switches trace categories on at
  boot (64 is `net`). `qemu/run.sh -a OPTS` adds to the command line, and
  `-n FWD` adds QEMU's USB network device (`-n none`: no host forwards).
  `tests/run-qemu.sh` passes `$RUN_OPTS` on to `qemu/run.sh`.
* QEMU's user network: use a static 10.0.2.15/24. Circle never sees a
  DHCP answer, and host forwards do not reach it, because receiving needs
  the patched QEMU in `circle/doc/qemu.txt`.
* `tests/run-net.sh` compares a C++ and a LuaSynth start for seven network
  setups.

### Phase H3: voice banks and the start-up in Lua

* With Lua owning the state, `synth.lua` loads the voice banks
  (`voices.lua`) and does bank select and program change itself.
* With `LuaSynth=1`, C++ skips loading the voice banks and applying the
  start-up performance; `main.lua` does both. If Lua fails to start, C++
  does them after all; if it stops later, C++ loads the banks.
* `synth dump` prints the state with a hash of each TG's voice;
  `tests/run-boot.sh` compares it after a C++ and a LuaSynth start.
* `qemu/make-sd.sh` puts the voice bank test cases in `SD:/sysex/voice`.

### Phase H2: the TG state in Lua, and LuaSynth

* `lua/synth.lua` keeps each TG's settings and the global parameters while
  Lua owns them. Its functions have the names of the natives they wrap;
  each calls the native, then stores what C++ stores. C++ keeps its copy
  too, so `synth off` (or a Lua failure) needs no hand-back.
* `LuaSynth=1` in minidexed.ini, or the console's `synth on`: Lua runs it
  all (state, every device's MIDI, UI and menus, performances).
* `synth verify on` compares the state with C++'s after each change and
  logs `synth MISMATCH` lines; `synth check` compares every TG once.
  `tests/cmd/menu-synth.cmd` and `midi-synth.cmd` use both.

### Phase H1: performances in Lua

* `lua/performance.lua`, on with `LuaPerformance=1` or the console's
  `perf on` (which turns the Lua menus on as well: the C++ menus would read
  C++'s now stale performance state).
  * State: the banks (`perf.list_banks`), the bank's performances, the
    current one and its file, the name for "save as new", the performance
    select channel's bank MSB.
  * Requests (select, bank, first, save, save as new, delete, and the
    performance select channel's bank and program) wait in flags, as in
    `CMiniDexed`, and `performance.tick()` (main loop, after the event
    drain) does them in `Process()`'s order, as coroutines: a 512-byte read
    or write, the parse, the settings, one TG applied or gathered per pass.
  * While one runs, `main.tick()` skips the menu redraws and the console,
    so a test's commands and redraws come in C++'s order.
  * C++ requests are forwarded: `SetNewPerformance`,
    `SetNewPerformanceBank` and `ProgramChangePerformance` push an
    `MD_EV_PERF` event on the `"perf"` device while it is routed.
* Console: `perf [on|off|load ID|bank ID|save|stats [reset]]`; `stats`
  shows the longest time of each kind of step.
* Tests: `menu-perf.cmd` in `tests/run-menu.sh` (traces and the performance
  files left on the SD card, copied out with mtools, against the C++ run);
  `midi-perf.cmd` in `tests/run-midi.sh`; `tests/cmd/latency-perf.cmd`.
* Latency in QEMU, notes every 10 ms during 4 loads and 3 saves:

  | phase | C++ owns: max | Lua owns: max | C++: mean | Lua: mean |
  |---|---|---|---|---|
  | loads | 29 ms | 10.8 ms | 492 us | 348 us |
  | saves | 48 ms | 20.5 ms | 1098 us | 559 us |

  Longest steps: write chunk 21 ms, read chunk 13 ms, settings 13 ms,
  serialize 12 ms, parse 11 ms, apply TG 5.5 ms (QEMU; to measure on a Pi).

### Compressed Lua modules

* The built-in Lua modules (17 modules, 105,903 bytes) are now stored as raw
  deflate (38,110 bytes) and inflated when required; see "Lua modules"
  above.
* The Pi 4 kernel went from 4,023,840 to 3,962,848 bytes (about 230 KB
  left). Boot time in QEMU is unchanged.

## Debugging

* **GDB:** run `qemu/run.sh -g` in one terminal, then in another:
  `gdb-multiarch src/kernel8.elf -ex 'target remote :1234'`, then `break ...`
  and `continue`.
  * Ubuntu's plain `gdb` is x86-only (`set architecture aarch64` fails).
  * The toolchain's `aarch64-none-elf-gdb` needs `libncursesw.so.5`, which
    Ubuntu 24.04 doesn't have. Use `gdb-multiarch`.
* **Finding where a hang is when GDB and the monitor are unresponsive.** Use
  this when QEMU's main loop is starved (see change 1). It's how the DMA hang
  was found: trace translated blocks, then map the last addresses to source.

  ```
  timeout -s KILL 15 qemu-system-aarch64 ... -d in_asm -D /tmp/inasm.log
  grep -A1 '^IN' /tmp/inasm.log | grep -oE '^0x[0-9a-f]+' | tail -40 \
    | xargs aarch64-none-elf-addr2line -f -C -p -e src/kernel8.elf | uniq
  ```

  Checking `/proc/<qemu pid>/task/*/stat` and `wchan` shows the main thread
  waiting on a futex while the vCPU threads spin, which points to lock
  starvation. `gdb -p` on QEMU doesn't work: `ptrace_scope` is 1.
* **Monitor commands from a script:** run `qemu/run.sh -m /tmp/mon.sock`, then
  send commands such as `info status`, `info registers -a` or
  `screendump /path/x.ppm` with a small Python unix-socket client. `socat`
  isn't installed.
* **Stopping QEMU from a script:**
  * Use `timeout`, which `qemu/run.sh -t` does for you.
  * Don't use `pkill -f qemu-system-aarch64` in a shell command line that
    itself contains that string: it matches and kills its own shell. Use
    `pkill qemu-system-aa` instead (process names are cut to 15 characters).
  * A wedged QEMU only dies with `-9`.

### Boot time

* `BootMark(name)` (`src/support/bootmark.h`) records the system timer,
  which counts from reset, so the firmware's time is included. The kernel
  marks its steps, `main.start` marks each boot step, and `performance.lua`
  marks the first performance applied. In Lua, `md_boot_mark(name)` adds a
  mark (16 names at most) and `md_boot_marks(buf, size)` returns them all as
  "name microseconds" lines. To see them on the Pi, have a `startup.lua` write
  them to the card a few seconds after boot with `sched.after`.
* On a Pi 4 at 1.5 GHz, the start-up performance is ready about 0.87 s after
  reset (measured 2026-12-13 on three boots: 0.867-0.874 s). It was 4.37 s
  before these changes:
  * The firmware takes 0.57 s.
  * The screen, logger, SD card and mount take 0.05 s. Two changes to Circle
    made that 0.81 s shorter:
    * Circle's delay loop calibration took 0.27 s and only logs a
      "SpeedFactor". `build.sh` now turns it off (`-o NO_CALIBRATE_DELAY`).
    * The SD card driver waited 500 ms each time the card was still busy
      starting up. `src/patches/circle-emmc-poll.diff` polls it every 10 ms
      instead. `build.sh` and `qemu/build.sh` apply the patch once.
  * Making the screen optional would gain nothing: it takes 1 ms.
  * Reading the settings takes 0.04 s; the synth and the first audio buffer
    0.02 s.
  * Lua loading its built-in modules: 37 ms inflating, checking and parsing
    them (`menu` and `midi` over 5 ms each). Each `require` first looked for
    the module on the card (two failed opens, 3.5 ms a module, 0.1 s in
    all): `luaengine.cpp` now lists `SD:/lua/` once when Lua starts (7 ms)
    and looks only for the modules there. With copies of all of them on the
    card, as releases used to have, it took 0.14 s longer.
  * The voice banks are read when first used: the boot only lists them.
    Reading them all took 0.19 s for 25 banks, about 8 ms each.
  * USB starts in the main loop once the start-up performance is applied (Lua's
    `md_usb_start`), or 2 s after Lua starts if Lua has not asked. Starting it
    takes 1.2 s.
  * The network starts on the tick after USB is up (the Pi 3's Ethernet is on
    USB). Starting Wi-Fi takes 1.1 s, with the Lua watchdog paused.
