# Sound to a USB audio interface: the plan

**Nothing of this is built.** Circle has a driver, left out of our build (`EXCLUDE_USB_AUDIO`, [`tools/circle-build.sh`](../tools/circle-build.sh)). The plan was
written on 27 December 2026 from reading that driver (some 4,100 lines, Circle Step 50.0.1); what has not been tried is said.

## What it is to be

- **An experimental setting, off by default:** `sound.also_usb = true` sends the stereo output to a class-compliant USB interface *as well as* to the usual device. For USB alone, `sound.device = "null"` with it.
- **On a Pi 4 first,** a Pi 5 when someone has one. Not on a Pi 1 to 3: Circle has the driver on a Pi 4 and up only, and the older USB controller is served an interrupt at a time.
- **Output only, one stereo pair,** 16 or 24 bits, at the engine's own rate.
- **Not:** recording or playing through from its inputs, more than two channels, choosing among its outputs, its own volume knob in the menus, the Pi as a sound card.

Four rules it must keep:

1. **Off is off.** With the setting off, no audio interface's descriptors are parsed, and nothing differs from now but the kernel's size. A safe boot turns it off.
2. **A device can never halt the Pi,** whatever it says of itself, and whenever it is pulled out.
3. **The engine never waits for it.** If it stops, is slow or goes, the other output and the notes go on.
4. **It says why.** An interface that cannot be used is a line in Problems, in words.

## The design: a second output, as HDMI is

The engine keeps its own clock, from the DAC or the null device. The interface runs on another, some parts per million away, and its sound goes through
`CDriftResampler` ([`src/core/driftresampler.h`](../src/core/driftresampler.h)), as `sound.also_hdmi`'s does ([`hdmi.md`](hdmi.md)). Making it the engine's *own* clock was weighed and put off:

| | A second output | The engine's clock |
|---|---|---|
| At power on | the sound starts at 0.8 s, USB is ready at 2.9 s: it joins when it is there | nothing to run to for two seconds |
| Pulled out, and back | writing stops, and starts again | the engine must change its clock while notes sound |
| New code | the driver's mending, and a queue to fill | that, and a new kind of sound device |
| The cost | a queue's time more of latency (a few ms: to be measured), and a resampler's rounding | none |

If the latency proves too much for playing, the other way is a later stage, with all of this still needed.

## What is wrong in Circle's driver

Found by reading (`lib/usb/usbaudio*.cpp`, `lib/sound/usbsoundbasedevice.cpp`). It is written for devices that are right; the source says so itself ("Parser fails with assertion, if device configuration is wrong").

**A device's own descriptors or answers can halt or hang the Pi**

| Where | What |
|---|---|
| `Parse` | goes on while descriptors look right, with no end: it reads past them, and one of length 0 is an endless loop |
| `Parse` | two entities with one ID, or an ID given twice as a source: an assert |
| the units' constructors | more sources than ten, more than 100 channels, an odd length: asserts. A feature unit with a control size of 0: a division by 0 |
| the clock source and selector | in a device of class version 1: an assert |
| `FindUpstream` | calls itself for each source: a ring of units runs the stack out |
| `Configure` | the number of sample rate ranges comes from the device and sizes a buffer **on the stack**: up to 786 KB |
| `Configure` | an endpoint with `bInterval` 0: an assert; over 32: an undefined shift |
| `SyncCompletionHandler` | what the device says of its speed is believed: a wrong value makes the next packet 0 bytes, or over twice the first, and both are asserts in an interrupt |
| `TXCompletionRoutine` | a transfer that ends after the 200 ms allowed at an unplugging: an assert; and its buffers are freed by then |

**Sound that is wrong or not there**

| What | Whom it touches |
|---|---|
| `Setup` compares a range the wrong way round (`Min >= rate && Max <= rate`), so a *range* of rates never matches | every device that gives its rates as a range from A to B: refused at any rate |
| Without feedback, each packet has the same whole number of frames: 44 a millisecond at 44.1 kHz (44,000 a second), 6 in 125 us on a fast one (48,000) | adaptive devices at any rate that is not a multiple: out of tune. At 48 kHz it is right |
| Only 16 bits in 2 bytes, or 24 in 3, and one of the two for the whole Pi (`soundopt`) | 24 bits in 4 bytes and 32 bits, which many interfaces have alone: refused |
| The feedback endpoint must say that it is one (`0x11`), as USB 2.0 has it | older devices whose feedback endpoint says only that it is isochronous (to be checked in the class 1.0 specification) |
| Requests for a clock go to interface 0 | a device whose audio control interface has another number |
| That the rate was taken is not read back; mute and volume stay as they were | silence, or another speed, with no word |
| A failed send marks the output cancelled, and nothing ends that state | silent until it is pulled out |

**Time**

- One packet a transfer, two transfers waiting: on a fast interface that is an interrupt **every 125 us, and 250 us in hand**. Each allocates a request. Core 0 cannot promise that; it is the
  most likely cause of clicks, and it takes time from the notes.

## The stages

Each ends in a commit that works, with the setting off for everyone.

### 0. Before anything (an hour)

- Look at what Circle has done since Step 50.0.1 in these files: a fault mended there is one diff less.
- Descriptors of real interfaces, as files for the tests: `lsusb -v` of whatever is at hand, and ones that people have published. At least: a class 1.0 dongle, a class 2.0 asynchronous interface, one with MIDI
  too, one with 24 bits in 4 bytes.
