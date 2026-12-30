# Recording

> **Read it** before you change recording, the save of a recording, the MIDI file beside it, or USB drives.
> **State:** built, and measured on a Pi 4.
> **In short:** core 1 copies the output to RAM and does nothing else; the save is the main loop's, a slice at a time, with the sound muted; or a task's, while one plays (`record.save`, [`background-saving.md`](background-saving.md)). Large files go straight to the clusters, a run at a time: ten times as fast on a card with small ones.
> A save that fails or is stopped keeps the take; a reset loses it.

The output is recorded to RAM as it is played, and written to the card or a USB drive when
the recording stops, with the sound muted meanwhile. The user's side is in
[`docs/configuring.md`](../docs/configuring.md#recording) and [`docs/using_lua.md`](../docs/using_lua.md#recording) (Recording). This is the design and what was
measured, with `record.save = "stop"`. The other way, written while it is played: [`background-saving.md`](background-saving.md).

## Rules

- **Nothing new on the sound cores** beyond a copy of a buffer.
- **One recording at a time**, and no saving while recording: a save stops it first. (Not in the background.)
- **A save mutes the sound**, and is not for playing during. (Not in the background.)
- **A reset loses the recording.** It is meant to bring the instrument back as fast as it can.
- **An aborted or failed save keeps the take** in RAM, to be saved again.
- Every Pi may record. The memory to spare limits the length.

## The parts

| Where | What |
|---|---|
| `audio/recorder.{h,cpp}` | core 1's tap; the once or loop buffer |
| [`audio/eventlog.h`](../src/audio/eventlog.h) | what each TG was given, in a ring |
| `audio/wavsave.{h,cpp}` | the WAV's header and samples, a step at a time |
| `support/bulkfile.{h,cpp}`, [`runwriter.h`](../src/support/runwriter.h) | large files written a run of clusters at a time |
| `core/recording.{h,cpp}` | owns them; `CMiniDexed::RecordSlice` runs a save |
| [`core/takewriter`](../src/core/takewriter.h), [`support/growfile`](../src/support/growfile.h), [`lua/rectake.lua`](../src/lua/rectake.lua) | the same in the background |
| [`lua/record.lua`](../src/lua/record.lua), [`recnumber.lua`](../src/lua/recnumber.lua), [`recmidi.lua`](../src/lua/recmidi.lua), [`smfplay.lua`](../src/lua/smfplay.lua), [`storage.lua`](../src/lua/storage.lua) | the API and names; the next number; the MIDI file; playing one; USB drives |

## The recorder

- It copies the mix as floats, before the DAC's conversion, with left and right as they are
  meant. There is no lock: core 0 reads the position after a barrier.
- **The buffer is a block of the memory for large blocks** ([`memory.md`](memory.md)): another length gives it back and
  takes another, and turning recording off frees it.
- `source = "dry"` takes the TGs' mix before the effects, at the master volume, in stereo only.
- Stereo float is 23 MB a minute. WAV's 4 GB limit is about 2.9 hours.

## The save

- It is asked for from Lua and runs in the main loop, not inside a Lua pass: 250 ms of
  writing, then one pass of the loop, so the display, MIDI and the console go on slowly.
- The output ramps to zero first. At the end the TGs are silenced and it comes back.
- Back or Home, the action `record_abort`, or a panic stops it, and the part file is removed.

### Written straight to the clusters

`f_write` stops at each cluster's end, so on a card with 512-byte clusters a 1 MB write is
2048 writes of one sector: 0.4 MB/s. Instead:

1. `f_expand` finds a contiguous run, if one is free;
2. `f_lseek`, 1 MB a step, makes the chain (in one call it held the main loop for seconds);
3. FatFs's cluster map gives the runs, and `disk_write` writes each in pieces of megabytes;
4. `f_sync` writes the directory entry.

The header is padded to a whole sector, so every piece starts on one. This needs
[`circle-fatfs-bulk.diff`](../src/patches/circle-fatfs-bulk.diff); [`support/diskio.cpp`](../src/support/diskio.cpp) keeps the sector cache true.

### Card speed

- **`sdfast=1`** in `cmdline.txt` runs the card at 50 MHz, if it says it can: writes about
  20% faster, reads twice as fast. It is off by default, and not a Lua setting because the
  card starts before Lua. A card that misbehaves is put right by deleting it on a PC.
- **The release image** is 7 GiB with 32 KB clusters: it fits any card sold as 8 GB, and
  reserving space takes a 64th of the time it does with 512 bytes.

## The files

- **WAV:** 32-bit float, so peaks over full scale are kept; or 16-bit, dithered as it is
  written, in half the time. A `bext` chunk's time reference is the first sample since the
  boot, so a DAW lays a loop's saves end to end.
- **MIDI** (`record.midi`): track 1 is every message that came in, before Lua. Then a track a
  TG has what each was given after Lua: notes, pedals, wheel, bend, volume, pan. Each ends
  with whatever was held let go. Other parameter changes are not in it.
- **The patch** (`record.patch`): the performance as it was at the start, as `.lua`; and as it is at the save (once in the background: at the stop), as `-end.lua`, if it is another by then. Both, as the user decided on 30 December 2026: the first plays the
  take's MIDI file as it sounded, the second is what one had found by the end.
- **A power cut in a save** ([`core/savewriter`](../src/core/savewriter.h)) leaves a file that the next start mends, as a take's ([`background-saving.md`](background-saving.md#the-order-of-the-writes)): the note first, a header of 0 frames and the first 2 MB, then the folder's
  size, the header again every 8 MB, the note last. If the volume has another recording's note, which no mend has ended, the save goes on without one: refusing would lose what is held in memory for the sake of a cut that may not come.
- **Names:** `recordings/NAME/SESSION/0001.wav`, never overwritten. The session is
  a random number each boot, shown as two words; it survives a Lua reset.
- [`smfplay.lua`](../src/lua/smfplay.lua) can play a take back through its patch, or a new sound, and record that.

## USB drives

[`circle-usb-storage.diff`](../src/patches/circle-usb-storage.diff) puts Circle's driver in the build, and stops an empty card reader
holding the main loop for 10 s. [`storage.lua`](../src/lua/storage.lua) mounts drives as they come and go (the hook
`storage.changed`). exFAT is on; GPT partitions will not mount.

## What was measured (Pi 4, 512-byte clusters, 25 MHz)

| | |
|---|---|
| `f_write`, however the space is reserved | 0.38-0.45 MB/s |
| the clusters written straight | 12.4 MB/s, the bus's limit (14.8-16.5 at 50 MHz) |
| 30 s of stereo float (11 MB), saved | about 4 MB/s, the space reserved included |
| 157 s (57 MB) | 15.7 s, 7 of them reserving the space |
| `record.save` returns in | 3 ms |
| underruns, recording or saving | none |

**Tests:** host `recorder` and `bulkfile`; `test record` (the same hash in QEMU and on the
Pi); [`tests/run-usbdrive.sh`](../tests/run-usbdrive.sh); [`tests/hw/record.sh`](../tests/hw/record.sh).
