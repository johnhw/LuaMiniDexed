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

The scripts look in `~/toolchains` by default, each toolchain in the folder its
archive unpacks to (`notes/toolchain.sh`, which also holds the version); set
`TOOLCHAIN_DIR` to the folder that holds them, or put a toolchain on `PATH`, to
use another.

### Clones

```
mkdir -p ~/build && cd ~/build
git clone <this repository> MiniDexed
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

**The Lua modules are built into the kernel; copies on the SD card take their
place.** A release's card, and the cards `notes/make-hw-sd.sh` and
`qemu/make-sd.sh` make, have no copies in `SD:/lua/` (only `SD:/lua/library/`,
the example scripts). Copies get there from `tools/deploy.py lua` (your own
edits), `qemu/make-sd.sh`'s `SD_LUA=copies` (every module, with
`SD:/lua/BUILD` and `SD:/lua/MANIFEST`) or `lua.restore_modules` (below).
With no `BUILD`, every copy is used. With the `BUILD` of another build, the
kernel skips the copies that `MANIFEST` shows unedited (it uses its own) and
uses the edited ones, so a new kernel can run new C++ against old edited
Lua; a card from before `MANIFEST` (only `BUILD`) has every copy used. The
kernel warns of another build in the log only, which on HDMI or with no
serial console nobody sees.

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
   On a Pi nobody can power-cycle, use `tools/deploy.py try` instead: the kernel
   boots once on trial (the firmware's tryboot), and becomes the card's kernel only
   if it comes up as the new build. Commit first: builds are told apart by
   `git describe`.
   A card that is read-only (`boot.mode`) refuses the copy: `tools/deploy.py reboot normal`
   first, which opens it for one boot (`try` keeps it open through its trial).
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
   [POLYPHONY]]` (default 16 and 32) plays every voice of every TG with
   every effect on (`tests/hw/load.lua`), and reports the longest audio
   chunk of each step against the time a chunk plays for (2666 us at 256
   samples and 48 kHz), with the SoC's temperature and the measured CPU
   clock. `-s` adds a soak (every note struck again twice a second, a 3 MB
   file to the card and back over FTP all the while; `-q` without the FTP,
   `-H` with the notes held). It restores the card's files afterwards. The
   figures measured are in `performance.md`.
   - A soak needs `fast=true` in `cmdline.txt`: without it, the first time
     the SoC passes `socmaxtemp` (default 60 C, after about a minute)
     Circle sets 600 MHz for good, and every chunk takes about 2.5 times as
     long. Upstream's card has the same flaw.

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
qemu/make-sd.sh          # creates qemu/out/sd.img (FAT32, 64 MB) from src/config/minidexed.lua and tests/data/performance.lua
qemu/run.sh -t 30        # boot for 30 s; log on the terminal
```

* `qemu/build.sh` uses the same options as `build.sh` with `RPI=3` (both take
  them, and the patches, from `circle-build.sh`), minus `USE_SDHOST` (QEMU
  doesn't emulate that SD controller), plus `configure --qemu`.
  circle-stdlib is rebuilt when an option, a patch of ours or the submodule
  changed since (a stamp in its git directory), or with `--full`. Otherwise
  only `src` is rebuilt (about a minute).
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
| `-i FILE` | send FILE to the serial console (console commands) |
| `-a OPTS` | add OPTS to the kernel command line, e.g. `trace=64` |
| `-n FWD` | a USB network device, with host forwards FWD (`none` for none) |
| `-u IMG` | a USB drive of the raw image IMG |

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
lua: LuaJIT 2.1.... initialized, JIT compiler on
minidexed: Tone Generators=8, Polyphony=16
minidexed: Null sound device (no audio output)
serialmididevice: Serial MIDI disabled: UART is used for logging (logdev=ttyS1)
lua: Watchdog: Lua is stopped after 1000 ms, ...
lua: Lua main started
```

The test card's voice folder holds broken banks on purpose, so the suite's boots also
log "Invalid filename format" and "is not supported" lines.

`partm: Drive has no supported partition` is harmless: the image has no
partition table, and Circle mounts the FAT volume directly.

With `debug.profile = true`, a line every second with the longest audio chunk
shows the audio loop is running. QEMU emulates the CPU in software,
2–6× slower than a real Pi, so the percentage means nothing for real-time
performance.

### Limits

* Only the Pi 3 model is used. QEMU 8.2 has no `raspi4b`, and no QEMU version
  emulates a Pi 5. Problems specific to the Pi 4 or 5 won't show up.
