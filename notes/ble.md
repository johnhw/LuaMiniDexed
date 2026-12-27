# Bluetooth Low Energy: MIDI, and a console

> **Read it** before you build anything for Bluetooth, or answer whether MiniDexed can have it.
> **State:** a study (27 December 2026), and a probe that no usual kernel has ([`src/ble/`](../src/ble/README.md), `make BLE=1`). It has met a made-up chip and phone, no real one.
> **In short:** BLE MIDI is workable on a Pi 3 and 4: NimBLE's host runs in one task, and the mini UART reaches the chip, so serial MIDI keeps its own. A Pi 5 needs one more driver. It is for a tablet or phone without a cable, not for tight playing.
> A console over BLE is not worth it: telnet and serial do more, and it would be a door for anybody within ten metres. Next: the probe on the real Pi.

## The chip

| Model | Chip, its firmware | Pins to it | Workable |
|---|---|---|---|
| 1, 2, Zero | none | | with a USB dongle only |
| Zero W | BCM43430A1 | GPIO 30 to 33 | not for us: one core, no network in our kernel |
| 3 B | BCM43430A1 | GPIO 32, 33: no handshake | likely; bytes are lost if core 0 is held for over 0.17 ms (reckoned) |
| 3 A+, B+ | BCM4345C0 | GPIO 30 to 33 | yes |
| Zero 2 W | 43430A1 or B0 | GPIO 30 to 33 | likely |
| 4 B; 400 | BCM4345C0; C5 | GPIO 30 to 33 | yes |
| 5 | BCM4345C0 | GPIO 24 to 27, on a UART of another kind | after a driver for that |

From Raspberry Pi's [device trees](https://github.com/raspberrypi/linux/tree/rpi-6.12.y/arch/arm/boot/dts/broadcom) and [firmware links](https://github.com/RPi-Distro/bluez-firmware/blob/master/debian/bluez-firmware.links).

