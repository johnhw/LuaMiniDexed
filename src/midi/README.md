# MIDI, keyboards and game controllers

Each thing that can be played is a `CMIDIDevice` with a name (`umidi1`, `ttyS1`, `rtp`), by which the settings, MIDI thru and
Lua know it.

| File | What |
|---|---|
| [`mididevice`](mididevice.h) | the base of them all: a whole message goes through thru, the reset SysEx and the panics, then into Lua's queue; the parser of a device that carries bytes; sending; what the device holds, let go when it is gone |
| [`midiparser`](midiparser.h) | bytes into messages, as MIDI 1.0 says |
| [`midikeyboard`](midikeyboard.h) | a USB MIDI device |
| [`serialmididevice`](serialmididevice.h) | the serial port |
| [`baudrate.h`](baudrate.h) | the rate nearest to `midi.baud_rate` that its clock can make |
| [`udpmididevice`](udpmididevice.h) | the network's: RTP-MIDI and plain UDP, over [`net/`](../net/) |
| [`pckeyboard`](pckeyboard.h) | a PC keyboard: its key reports go to Lua, which makes the notes |
| [`gamepad`](gamepad.h) | a game controller: its state is kept for Lua to read |
| [`usbminidexedmidigadget.h`](usbminidexedmidigadget.h) | the Pi itself as a USB MIDI device (`usb.gadget`) |

## Before a change

- **What a message does is Lua's** ([`midi.lua`](../lua/midi.lua)). C++ keeps what must be quick or must work with Lua stuck:
  parsing, thru, panics and resets.
- **A USB device's messages come in an interrupt,** the others' from the main loop or a network task, all on core 0. So the handler takes no memory and waits
  for nothing. A device that may not send from an interrupt queues (`SendQueued`).
- **No note may hang.** A new device says `TrackHeld` if it can vanish, and releases what it holds then.
- The way of a note is drawn in [`notes/architecture.md`](../../notes/architecture.md#the-way-of-a-note). Tests: the host tests `helddevice`, `applemidi` and `baudrate`, and in QEMU `midi`, `parse` and
  `run-usbmidi`.
