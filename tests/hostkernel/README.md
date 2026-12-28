# The host kernel

MiniDexed as a program on this computer: the kernel's own C++, LuaJIT with our patch, Circle's FatFs, logger and display drivers with
ours, and the built-in Lua modules. It runs **the same tests as QEMU, by the same runner, with the same expected output**, in a
minute instead of half an hour, several at a time, and with the memory checked.

```
tests/run-all.sh --host                    # smoke, queue, every in-kernel test, eight suites
tests/run-all.sh --host sched menu         # only these
tests/run-all.sh --host --san              # with the address and undefined-behaviour sanitizers
tests/run-all.sh --host --valgrind         # memory read before it is written: slow, for a release
```

**To type at it,** as at a Pi's serial console: `tests/hostkernel/run.sh -I` (after a `tests/run-all.sh --host`, which makes it and the
card), with `-a trace=4` to see what the display is sent. The terminal, or a pipe, is the console; the clock keeps the wall's; `quit` ends
it. [`docker/mdx sim`](../../docker/README.md#a-pi-with-no-pi) does the same in the Docker image.

It is made when it is not up to date; the first time takes half a minute. It needs `g++`, `dosfstools`, `mtools` and the submodules, no Arm
toolchain and no QEMU. Each run has a folder and a card of its own in `out/runs/`, with its log.

| File | What |
|---|---|
| [`Makefile`](Makefile) | what is compiled: the folders of `src/`, and what each core's `core.mk` says. Circle and LuaJIT are copied and patched in `out/`; the submodules are not touched |
| [`host.cpp`](host.cpp) | what stands for Circle's drivers and for `kernel.cpp`: the clock, the card (an image, through FatFs), a framebuffer, pins with nothing wired, a small main loop |
| [`stubs.lua`](stubs.lua) | writes a function that returns 0 for each driver's that is still missing. `STUBS=1` in the environment says which are called |
| [`run.sh`](run.sh) | `qemu/run.sh`'s options, for `tests/run-qemu.sh` |
| [`valgrind.supp`](valgrind.supp) | what valgrind says that is harmless |
| [`util.h`](inc/circle/util.h), [`synchronize.h`](inc/circle/synchronize.h) (in `inc/circle/`) | in place of Circle's: C's string functions, and no barriers |

**Its clock is its own.** Time goes on when the code reads the clock, waits, or ends a pass of the main loop; audio is rendered when it is due.
So a run is the same each time, a wait costs next to nothing, and a busy computer fails no test. A loop that never reads the clock never ends: the
time limit ends it.

**What it cannot show,** and QEMU or a Pi must: two processor cores and interrupts (the watchdog, races), Circle's own drivers (USB, network, the
card), its heap, halts and restarts, Arm's code and floats (three tests need only pass here: `inkernel_arm` in [`lib.sh`](../lib.sh)), and speed. A tagged release always has the
whole QEMU run. A test that passes here and fails there is a fault of `host.cpp`: mend it here.