- **The UART.** Linux gives the chip the full one, which is our serial MIDI's (GPIO 14 and 15). The mini UART, which we do not use, reaches it too, and Raspberry Pi OS can run it so at 460,800. **Serial MIDI and the log stay as they are.** Its rate follows the core's clock, so `config.txt` must hold that still (`enable_uart=1`; to be seen on a Pi 4).
- **The firmware** (64 KB on a Pi 4) goes over that line at each start. We may ship it, for use with their chips: [Cypress's licence](https://github.com/RPi-Distro/bluez-firmware/blob/master/debian/firmware/broadcom/LICENSE.cypress), as for the Wi-Fi's, and Synaptics's for a Zero 2 W.
- **Wi-Fi** shares chip and antenna. On a Pi 3 and Zero W people report lost packets and links ([Linux 1444](https://github.com/raspberrypi/linux/issues/1444)). RTP-MIDI and FTP beside it are to be measured.
- **A USB dongle** does without all that. Circle's driver (left out of our build) has commands and events only; the data is to be written.

## The software

**Others** ([Circle, issue 203](https://github.com/rsta2/circle/issues/203)): rsta2 had NimBLE's example answer a PC with a dongle on a Pi 4 (2021); with the Pi's own chip it worked on a 400, not on his 4 B, and he stopped. (A guess: the chip had no firmware loaded.) sebastienNEC plays BLE MIDI as the central on a Zero W, with a Nordic UART
beside it, on NimBLE 1.0. omersiar loaded the firmware on a 3 A+ (2025), once the handshake pins were set. Their code (`omersiar/libbt`) is no longer public.

**NimBLE** ([Apache 2.0](https://github.com/apache/mynewt-nimble), 1.11.0 of this month) may go into a GPL 3 program. **BTstack may not:** its licence forbids commercial use. **Our own** would be 900 to 1,200 lines (a guess) for a peripheral with no pairing; but all of it reads what a radio sends, and pairing or a keyboard would triple it. So NimBLE, its host only. The probe showed:

- It compiles for 64 and 32 bits with no change, on 210 lines of ours ([`npl.c`](../src/ble/npl.c)). One task runs all of it, and reads the line itself while it waits for an answer.
- Its asserts end Bluetooth, not the synth. Its reader of the line asserts on noise, so ours takes its place ([`h4.h`](../src/ble/h4.h)).
- The host test [`ble`](../tests/host/ble/): a made-up phone finds the service, plays, is sent to, goes, comes back. 30,000 links of bad packets under the sanitizers: nothing found. A chip that sends nonsense made it read a null pointer: [one diff](../src/ble/patches/nimble-stale-answer.diff).
- In QEMU, which has the mini UART, the whole kernel loaded a firmware file into [a made-up chip](../tests/fakebluetooth.py), advertised, took 100 notes from its phone, lost no byte, and fell silent when told.

## Is it good for playing?

A packet waits for the next connection event, and the other side chooses how often: iOS 11.25 ms at the least, macOS 7.5 ([CME](https://www.cme-pro.com/the-truth-about-bluetooth-midi/)); Windows has only been seen to give 15, where 3% of one keyboard's notes came a whole turn late ([Microsoft](https://microsoft.github.io/MIDI/kb/ble-midi-transport-architecture/)).
Key to sound, [measured in 2019](https://www.nime.org/proceedings/2019/nime2019_paper006.pdf): USB MIDI 4.1 ms (deviation 0.4), BLE MIDI 7.5 (1.8), RTP-MIDI by Wi-Fi 8.5 (8.0). So each note is 0 to 15 ms late, by another amount: fine for pads, sequences and knobs, felt in fast playing. The packets' timestamps can even it out, at the price of a whole turn for every note; we would play at once.

- **The Pi connected to** (peripheral): iPhone, iPad, Mac, Android, Linux, a WIDI dongle, Windows 11 25H2 (a preview). The easier, and what most want. That these come without pairing is what others report.
- **The Pi connects** (central) to a Bluetooth keyboard: search, a menu to choose, remember, try again, most likely pair. Twice the work. A WIDI dongle on USB or serial does it today.

## What it costs

- **Off:** no interrupt, no task, no byte to the chip, which has power from the start as today and is silent. Never on in a safe boot or a lockdown.
- **The kernel:** 107 KB more on a Pi 4 (948 KB still free); 14 KB static, a stack of 32 KB, the firmware while it loads.
- **On (reckoned):** up to an interrupt a byte, 1,300 a second under hard playing, 0.3% of core 0. The start waits for nothing: the firmware takes 6 s in its own task.

## Security, and the console

**MIDI without pairing:** anybody in range can play it, as anybody on the network can with RTP-MIDI. Off by default; scripts by SysEx refused, as from the network.

**A Lua console** can do anything. It would need a passkey on the display, Secure Connections only, a window after a button, and bonds in a file (forgotten on a read-only card): NimBLE's security part (23 KB) and Mbed TLS, one more submodule. It helps only where there is neither network nor cable.

**The name:** only members of the Bluetooth SIG may sell what bears it, and a design not yet qualified costs [12,000 dollars](https://www.bluetooth.com/fee-schedule/). Rsta2 took his own code out because, as he reads it, only members may work from the specification; with NimBLE we work from its code. The user has to decide whether this is acceptable; who sells boxes with it on must be told.

## The verdict

**MIDI: workable, and worth it for who has a tablet,** as an experiment that is off. **The console: workable, not worth it.** To keep up: a submodule with one diff, none to Circle, some 1,000 lines of ours.

| Step | What | Work (guesses, a developer's days) |
|---|---|---|
| 1 | the probe on the Pi 4, then with a phone. Stop here if the clock or Wi-Fi fails | half |
| 2 | peripheral on a Pi 3 and 4: a device `ble` in [`midi/`](../src/midi/README.md), `bluetooth.midi`, MIDI out, notes let go when it goes, Problems | 4 to 6 |
| 3 | with an iPad, a Mac, Android, Windows, and beside Wi-Fi; delays measured | 2 to 4 |
| 4 | central with pairing; a Pi 5 | 8 to 12; 3 to 5 |

## The probe

The console's `ble` ([`probe.h`](../src/ble/probe.h)) uses the mini UART and GPIO 30 to 33, never the chip's power lines, so Wi-Fi's half is not reset. **Not yet run on a real Pi:**

1. Build with `BLE=1` from a commit. Copy the image as `kernel8-try.img`, and a `tryboot.txt`: the card's `config.txt` with that kernel and `enable_uart=1` under `[pi4]`. Start it once: `lua require("native").md_tryboot()`. **Not `deploy.py try`,** which installs it: this way any restart brings the old kernel and clock back.
2. First the way back: `lua require("sched").after(600000, function() require("native").md_reboot() end)`: a restart in ten minutes, Wi-Fi or not. If the main loop hangs, the watchdog does it.
3. `ble ask`: the chip's name, version and address, and the core's clock. An FTP upload, for Wi-Fi.
4. `BCM4345C0.hcd` to the card's root; `ble load SD:/BCM4345C0.hcd`. The upload again.
5. `ble on SD:/BCM4345C0.hcd`: "Advertising as MiniDexed". A phone connects and plays (heard as serial MIDI); the log says how far apart the packets came. The upload meanwhile.
6. `ble off`, a restart, the three files deleted.

**What could go wrong:** Wi-Fi dies as Bluetooth's firmware starts. Steps 1 and 2 bring it back, unless the chip keeps a bad state over a restart without a power cut. That is unlikely, and unknown: do it on a day when somebody can pull the plug.