- Can QEMU's `usb-audio` reach the driver on its Pi 3? It would need the driver there, and isochronous transfers in QEMU's model of that controller, which I doubt. An hour at most; nothing below depends on it.

### 1. The driver cannot halt the Pi

One diff, `circle-usb-xaudio.diff` (after `circle-usb-xsetup.diff` in name order), with its reasons in [`upstream_patches.md`](upstream_patches.md).

- **The parser is given an end:** `wTotalLength`, held to the configuration's own length. Each descriptor must fit in it and in its own length. Anything that does not is refused, with a word, not asserted.
- Limits on sources and channels; IDs that are there twice; a depth on `FindUpstream` (or a mark on each unit passed); at most 8 rate ranges asked for, in a buffer of fixed size.
- `bInterval` held to 1 to 16. Feedback taken only within 1/8 of the nominal rate, else the last good one; ten bad ones are said once.
- The life of a transfer: none is freed while the controller may have it; one that ends late is counted off, never asserted; a send that fails leaves a state from which it starts again.
- **Tests:** in [`tests/host/xhci`](../tests/host/xhci/), which already runs Circle's whole USB stack on a made-up controller. It gets isochronous endpoints, and audio devices made from stage 0's files. Then as for the other classes:
  5,000 devices with bytes changed; each transfer failing in turn; pulled out at each moment, 10,000 times; feedback that lies; all under the sanitizers. **Done when nothing halts, hangs or leaks**, and each fault in the first table was seen to fail first.
- **Not switched on yet:** the build still leaves it out, but for the test.

### 2. The right number of samples, at the right time

- **One way to cut the sound into packets,** for all three kinds of device: a running remainder at the rate that feedback gives, or the nominal one. (The driver has this already for synchronous devices: it becomes the only one.)
- **Several packets a transfer:** 1 ms each, two waiting, so 2 ms in hand and 1,000 interrupts a second. The sizes are settings of the class: measured on the Pi before they are fixed. No memory is allocated as it plays.
- The range of rates compared the right way round; 24 bits in 4 bytes, and 32; the format chosen for each device (24 bits before 16), not for the Pi; the control interface's own number; the older feedback endpoints.
- The rate read back after it is set; unmuted, and the volume at 0 dB if the device can say.
- **Tests:** the made-up device counts: after a simulated hour at 44.1, 48, 88.2 and 96 kHz, on slow and fast USB, for each kind of device, the frames sent are the rate's (or the feedback's) to within one packet, and every sample is there once, in order.

### 3. In MiniDexed

- `EXCLUDE_USB_AUDIO` goes. In its place `CUSBDevice::SetWanted` ([`circle-usb-wanted.diff`](../src/patches/circle-usb-wanted.diff)) refuses audio interfaces unless the setting is on. An interface's MIDI keeps working either way: a test for that.
- **HDMI's second output becomes a class** for any second output (the queue, the resampler, the counters), and USB is its other user. HDMI's output stays bit for bit the same. Both at once may be too much for core 1: measured, and if so refused with a word.
- It joins when a device comes and leaves when it goes: made and freed on core 0, and handed to core 1 as a synth's change is (a pointer in an atomic, freed only once core 1 has passed).
- `sound.also_usb` in [`configschema.lua`](../src/lua/configschema.lua): where it cannot be (a Pi 1 to 3, a rate the device has not), and why. Off in a safe boot, and in `lockdown` unless the user wants it there. The console's `stats` has a line as HDMI's: queue, ppm, dry, refused.
- [`docs/configuring.md`](../docs/configuring.md): "experimental", what was tried with it, and to plug it in before playing (its set-up holds the notes, as any USB device's: [`open.md`](open.md)).
- **Tests:** host `sound` with a USB clock that is 200 ppm off, that jitters, and that stops; `config`; the kernel's size on every model.

### 4. On the Pi 4

By `deploy.py try`, with somebody there to plug and to listen. **Needed:** a class 1.0 dongle, a class 2.0 interface, and one with MIDI as well.

1. The setting off, each device in at power on and plugged in later: nothing differs, and its MIDI works.
2. On: a sine, by ear and by the counters, an hour each at 48 and 44.1 kHz: dry 0, refused 0.
3. Load: 16 and 32 TGs, the HDMI screen on, FTP both ways, with [`tests/hw/load.sh`](../tests/hw/load.sh) and [`notelag.lua`](../tests/hw/notelag.lua) before and after. What the interrupts take from the notes is the figure that decides.
4. Pulled out and put back 20 times with a chord held, by hand and with [`usbport.py`](../tests/hw/usbport.py).
5. A USB keyboard and a drive beside it, on one hub.
6. The latency, from a key to the interface's output, against the DAC's.

**It stays experimental** until three interfaces of different makers have each played for an evening. What each showed goes in a table here.

### Later, if it is wanted

The interface as the engine's own clock (less latency); a choice of output pair; a Pi 5.

## What could stop it

- **Core 0 may not keep 2 ms in hand** under a full screen redraw or an FTP upload. Then longer transfers, at the price of latency.
- **The resampler and two outputs** may take too much of core 1 with 32 TGs.
- **Interfaces that are not class-compliant** will never work, and some that say they are need a workaround each (the driver has one already). A list of what is known to work helps users more than a workaround for all.
- **Everything about real devices is untested.** The made-up controller follows the specification as we read it.

## How much work

A guess, from this round's pace: stages 0 to 3 are a day of an agent's work, most of it unattended: stage 1 is the largest. Stage 4 needs the user and the interfaces, and cannot be hurried.