* No PWM, I2S or HDMI audio emulation, so audio must use `sound.device = "null"`.
* QEMU emulates USB (`-device usb-kbd` etc.), but USB MIDI hasn't been tried.
  The network half works with QEMU 8.2 and a static address (`qemu/run.sh -n hostfwd=...`):
  connections are made and short exchanges pass, but after a burst nothing is received for
  up to half a minute, so transfers fail (Circle's `doc/qemu.txt` speaks of a patch to
  QEMU). `tests/host/tcpip` runs the same code on the host.

## Source changes that made QEMU work (fork-local)

1. **`sound.device = "null"`** (`src/audio/nullsoundbasedevice.{h,cpp}`, selected in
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
   e.g. `debug.midi_dump` and profiler output) goes there too.
   Otherwise nothing changes: the log goes to the screen.
3. **Serial MIDI yields the UART** (`src/midi/serialmididevice.{h,cpp}`). Serial MIDI
   uses the same UART (device 0, GPIO14/15). If `ttyS1` is already registered
   for logging, serial MIDI creates no UART driver and logs that it's disabled.
   Two drivers for UART 0 would fail an assertion; assertions are on, because
   Circle doesn't define NDEBUG.

These changes also apply on real hardware:
* `sound.device = "null"` runs MiniDexed without a DAC.
* Adding `logdev=ttyS1` to `cmdline.txt` gives a serial debug log on GPIO14
  (TX) and GPIO15 (RX) at 115200 baud 8N1, through a 3.3 V USB-TTL adapter.
  Serial MIDI is off while it's set.

## LuaJIT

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
* **Engine:** `CLuaEngine` (`src/lua_support/luaengine.{h,cpp}`) is a member of
  `CKernel` and is set up right after logging and the SD card, before
  config loading. Lua's `print` goes to the Circle log (module `lua`).
  Errors are logged with a traceback. Use it from core 0 only.
* **Self test:** the boot logs the LuaJIT version and whether the JIT
  compiler is on. The console command `test jit` checks that a hot loop is
  compiled, times it, and checks an FFI callback. `SD:/lua/startup.lua`, if it exists, runs at the start
  of `main.start` and may change the boot steps. To try scripts in QEMU, put
  them in `qemu/extra/lua/` and rerun `qemu/make-sd.sh`.
  `io.open("SD:/...")` works from Lua.
* **Expected log in QEMU:**

  ```
  execmem: 2048 KB at 0x8d0000
  lua: LuaJIT 2.1.... initialized, JIT compiler on
  ```

* **Kernel size:** `circle-build.sh` sets `KERNEL_MAX_SIZE`
  (0x600000, 6 MB), which covers code, data and
  bss. The build checks it and prints what is left (`kernelcheck`). A change to it
  rebuilds Circle.

### Lua modules

* **Source:** `src/lua/*.lua` (and `src/lua/*/*.lua`). They are built into the
  kernel compressed: `src/lua/embed.py` writes each module as raw deflate
  (zlib level 9) to `src/luaz/NAME.z` and generates `src/luamodules.S`
  (`.incbin`, rules in `src/LuaJIT.mk`, run on every build, both ignored by
  git). The build needs `python3`.
  * `CLuaEngine::EmbeddedSearcher` inflates a module when it is required
    (`src/support/inflate.c`, a small decoder written for this) and checks its size
    and FNV-1a hash.
  * `tests/host/inflate` tests the decoder on the host. It round-trips
    the Lua modules and generated data at every zlib level and strategy
    and feeds it truncated and corrupted streams under the address and
    undefined behaviour sanitizers.
* **`require` order:** `SD:/lua/name.lua` or `SD:/lua/name/init.lua` first
  (`CLuaEngine::SDSearcher`), then the built-in module
  (`CLuaEngine::EmbeddedSearcher`). A release's card has none,
  nor has the test card. `tools/deploy.py lua`, `lua.restore_modules` or
  `SD_LUA=copies qemu/make-sd.sh` puts copies there, to be edited without a
  rebuild (`lua/embed.py --sd` writes them, with `SD:/lua/BUILD`, the build
  stamp). A module on the SD card that does not load (a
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
* **Host testing:** the build makes a host LuaJIT, with `ffi`, of the same
  LuaJIT commit in `src/luajit-host/` (for the modules' bytecode;
  `make -C src luajit-host/src/luajit` makes only it). The host tests and
  tools find it through `tests/host/luajit.sh` (or `$LUAJIT`). Run modules
  with
  `cd src && luajit-host/src/luajit -e 'package.path="lua/?.lua;"..package.path' test.lua`.
* **Rendering on the host:** `tools/render/render.sh PERFORMANCE.lua SCORE.lua
  OUT.wav` plays a score through MiniDexed's own engine, effects and Lua
  modules into a WAV file, to design or check a sound without a Pi
  (`tools/render/render.lua` says what it leaves out;
  `tools/render/demo-score.lua` is an example score). Its `hostinc/`
  headers, which stand in for Circle's, also build the host tests.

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
  mark (64 at most) and `md_boot_marks(buf, size)` returns them all as
  "name microseconds" lines. The console's `boot` command lists them (on the
  Pi: `tools/hwconsole.py send boot`).
