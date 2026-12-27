# Sound to a USB audio interface

> **Read it** before you change sound to a USB audio interface, or on [the day that one is plugged in](#the-day-that-one-is-plugged-in).
> **State:** built, an experiment, off by default; it has met made-up interfaces only.
> **In short:** a second output beside the sound device, by our own driver, on a Pi 4 or 5. Off is off, a device can never halt the Pi, the engine never waits for it, and what cannot be used is said in Problems.

`sound.also_usb = true` sends the stereo output to a class-compliant USB audio interface *as well as* to the sound device, on a Pi 4 or 5.
**An experiment, and off by default: it has played to a made-up controller and made-up interfaces only.** No real one has been plugged in. The user's side is in
[`docs/configuring.md`](../docs/configuring.md#a-usb-audio-interface); [the day that somebody plugs one in](#the-day-that-one-is-plugged-in) is below.

Output only, one stereo pair, at the engine's own rate, with 16, 24 or 32 bits. For USB alone, `sound.device = "null"` with it. Not on a Pi 1 to 3, whose USB controller is served an interrupt at a time.

## Four rules

1. **Off is off.** With the setting off no driver for one is made, and none of its audio descriptors is parsed. Any safe boot turns it off, also the first kind, which uses the last good settings.
2. **A device can never halt the Pi,** whatever it says of itself, and whenever it is pulled out.
3. **The engine never waits for it.** If it stops, is slow or goes, the other output and the notes go on.
4. **It says why.** An interface that cannot be used is a line in Problems, in words. Its MIDI plays either way.

## The parts

| Where | What |
|---|---|
| [`core/secondoutput`](../src/core/secondoutput.h) | any second output: the chunk through [`driftresampler.h`](../src/core/driftresampler.h) into that output's queue, and the counts. HDMI's too ([`hdmi.md`](hdmi.md#sound-over-hdmi)) |
| [`audio/usbsound`](../src/audio/usbsound.h) | `CUSBOutput`, the queue between core 1 and the USB interrupt; `CUSBSound`, the driver: it sets an interface up and sends |
| [`audio/usbaudioformat`](../src/audio/usbaudioformat.h) | what an interface's descriptors say: which setting to use, its clock, its volume controls. Bytes in, a struct out |
| [`lua/usbsound.lua`](../src/lua/usbsound.lua) | says what came, went or was refused; the console's `stats` and `usbaudio` |
| [`circle-usb-isochronous.diff`](../src/patches/circle-usb-isochronous.diff), [`circle-usb-factory.diff`](../src/patches/circle-usb-factory.diff) | what Circle needed for it ([`upstream_patches.md`](upstream_patches.md)) |

**A second output, not the engine's clock.** The engine keeps its own clock, from the DAC or the null device; the interface runs on another, some parts per million away. As the engine's own clock it would save some
5 ms, but the sound starts 2 s before USB is ready, and pulling it out would change the clock while notes sound.

**The output is there for good, and only the interface comes and goes.** `CUSBOutput` is made at boot. While none plays, core 1's `Write` looks at one word and returns. So nothing is handed from core to core or freed.

**The queue** has one writer (core 1) and one reader (core 0's interrupt), and no lock.

### Why not Circle's own driver

The plan of 27 December 2026 was to mend it (`git show c33b1689:notes/usb-audio.md`). Circle 51.1.1's is what Step 50.0.1's was, to the byte; `develop` has since given it 24 bits in 4 bytes and a virtual destructor, and nothing of
the rest. Each of the faults below had to be mended in 4,100 lines that are written for devices that are right, for input as well, and for a sound device that is the engine's own clock. What we need is some 1,000 lines, comments and all. `develop` also
has a door for just this: `CUSBDeviceFactory::SetUserFactory`, by which an application makes a driver of its own. So Circle's stays left out of the build (`EXCLUDE_USB_AUDIO`), and its diffs are small.

Circle's driver was run once in the host test's world, with the same devices:

| What a device does | Circle's driver | Seen |
|---|---|---|
| gives an ID twice | halts (`!m_pEntity[ID]`) | yes |
| has a unit with more sources than ten, or 200 channels | halts | yes, both |
| has a feature unit whose controls take 0 bytes | divides by 0 | yes |
| has clock descriptors in class version 1 | halts | yes |
| has a unit that is its own source | runs the stack out | yes |
| has an endpoint with `bInterval` 0 | halts | yes |
| says by its feedback that it wants nothing, or far too much | halts, in an interrupt | yes, both |
| says that it has 65,535 rates | a buffer of 786 KB on the stack | read only: this computer's stack is larger |
| ends a transfer over 200 ms after it was unplugged | halts, and its buffers are freed by then | read only |
| gives its rates as a range from A to B | is refused at every rate | read only |
| is adaptive, at 44.1 kHz | gets 44,000 frames a second (48,000 on fast USB) | read only |

The test's scenes "what halted Circle's driver" and "feedback lies" do all of the seen ones to ours, and more.

## How it plays

**Which setting.** Every alternate setting of the output is read, and the best taken: 24 bits before 16, two channels before more, then the fewest bytes. A setting must be PCM, hold 48 kHz's (or whatever the rate is) packets, and for class 1.0 list the rate.
More channels than two get silence.

**Its rate.** Class 2.0: its clock is found from the output's terminal, through a selector, which is left as its user has set it. It is set, then read back: another rate is refused, with what it says. Class 1.0: set at the endpoint, if it can be. What it says then is only shown, since its
descriptors have promised the rate and some answer nonsense.

**Its volume.** Each mute and volume that the sound passes through, on the master and the first two channels: off, and 0 dB or the most it has.

**Packets.** One way for all: a remainder in whole numbers, 65,536ths of a frame times the packets a second. The step is the rate, or what feedback says. So an hour at 44.1 kHz is right to the packet.

**Transfers.** `sound.usb_transfer` ms each (1), two waiting at the controller. The end of one fills and sends the next, in the interrupt. One that failed is made again by the main loop, not there: one after another failing at once would hold core 0 for good. After ten in a row it is tried twice a second.
If none comes back for 50 ms, all are taken back and made again; after ten times of that it is given up, with a word.

**Feedback** (asynchronous interfaces) is asked for each fourth transfer. Devices mix up its two formats and whether it is a millisecond's or a packet's, so the value is doubled or halved until it is within an eighth of the rate. What never is counts as bad, and the last good one stays.
An endpoint of an older device that says only "isochronous" is taken for it too (the Xone:23C's).

**An asynchronous one without a feedback endpoint** takes its rhythm from its input's packets. That is not built: it plays at the nominal rate, says so, and may click every some seconds.

### What it costs

**Reckoned, not measured:**

| | |
|---|---|
| core 1 | as HDMI's: 15 us of a 2.7 ms chunk (that was measured) |
| core 0 | 1,000 interrupts a second at 1 ms, and up to 500 more for feedback. At 5 to 10 us each (three reads over PCIe, 48 frames packed, their cache lines cleaned) that is 0.5 to 1.5% of it, and a note may wait 10 us longer |
| latency | some 7 ms behind the sound device at 48 kHz: 5 in the queue (its target, [`driftresampler.h`](../src/core/driftresampler.h)), 1 to 2 at the controller |
| the kernel | 26 KB more of a Pi 4's image; with the setting on, some 100 KB of heap |

## What was tested, and how

The host test [`usbaudio`](../tests/host/usbaudio/) runs our driver through Circle's whole USB host stack, on the made-up xHCI controller of the test `xhci`, which has isochronous endpoints now: a packet each interval, errors in the middle of a request, packets missed without a word, underruns.
It fails if a buffer is filled while the controller has it, as each frame must come once and in order.

- **Ten real interfaces' descriptors** ([`devices/`](../tests/host/usbaudio/devices/)), from `lsusb -v` that people have published, each file with its source, and one written from the specification: a slow asynchronous one with feedback.
  How they *behave* (what they answer, their buffers, their clocks) is made up from the specifications.
- Each at 44.1, 48, 88.2 and 96 kHz: the setting chosen, the rate, the volume, every frame, its own buffer never dry or over, its MIDI.
- **Every transfer in turn failing, refused or missed, and the plug pulled at each,** then ordinary playing. Descriptors with bytes changed. In and out at random with a drive and MIDI beside it.
- Feedback that is missing, nonsense, too high or low, random; feedback in other formats, and by how full the buffer is. A controller that gives nothing back. A device that does not answer.
- **An hour of sound counted** (`usbaudio-long`, in medium) at the four rates, for adaptive, synchronous and asynchronous, slow and fast: the frames are the rate's (or its clock's) to the packet, none dry, none twice.

**Found by the real descriptors:** the Xone:23C was refused whole by Circle, its MIDI too: its maker's own setting has endpoint descriptors of 9 bytes ([`circle-usb-config.diff`](../src/patches/circle-usb-config.diff)).

**Not tested by anything:** a real controller (how it orders its events, what it does with a full bus), a hub's translator for slow devices, core 0 under load, the sound to an ear.

## The day that one is plugged in

On a Pi 4, by `tools/deploy.py try`, with somebody there to plug and to listen. **First a cheap class 1.0 dongle** (a C-Media one, or a Behringer UCA202), then **a class 2.0 interface** (a UMC202HD), then one with MIDI as well (a Rubix, a Scarlett).
A dongle is the simplest: no feedback, no clock to set, and the least that can go wrong. Turn the volume down first: the interface is set to 0 dB.

1. **The setting off,** each one in at power on and plugged in later: nothing differs, and its MIDI plays.
2. **The dongle, `sound.also_usb = true`,** plugged in before power on. The log says `usb audio: ... plays: ...`; `stats` has two lines. A held chord by ear, then ten minutes: ran dry 0, refused 0, transfers failed 0. Clicks with these at 0 are the interface's own buffer.
   The ppm settle in a minute.
3. If transfers fail or it runs dry: `sound.usb_transfer = 2`, then 3. If that helps, core 0 does not get there in time: note what ran (the screen, FTP).
4. **The class 2.0 one.** `usbaudio` on the console: feedback within some 100 ppm, none bad.
5. An hour each at 48 and 44.1 kHz.
6. **Load:** 16 and 32 TGs, the HDMI screen on, FTP both ways, with [`load.sh`](../tests/hw/load.sh) and [`notelag.lua`](../tests/hw/notelag.lua), the setting on and off. What the interrupts take from the notes is the figure that decides.
7. **Pulled out and put back** 20 times with a chord held, by hand and with [`usbport.py`](../tests/hw/usbport.py). Its set-up holds the notes for a moment, as any USB device's.
8. A USB keyboard and a drive beside it, on one hub.
9. The latency, from a key to the interface's output, against the DAC's.

**If one is refused, or silent:** `usbaudio` on the console, and all that it prints. Put the lines of bytes in a file in [`devices/`](../tests/host/usbaudio/devices/), a row in `Known` of [`audio-test.cpp`](../tests/host/usbaudio/audio-test.cpp), and it is a test.

It stays experimental until three interfaces of different makers have each played for an evening. What each showed goes in a table here.

## Later, if it is wanted

The interface as the engine's own clock (less latency); a choice of output pair; feedback from an input's packets; a second interface taken when the first goes (now it is plugged in again).
**An interface that is not class-compliant will never work,** and some that say they are need a workaround each: a list of what is known to work helps users more than a workaround for all.
