# Bluetooth Low Energy: MIDI, and a console

> **Read it** before you change MIDI over Bluetooth ([`src/ble/`](../src/ble/README.md)), try it on a Pi, or put it in a release.
> **State:** built, an experiment, off by default, and only in a kernel made with `BLE=1` for a Pi 3 or 4. It works on a Pi 4 with an iPhone or iPad.
> **In short:** a tablet, phone or computer connects to the Pi and plays it. NimBLE's host runs in one task, and the mini UART reaches the chip, so serial MIDI keeps its own. A fault ends Bluetooth, never the synth, and is not tried again by itself.
> A console over it was weighed and left out. Tried on a Pi 4: [the trial on a real Pi](#the-trial-on-a-real-pi).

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
- **Wi-Fi** shares chip and antenna. People report lost packets and links on a Pi 3 ([Linux 1444](https://github.com/raspberrypi/linux/issues/1444)): RTP-MIDI and FTP beside it are to be measured.
- **A USB dongle** does without all that. Circle's driver has commands and events only; the data is to be written.

## The software

**Others** ([Circle, issue 203](https://github.com/rsta2/circle/issues/203)): rsta2 had NimBLE's example answer a PC with a dongle on a Pi 4; with the Pi's own chip a 400 worked and his 4 B did not (a guess: no firmware loaded), and he stopped.
sebastienNEC has BLE MIDI as the central on a Zero W, with a Nordic UART beside it, on NimBLE 1.0. omersiar loaded the firmware on a 3 A+ (2025). Their code (`omersiar/libbt`) is no longer public.

**NimBLE** ([Apache 2.0](https://github.com/apache/mynewt-nimble), 1.11.0 of this month) may go into a GPL 3 program. **BTstack may not:** its licence forbids commercial use. **Our own** would be 900 to 1,200 lines (a guess) with no pairing, all of it reading what a radio sends, and three times that with it. So NimBLE, its host only. What was seen:

- It compiles for 64 and 32 bits with no change, on 210 lines of ours ([`npl.c`](../src/ble/npl.c)). One task runs all of it.
- Its asserts end Bluetooth, not the synth. Its reader of the line asserts on noise, so ours takes its place ([`h4.h`](../src/ble/h4.h)).
- The host test [`ble`](../tests/host/ble/): a made-up phone finds the service, plays, is sent to, goes, comes back. 30,000 links of bad packets under the sanitizers: nothing found. A chip that sends nonsense made it read a null pointer: [one diff](../src/ble/patches/nimble-stale-answer.diff).
- In QEMU, which has the mini UART, the whole kernel is run with [a made-up chip and phone](../tests/run-bluetooth.sh).

## Is it good for playing?

A packet waits for the next connection event, and the other side chooses how often: iOS 11.25 ms at the least, macOS 7.5 ([CME](https://www.cme-pro.com/the-truth-about-bluetooth-midi/)); Windows has only been seen to give 15, where 3% of one keyboard's notes came a whole turn late ([Microsoft](https://microsoft.github.io/MIDI/kb/ble-midi-transport-architecture/)).
Key to sound, [measured in 2019](https://www.nime.org/proceedings/2019/nime2019_paper006.pdf): USB MIDI 4.1 ms (deviation 0.4), BLE MIDI 7.5 (1.8), RTP-MIDI by Wi-Fi 8.5 (8.0). So each note is 0 to 15 ms late, by another amount: fine for pads, sequences and knobs, felt in fast playing. Their timestamps can even that out, for a whole turn's delay on each; we would play at once.

- **The Pi connected to** (peripheral): iPhone, iPad, Mac, Android, Linux, a WIDI dongle, Windows 11 25H2 (a preview). The easier, and what most want. That these come without pairing is what others report.
- **The Pi connects** (central) to a Bluetooth keyboard: twice the work, most likely with pairing. A WIDI dongle on USB or serial does it today.

## What it costs

- **Off:** no interrupt, no task, no byte to the chip, which has power from the start as today and is silent. Never on in a safe boot or a lockdown. A usual kernel has none of it but the setting and a word that it is not there.
- **The kernel, with it:** 107 KB more on a Pi 4 (948 KB still free); 14 KB static, a stack of 32 KB, the firmware while it loads.
- **On (reckoned):** up to an interrupt a byte, 1,300 a second under hard playing, 0.3% of core 0. The start waits for nothing: the firmware takes 6 s in its own task.

## Security

**There is no pairing:** anybody in range can play it, as anybody on the network can with RTP-MIDI, and one at a time. So it is off by default, and scripts by SysEx are refused as from the network.

**Licences:** NimBLE's code is Apache 2.0, which may go into a GPL 3 program. The Bluetooth SIG's membership terms are about the name and about products sold; they are looked at again if this goes into a release's standard kernel.

**No console over it** (Nordic's UART service), though it would be little code. A Lua console can do anything, so it would need a passkey on the display, Secure Connections only, a window after a button, and bonds in a file: NimBLE's security part (23 KB) and Mbed TLS, one more submodule. It would help only where there is neither
network nor cable; telnet, the serial port and scripts over MIDI do more.

## How it goes

`bluetooth.midi` on: 5 s after the boot [`bluetooth.lua`](../src/ble/lua/bluetooth.lua) looks for `enable_uart=1` and starts the task ([`bluetooth.h`](../src/ble/bluetooth.h)). That resets the chip, asks what it is, waits for its file, which Lua reads 8 KB at a time, loads it, sets the address and starts NimBLE.
**Stopped, with a reason in Problems,** by: no answer, an unknown chip, no file or a wrong one, a line that takes nothing or brings nonsense, 10 s without a word, a clock that moved by 2%, an assert of NimBLE's (then until the Pi's next start). Each end makes the chip silent and lets go of what was held. Before a reboot the chip gets a last reset.

**Later, if it is wanted:** a Pi 5 (3 to 5 days, a guess); the Pi connecting to a keyboard, with pairing (8 to 12).

## The trial on a real Pi

**Done on 1 January 2027,** on a Pi 4, all but step 6's `notelag.lua`. It works, both ways:

- **The chip answered only once the line's handshake was turned round** (`CNTL_HANDSHAKE`, [`btuart.cpp`](../src/ble/btuart.cpp)): low is ready, for both sides. `enable_uart=1` is enough. Its firmware takes 6.2 s.
- **An iPhone or iPad** found it in GarageBand and in MIDI Wrench, with no pairing: an interval of 15 ms. 120 notes and 470 other messages came, no byte was lost on the line, no chunk was late; a note waited 0.08 ms on the Pi, 0.29 at the most. A scale from the Pi was heard in GarageBand, and all that came was echoed. (GarageBand itself sent no notes.)
- **Wi-Fi beside it:** 2 MB up in 4.7 to 6.7 s and down in 0.6 to 0.8 s, as without it, and whole.
- **Mended by it too:** the chip is left at the rate that the next start begins with (`on` after `load` had no answer), and its name is asked by the right command. The made-up chip had the same mistake in it.
- **Not tried:** a Mac, Android, Windows; a real phone that goes with a note held (the made-up one does); a Pi 3 or Zero 2 W; `bluetooth.midi = true` from the boot.

**To do it again,** on a day when somebody can pull the plug: Wi-Fi is the same chip's. The mini UART and GPIO 30 to 33 are used, never the chip's power lines.

1. Build with `BLE=1` from a commit. Copy the image as `kernel8-try.img`, and a `tryboot.txt`: the card's `config.txt` with that kernel and `enable_uart=1`. The setting stays off. `lua require("native").md_tryboot()` starts it once. **Not `deploy.py try`,** which installs it: this way any restart brings the old kernel and clock back.
   (The setting's check reads `config.txt`, so for this one start: `lua require("bluetooth").ConfigTxt = "SD:/tryboot.txt"`.)
2. First the way back: `lua require("sched").after(600000, function() require("native").md_reboot() end)`: a restart in ten minutes, Wi-Fi or not. If the main loop hangs, the watchdog does it.
3. `lua require("bluetooth").Firmware = "SD:/%s.hcd"`, and `BCM4345C0.hcd` in the card's root (`firmware/` is not touched).
4. `bluetooth ask`, then `bluetooth` for what it said: the chip's name, version and address, and the core's clock. An FTP upload, for Wi-Fi.
5. `bluetooth load`; `bluetooth`; the upload again.
6. `bluetooth on`: "to be found as ...". A phone connects and plays; `bluetooth` has the interval and how far apart the packets came. The upload meanwhile, and [`notelag.lua`](../tests/hw/notelag.lua).
7. `bluetooth off`, a restart, the three files deleted.

**What could go wrong:** Wi-Fi dies as Bluetooth's firmware starts. Steps 1 and 2 bring it back, unless the chip keeps a bad state over a restart without a power cut: unlikely, and unknown.
Then, for each host (iPad, Mac, Android, Windows): does it connect without pairing, what interval does it give, and does it come back.