* On a Pi 4 at 1.5 GHz, the start-up performance is ready about 0.79 s after
  reset (measured 2026-12-18 on five boots, 16 TGs, the hardware test card
  of `notes/make-hw-sd.sh -t`). It was 0.87 s on 2026-12-13, 1.00 s on
  2026-12-17 (twice the Lua source to parse), and 4.37 s before these
  changes. With 64 TG slots (2026-12-19, the development card, three boots
  each): 32 TGs 0.833 s, 16 TGs 0.821-0.828 s. lua-1.5 (2026-12-21, after a watchdog
  reset, not a power cycle): 0.891 s on the release card (32 TGs, First Light, the DAC and
  an I2C LCD), 0.965 s on the development card (an HDMI framebuffer, its test banks); the
  kernel is ready by 0.76-0.83 s and the start-up performance takes 133-140 ms to apply on
  both. Slower than 12-19's 0.833 s, not yet traced (the HDMI merge came between):
  * The SD card is slow to read: each 512-byte sector takes about 0.23 ms,
    even within a multi-sector read (2.2 MB/s; Circle's driver copies each
    word from the controller, without DMA). FatFs reads directories and
    the FAT a sector at a time, and every file opened looks its path up
    again from the root; a name not in a folder is looked for to the
    folder's end (13-16 ms in a root folder that has had many files).
    `src/patches/circle-fatfs-cache.diff` caches 1024 single sectors (in
    `addon/fatfs/diskio.cpp`, written through): the boot took 90 ms less
    (the voice folders' listing 76 ms to 18 ms), `test fscache` 17 s, not
    55 s. A failed look in the cached root takes 1.4 ms.
  * The built-in modules are LuaJIT bytecode (lua/embed.py): loading them
    all takes about 4 ms; parsing the source took 73-98 ms.
  * `config.load` read the settings file twice and the last-good copy on
    each boot (34 ms); the copy is now compared and kept after the boot.
  * The firmware takes 0.57 s by the boot marks, but the system timer does not count from
    the reset: it starts partway through the Pi's boot ROM, EEPROM bootloader and
    firmware. Measured from outside (2026-12-21: the host's time from the console's
    `reboot` to the Pi's `md_clock_us` once it answers), 5.6-5.7 s pass before the timer
    starts on both Pi 4s, with the release card and the development card alike; a power
    cycle seemed quicker (the LCD's first text about 3 s after power on, by eye). The
    LCD's boot text is written at 0.66 s and its first screen sent by 0.79 s on the timer,
    so the wait is the Pi's own, before the kernel. The start-up performance's load
    (First Light: 140 ms) is work, not waiting between main-loop passes: its steps took
    up to 0.87 ms a 512-byte read (32 of them), 4.4 ms a TG parsed and 2.8 ms a TG applied
    (`performance.step_us`); taking several steps a pass at boot gained nothing.
    config.txt can't shorten that wait (2026-12-21, timing restarts on .233). The card
    already has boot_delay=0, disable_splash=1 and gpu_mem=16 (start4cd.elf). Against
    5.62 s as it is: without the hdmi_* lines 5.66 s, with initial_turbo=60 5.66 s.
    An empty device_tree= (no .dtb loaded) does not boot at all. What is left is the
    EEPROM bootloader's own time (its BOOT_ORDER and HDMI diagnostics are EEPROM
    settings, not config.txt's).
  * The screen, logger, SD card and mount take 0.05 s. Two changes to Circle
    made that 0.81 s shorter:
    * Circle's delay loop calibration took 0.27 s and only logs a
      "SpeedFactor". `build.sh` now turns it off (`-o NO_CALIBRATE_DELAY`).
    * The SD card driver waited 500 ms each time the card was still busy
      starting up. `src/patches/circle-emmc-poll.diff` polls it every 10 ms
      instead.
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
