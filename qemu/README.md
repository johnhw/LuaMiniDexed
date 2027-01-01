# MiniDexed in QEMU

The emulator runs the real kernel, on a Pi 3 that has no sound. It is the first place to try any change, and what the QEMU tests use.

| Script | What |
|---|---|
| [`build.sh`](build.sh) | the kernel for QEMU. **Run it after every change in `src/`,** the Lua too, which is inside the kernel |
| [`make-sd.sh`](make-sd.sh) | the card's image: the settings, the tests and their data, the examples |
| [`run.sh`](run.sh) | starts it: a time limit, console commands from a file, a debugger, the network, USB devices |
| [`screenshot.sh`](screenshot.sh) | a picture of the HDMI screen |
| [`fresh.sh`](fresh.sh) | whether the kernel has the source as it is now: the tests refuse one that has not, `run.sh` only says so |

They run in that order. What they make is in `qemu/out/` (the card, logs, traces); what you put in `qemu/extra/` goes on the card
as well. Git ignores both. The tests start all of this themselves ([`tests/`](../tests/README.md)).

- **One job in a clone at a time:** builds, cards and runs share `qemu/out/`.
- **A kernel for QEMU does not run on a Pi,** nor the other way round, and the two builds set up Circle differently. Two clones save the
  rebuilding.
- `make-sd.sh` also makes the card for a Pi used in development, through [`tools/make-hw-sd.sh`](../tools/make-hw-sd.sh).

Options, debugging, and what QEMU cannot show are in [`notes/build.md`](../notes/build.md#qemu-headless-boot-startup-and-debug-testing).
