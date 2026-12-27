# Bluetooth Low Energy: a study's probe

BLE MIDI on the Pi's own Bluetooth chip, by Apache NimBLE's host. **No kernel has it but one made with `make BLE=1`.** Whether it is to become a feature, and why it is built so: [`notes/ble.md`](../../notes/ble.md).

| File | What |
|---|---|
| [`btuart`](btuart.h) | the mini UART, which reaches the chip and leaves the full one to serial MIDI. A Pi 3 or 4; seen in QEMU only |
| [`h4`](h4.h) | the packets on that line, into NimBLE's buffers |
| [`npl.c`](npl.c), [`npl.h`](npl.h) | what NimBLE wants of an operating system, for one cooperative task |
| [`port/`](port/) | headers that NimBLE's sources find before their own: its settings (`syscfg/`), the types of `npl.c` and a silent log (`nimble/`: `nimble_npl_os.h`, `nimble_npl_os_log.h`), and an `assert` that ends Bluetooth, not the synth |
| [`service`](service.h) | what the Pi offers: the MIDI service, and Nordic's UART service if it is asked for (the probe does not) |
| [`blemidi`](blemidi.h) | MIDI in BLE packets, there and back |
| [`probe`](probe.h), [`transport.c`](transport.c) | the console's `ble`: the chip tried step by step |
| [`ble.mk`](ble.mk), [`nimble.sh`](nimble.sh) | which of NimBLE is built: for the kernel, for the host test |
| `upstream/` | NimBLE, a submodule at 1.11.0. Never edited in place |
| [`patches/`](patches/) | our diff to it, and `series`, their order ([`notes/upstream_patches.md`](../../notes/upstream_patches.md)) |

- **All of NimBLE runs in one task,** and nothing else may call it: no interrupt, no main loop.
- **Bytes from the radio are anybody's.** The host test `ble` sends thousands of bad ones under the sanitizers; run it after any change here.
- In QEMU: `BLE=1 qemu/build.sh`, then [`tests/fakebluetooth.py`](../../tests/fakebluetooth.py), a made-up chip and phone, while the console has `ble on FILE` and later `ble off`.
