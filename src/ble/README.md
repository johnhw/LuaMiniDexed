# MIDI over Bluetooth Low Energy

The Pi's own Bluetooth chip, by Apache NimBLE's host (the setting `bluetooth.midi`): an experiment. **No kernel has it but one made with `BLE=1`,** for a Pi 3 or 4. Why it is built so, and what is not known: [`notes/ble.md`](../../notes/ble.md); how to use it: [`docs/configuring.md`](../../docs/configuring.md#midi-over-bluetooth).

`BLE=1 tools/submod.sh` fetches NimBLE, which other clones do without; then `BLE=1` before [`tools/build-hw-all.sh`](../../tools/build-hw-all.sh) or [`qemu/build.sh`](../../qemu/build.sh), each time (without it the next build is the usual kernel).

| File | What |
|---|---|
| [`bluetooth`](bluetooth.h) | the task that does all: the chip asked, given its firmware, then NimBLE; the MIDI device `ble`; the natives |
| [`bleapi.h`](bleapi.h) | those natives' list, for [`luaapi.h`](../lua_support/luaapi.h) |
| [`lua/`](lua/) | [`bluetooth.lua`](lua/bluetooth.lua): when it starts, the firmware's file, what is said, the console's `bluetooth` |
| [`btuart`](btuart.h) | the mini UART, which reaches the chip and leaves the full one to serial MIDI. A Pi 3 or 4; seen in QEMU only |
| [`h4`](h4.h) | the packets on that line, into NimBLE's buffers |
| [`npl.c`](npl.c), [`npl.h`](npl.h) | what NimBLE wants of an operating system, for one cooperative task |
| [`port/`](port/) | headers that NimBLE's sources find before their own: its settings (`syscfg/`), the types of `npl.c` and a silent log (`nimble/`: `nimble_npl_os.h`, `nimble_npl_os_log.h`), and an `assert` that ends Bluetooth, not the synth |
| [`service`](service.h) | what the Pi offers: the MIDI service, alone |
| [`blemidi`](blemidi.h) | MIDI in BLE packets, there and back |
| [`transport.c`](transport.c) | NimBLE's packets to the chip |
| [`feature.mk`](feature.mk), [`nimble.sh`](nimble.sh) | how the part is built into a kernel; which of NimBLE is built, for that and for the host test |
| `upstream/` | NimBLE, a submodule at 1.11.0. Never edited in place |
| [`patches/`](patches/) | our diff to it, and `series`, their order ([`notes/upstream_patches.md`](../../notes/upstream_patches.md)) |

- **All of NimBLE runs in one task,** and nothing else may call it: no interrupt, no main loop. A MIDI message to send waits in the device's queue.
- **Whatever fails ends it** (`CBluetooth::Fail`), with a reason in words, and it is not tried again by itself.
- **Bytes from the radio are anybody's.** The host test `ble` sends thousands of bad ones under the sanitizers; run it after any change here.
- The whole kernel: [`tests/run-bluetooth.sh`](../../tests/run-bluetooth.sh), in QEMU with a made-up chip and phone.
