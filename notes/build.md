# Building MiniDexed and running it in QEMU

> **Read it** to set up a computer, to build for QEMU or a Pi, to put a kernel on one, or to debug. To run the tests alone, [`tests/README.md`](../tests/README.md) is enough: [`tests/test.sh`](../tests/test.sh) fetches and builds what it needs.
> **State:** as it is done now, on Linux or WSL2 (x86_64, Debian or Ubuntu). [`tools/README.md`](../tools/README.md) lists the scripts.
> **In short:** build in a clone on a Linux file system, one for each job, with that clone's own scripts: `qemu/build.sh`, or `tools/build-hw-all.sh "$PWD" 4` and then `tools/deploy.py try`.
> A Lua module copied to the card and edited there takes the built-in one's place.

**Parts:** [Where to build](#where-to-build), [One-time setup](#one-time-setup), [Refreshing a Pi during development](#refreshing-a-pi-during-development),
[Hardware build (all Pi models)](#hardware-build-all-pi-models), [QEMU (headless boot, startup and debug testing)](#qemu-headless-boot-startup-and-debug-testing),
[What QEMU needs of the source](#what-qemu-needs-of-the-source), [LuaJIT](#luajit), [Debugging](#debugging).

## Where to build

Build in a clone on a Linux filesystem, with LF line endings:

* Bash can't run scripts with CRLF line endings. A checkout made by git on
  Windows, or kept in a Windows folder, usually has them.
* Building on a Windows drive from WSL (`/mnt/c/...`) is slow.

**One clone for each job,** made in seconds from one that is built, and everything run with its own scripts:

```
tools/clone-built.sh ~/build/MiniDexed-qemu ~/build/w-NAME w-NAME     # FROM TO BRANCH
```

FROM is one whose last build is of the kind you want, QEMU's or that Pi's. Why so strictly: [`agents.md`](agents.md#clones-and-kernels). `~/build/MiniDexed` is
for a release's kernels (same steps as CI).

If you must edit in a Windows checkout, copy it into a Linux clone and build there:

```
tools/sync-to-build-clone.sh ~/build/w-NAME        # (named: it overwrites and deletes there)
```

It copies tracked files and untracked ones that aren't ignored, uncommitted changes included, turns CRLF into LF, writes only what differs, deletes what this tree has
deleted, and leaves the submodules alone. If the script itself has CRLF line endings: `tr -d '\r' < tools/sync-to-build-clone.sh | bash -s -- [DEST]`.

circle-stdlib is configured in place, so switching one clone between hardware
and QEMU builds all of it again each time.

## One-time setup

### Packages

**First, and after any change to the machine: `tools/check-setup.sh [light|medium|full|release]`** says what is there and what is
missing, with how to get it. `tests/test.sh` runs it too, and refuses `full` without all of it: a QEMU too old fails every test with
words that point elsewhere ("QEMU printed nothing").

```
sudo apt-get install -y make gcc g++ git wget xz-utils python3   # usually there already
sudo apt-get install -y texinfo                         # makeinfo: newlib build fails without it
sudo apt-get install -y qemu-system-arm dosfstools mtools  # QEMU + SD image tools
sudo apt-get install -y valgrind                        # the full tranche's valgrind row
# node 20 or newer: the patch editor's tests (light) and the live page's (full). Ubuntu 22.04's own nodejs is 12, which
# has no node --test: NodeSource's (https://github.com/nodesource/distributions) or nvm instead; tools/check-setup.sh says
sudo apt-get install -y nodejs
sudo apt-get install -y fdisk zip                       # sfdisk and zip: the release's image and zips
sudo apt-get install -y gdb-multiarch                   # GDB for AArch64 (see Debugging)
sudo apt-get install -y gcc-multilib                    # gcc -m32: LuaJIT host tools for 32-bit builds
```

- **QEMU 8.2 or newer, with usb-redir** (Ubuntu 24.04's). Ubuntu 22.04's, 6.2, boots the kernel and prints nothing on the serial
  port; and `usbmidi` and `remote` attach their keyboard by usb-redir. On 22.04 build it: QEMU 8.2's source,
  `configure --target-list=aarch64-softmmu --enable-slirp --enable-usb-redir --disable-guest-agent --disable-tools --disable-docs`,
  with glib, pixman, slirp, libusbredirparser and libusb's development packages, and meson and ninja (`pip install --user`).
- **clang-tidy,** for `tools/lint.sh` (medium): `tools/lint.sh --fetch`, a pinned version into `~/toolchains`. Without it `lint` is NOT TESTED.
- **Emscripten,** for the patch editor's engine ([`patch_editor/wasm/build.sh`](../patch_editor/wasm/build.sh)), needed when the sound code it is built
  from changes (the editor's tests say so): `git clone https://github.com/emscripten-core/emsdk ~/build/emsdk`, then in it
  `./emsdk install latest && ./emsdk activate latest`. The script finds it there.
- **No root?** (sudo asks for a password, and nobody is there): `apt-get download PACKAGE` and `dpkg -x PACKAGE.deb ~/sys/root` work
  without it; put `~/sys/root/usr/bin` on `PATH` and its libraries on `LD_LIBRARY_PATH`, and fix the `.so` links that point at
  a runtime library the system has. `gcc -m32` then lacks `/lib/ld-linux.so.2`: link LuaJIT's 32-bit tools statically, by a `gcc`
  first on `PATH` that adds `-static` and the 32-bit libraries' folders when it is given `-m32`. Done so on 28 December 2026; ask
  the user to install the packages if that is quicker.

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
archive unpacks to ([`tools/toolchain.sh`](../tools/toolchain.sh), which also holds the version); set
`TOOLCHAIN_DIR` to the folder that holds them, or put a toolchain on `PATH`, to
use another.

### Clones

```
mkdir -p ~/build && cd ~/build
git clone <this repository> MiniDexed
(cd MiniDexed && bash tools/submod.sh)         # fetches submodules at pinned commits
cp -a MiniDexed MiniDexed-qemu                 # second clone, submodules included
```

`<this repository>` is the local one (the Windows tree, `/mnt/c/...`) when it has commits that are not pushed: GitHub's lacks them.
The builds put our diffs on the submodules, which then show as modified: that's expected. To follow a pin that has moved, run
[`tools/submod.sh`](../tools/submod.sh) again.

## Refreshing a Pi during development

1. Commit (builds are told apart by `git describe` and their synth cores, read from the image), then build in the job's own clone. A stray file in [`src/lua/`](../src/lua/) is built into the kernel.
   ```
   cd ~/build/w-NAME && tools/build-hw-all.sh "$PWD" 4
   ```
2. Put the kernel on the card with **the same clone's** `deploy.py`, which refuses one of another commit:
   ```
   MINIDEXED_IP=<address> tools/deploy.py try      # or, at a Pi beside you: kernel
   ```
   On a Pi nobody can power-cycle use `try`: the kernel boots once on trial (the
   firmware's tryboot), and becomes the card's only if it comes up as the new build.
   The kernel is then copied to its
   place, read back, and seen to start; if any of that fails it says what runs and what is on the card.
   A card that is read-only (`boot.mode`) refuses the copy: `tools/deploy.py reboot normal`
   first, which opens it for one boot (`try` keeps it open through its trial).
   With other synths beside the DX7: `SYNTH_CORE="$(tools/synths.sh)"` for all that a release has, or `SYNTH_CORE="dexed pad sid" tools/build-hw-all.sh "$PWD" 4`, and the same `SYNTH_CORE` for `deploy.py`, which compares
   the Lua modules. The kernel has the usual name ([`src/cores/README.md`](../src/cores/README.md)).
3. After a change to the Lua modules only, `tools/deploy.py lua FILE...` puts them on the card
   and resets Lua, with no kernel build.

**Copies of the Lua modules on the card take the built-in ones' place.** A release's card
has none; nor have those [`tools/make-hw-sd.sh`](../tools/make-hw-sd.sh) and [`qemu/make-sd.sh`](../qemu/make-sd.sh) make. They come from:

- `tools/deploy.py lua`: your own edits;
- `lua.restore_modules = true`: at each boot, those not on the card, to be edited there;
- `SD_LUA=copies qemu/make-sd.sh`: all of them.

A copy's last line (`--@ as built: 1A2B3C4D`) has the hash of the text before it. While it still fits, the copy is not
used: the built-in module is. Once it is edited it is used, with a warning in the log if it was another build's. A file
without that line is yours, and is used. `deploy.py kernel`, `try` and `lua-sync` replace the unedited ones
(saved in the clone's `sdcard/lua-backup-TIME/`) and keep the edited ones. Copies of lua-1.6 and before
have no such line: `SD:/lua/BUILD` says which build they came from, and `SD:/lua/MANIFEST` each one's SHA-1 (with no
`MANIFEST`, every one is used). To run only the built-in modules, delete `SD:/lua/*.lua` except
`startup.lua`.

## Hardware build (all Pi models)

```
tools/build-hw-all.sh "$PWD"          # all models, ~20 min, in this clone
tools/build-hw-all.sh "$PWD" 4        # Pi 4 only
```

This calls [`tools/build.sh`](../tools/build.sh) once per model, as CI does. `tools/build.sh` rebuilds
circle-stdlib from scratch each time. Given another clone (with nothing said, `~/build/MiniDexed`), it copies this tree into that one first. The kernels end up in
the clone's `sdcard/`:

| Model | Kernel |
|---|---|
| Pi 5 | `kernel_2712.img` |
| Pi 4 | `kernel8-rpi4.img` |
| Pi 3 | `kernel8.img` |
| Pi 2 | `kernel7.img` |
| Pi 1 / Zero | `kernel.img` |

A full SD card also needs the Circle boot files, `config.txt`, `minidexed.lua`,
`performance.lua`, the performances and the WLAN firmware.
[`tools/make-hw-sd.sh`](../tools/make-hw-sd.sh) makes a Pi 4 card image with all of them (see its usage).

## QEMU (headless boot, startup and debug testing)

Scripts are in [`qemu/`](../qemu/). Run them from inside the QEMU clone:

```
cd ~/build/MiniDexed-qemu
qemu/build.sh            # configures circle-stdlib for QEMU if needed (~5 min first time), then builds src
qemu/make-sd.sh          # creates qemu/out/sd.img (FAT32, 64 MB) from src/config/minidexed.lua and tests/data/performance.lua
qemu/run.sh -t 30        # boot for 30 s; log on the terminal
```

* [`qemu/build.sh`](../qemu/build.sh) uses the same options as [`tools/build.sh`](../tools/build.sh) with `RPI=3` (both take
  them, and the patches, from [`tools/circle-build.sh`](../tools/circle-build.sh)), minus `USE_SDHOST` (QEMU
  doesn't emulate that SD controller), plus `configure --qemu`.
  circle-stdlib is rebuilt when an option, a patch of ours or the submodule
  changed since (a stamp in its git directory), or with `--full`. Otherwise
  only `src` is rebuilt (about a minute).
* [`qemu/make-sd.sh`](../qemu/make-sd.sh) sets `sound.device = "null"`. Arguments change settings,
  named as in the old `minidexed.ini` (`tools/ini2lua.py config --set`):
  `qemu/make-sd.sh ProfileEnabled=1 MIDIDumpEnabled=1`. Files in
  `qemu/extra/` are copied to the image root, e.g. `qemu/extra/sysex/voice/*.syx`.
* [`qemu/run.sh`](../qemu/run.sh) options:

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
| `-b SOCK` | the mini UART, which goes to the Bluetooth chip, on the unix socket SOCK ([`tests/fakebluetooth.py`](../tests/fakebluetooth.py)); a kernel of `BLE=1 qemu/build.sh` |
| `-k SOCK` | a USB device whose far end listens on the unix socket SOCK ([`tests/usbmididev.py`](../tests/usbmididev.py)) |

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
logger: Circle 51.1.1 started on Raspberry Pi 3 Model B 1GB (AArch64)
emmc: Found a valid version 2.00 SD card
execmem: 2048 KB at 0x8d0000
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
* USB is the Pi 3's controller. Keyboards and drives are QEMU's own (`-device usb-kbd`); a USB
  MIDI keyboard is [`tests/usbmididev.py`](../tests/usbmididev.py), over usb-redir.
* The network half works with QEMU 8.2 and a static address (`qemu/run.sh -n hostfwd=...`):
  connections are made and short exchanges pass, but after a burst nothing is received for
  up to half a minute, so transfers fail. [`tests/host/tcpip`](../tests/host/tcpip/) runs the same code on the host.
* No Wi-Fi.

## What QEMU needs of the source

- **`sound.device = "null"`** (`src/audio/nullsoundbasedevice.{h,cpp}`) drains the sound queue at
  the sample rate from a 100 Hz timer. With a real device QEMU hangs: its DMA model ignores
  the pacing signal, and Circle's sound buffers are a loop of transfers, which then never ends,
  inside one register write and with QEMU's global lock held (only `kill -9` stops it).
- **`logdev=ttyS1`** on the command line: the UART is the log and the Lua console, at 115200 baud
  ([`src/core/circle_stdlib_app.h`](../src/core/circle_stdlib_app.h)). Serial MIDI uses the same UART, so it is off then.

Both work on a real Pi too: without a DAC, and for a serial log on GPIO14 (TX) and GPIO15
(RX), 8N1, through a 3.3 V adapter.

## LuaJIT

* **Build:** [`src/LuaJIT.mk`](../src/LuaJIT.mk) cross-builds the [`LuaJIT/`](../LuaJIT/) submodule (v2.1) with
  LuaJIT's own Makefile into `LuaJIT/src/libluajit.a` (`TARGET_SYS=Other`,
  static). Its host tools need the target's pointer size, hence
  `gcc -m32` (`gcc-multilib`) for Pi 1/2. `make clean` cleans LuaJIT too,
  since [`tools/build.sh`](../tools/build.sh) switches architecture between models.
* **Bare-metal settings:** `LUAJIT_USE_SYSMALLOC` (no `mmap`),
  `LUAJIT_NO_UNWIND` (no DWARF unwinder), `LUAJIT_SECURITY_PRNG=0`,
  `LUAJIT_MCODE_EXTERNAL` + `LUAJIT_SECURITY_MCODE=0` (see below).
* **JIT and executable memory (64-bit only):** Circle maps everything above
  `_etext` as non-executable. [`src/lua_support/execmem.cpp`](../src/lua_support/execmem.cpp) allocates a 2 MB pool early
  (so it's within the ±128 MB branch range of LuaJIT's interpreter) and
  clears PXN in its page-table entries. [`src/patches/luajit-baremetal.diff`](../src/patches/luajit-baremetal.diff)
  adds `lj_mcode_ext_alloc`/`lj_mcode_ext_free` hooks to LuaJIT for this,
  used by the JIT and by FFI callbacks.
* **32-bit (Pi 1/2):** interpreter only (`LUAJIT_DISABLE_JIT`), no FFI
  callbacks. Enabling the JIT there needs execmem support for the 32-bit
  page tables, and a real cache sync: `__clear_cache` does nothing on
  bare-metal `arm-none-eabi`.
* **Engine:** `CLuaEngine` (`src/lua_support/luaengine.{h,cpp}`) is a member of
  `CKernel` and is set up right after logging and the SD card, before
  config loading. Lua's `print` goes to the Circle log (module `lua`).
  Errors are logged with a traceback. Use it from core 0 only.
* **Self test:** the boot logs the LuaJIT version and whether the JIT compiler is on. The
  console command `test jit` checks that a hot loop is compiled, times it, and checks an FFI
  callback. `SD:/lua/startup.lua`, if it exists, runs at the start of `main.start` and may
  change the boot steps. To try scripts in QEMU, put them in `qemu/extra/lua/` and rerun
  [`qemu/make-sd.sh`](../qemu/make-sd.sh). `io.open("SD:/...")` works from Lua.
* **Kernel size:** [`tools/circle-build.sh`](../tools/circle-build.sh) sets `KERNEL_MAX_SIZE`
  (0x800000, 8 MB; 6 until 1 January 2027, when the DX7 alone had 0.5 MB left), which covers code, data and
  bss. The build checks it and prints what is left (`kernelcheck`). A change to it
  rebuilds Circle.

### Lua modules

* **Source:** `src/lua/*.lua` (and `src/lua/*/*.lua`). They are built into the
  kernel compressed: [`src/lua/embed.py`](../src/lua/embed.py) writes each module as raw deflate
  (zlib level 9) to `src/luaz/NAME.z` and generates `src/luamodules.S`
  (`.incbin`, rules in [`src/LuaJIT.mk`](../src/LuaJIT.mk), run on every build, both ignored by
  git). The build needs `python3`.
  * `CLuaEngine::EmbeddedSearcher` inflates a module when it is required
    ([`src/support/inflate.c`](../src/support/inflate.c), a small decoder written for this) and checks its size
    and FNV-1a hash.
  * [`tests/host/inflate`](../tests/host/inflate/) tests the decoder on the host. It round-trips
    the Lua modules and generated data at every zlib level and strategy
    and feeds it truncated and corrupted streams under the address and
    undefined behaviour sanitizers.
* **`require` order:** `SD:/lua/name.lua` or `SD:/lua/name/init.lua` first
  (`CLuaEngine::SDSearcher`; which copies are used: Refreshing a Pi, above), then the built-in
  module (`CLuaEngine::EmbeddedSearcher`). A copy that does not load is logged and the built-in one
  used. Safe mode uses only the built-in ones. Tracebacks name them `lua/name.lua`, the card's
  `SD:/lua/name.lua`. [`tests/run-sdlua.sh`](../tests/run-sdlua.sh) tests this.
* **Calling Lua from C++:** push the arguments, then
  `m_Lua.CallFunction ("module", "function", nArgs, nResults)`.
* **Host testing:** the build makes a host LuaJIT, with `ffi`, of the same
  LuaJIT commit in `src/luajit-host/` (for the modules' bytecode;
  `make -C src luajit-host/src/luajit` makes only it). The host tests and
  tools find it through [`tests/host/luajit.sh`](../tests/host/luajit.sh) (or `$LUAJIT`). Run modules
  with
  `cd src && luajit-host/src/luajit -e 'package.path="lua/?.lua;"..package.path' test.lua`.
* **Rendering on the host:** `tools/render/render.sh PERFORMANCE.lua SCORE.lua
  OUT.wav` plays a score, or a MIDI file, on the simulated Pi ([`tests/hostkernel/`](../tests/hostkernel/README.md)) into a WAV file, to design
  or check a sound without a Pi: every synth core, effect and script
  ([`tools/render/play.lua`](../tools/render/play.lua) says how a score is written;
  [`tools/render/demo-score.lua`](../tools/render/demo-score.lua) is an example). [`hostinc/`](../tools/render/hostinc/), beside it,
  has the headers that stand in for Circle's in the host tests.

## Debugging

* **GDB:** run `qemu/run.sh -g` in one terminal, then in another:
  `gdb-multiarch src/kernel8.elf -ex 'target remote :1234'`, then `break ...`
  and `continue`.
  * Ubuntu's plain `gdb` is x86-only (`set architecture aarch64` fails).
  * The toolchain's `aarch64-none-elf-gdb` needs `libncursesw.so.5`, which
    Ubuntu 24.04 doesn't have. Use `gdb-multiarch`.
* **Finding where a hang is when GDB and the monitor are unresponsive.** Use this when QEMU's
  main loop is starved, as by the sound DMA (above): trace translated blocks, then map the
  last addresses to source.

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
  * Use `timeout`, which `qemu/run.sh -t` does for you, or the PID: never `pkill -f` ([`agents.md`](agents.md#shells-and-background-work), Shells).
  * A wedged QEMU only dies with `-9`.
* **Boot time:** `BootMark(name)` ([`src/support/bootmark.h`](../src/support/bootmark.h); `md_boot_mark` in Lua) marks a step on
  the system timer, and the console's `boot` lists them. The figures: [`performance.md`](performance.md).
