# Saving a recording while it plays

> **Read it** before you change `record.save = "background"`, `takewriter`, `growfile` or `rectake.lua`; [`recording.md`](recording.md) has the rest of recording.
> **State:** built on 27 December 2026, and off by default: tested on a computer and in QEMU, not yet heard on a Pi.
> **In short:** a task on core 0 writes 64 KB at a time from the recorder's loop to a file laid out ahead, and Circle's drivers give way to the main loop as they wait. The order of the writes keeps
> the file whole if the power goes: do not change it without the host test `takes`. RAM bridges the card's pauses, of which 2.7 s is ordinary. Two takes may wait for the writer, but one is written at a time.

## Why this way

- **What muted the sound was not the card:** the main loop itself makes the save, 250 ms a pass. Circle's drivers yield while they wait (`NO_BUSY_WAIT`), so a task can write
  beside it, as FTP's uploads do. A Pi 3's card driver did not: [`circle-sdhost-yield.diff`](../src/patches/circle-sdhost-yield.diff).
- **Not in small steps from the main loop:** a card's pause would be the notes'. (Lua's small files go by a task of their own, [`filework.h`](../src/support/filework.h): whole, and one at a time.) **Not on another core:** 1 to 3 make the sound, and the scheduler, FatFs's locks and the drivers are core 0's.
  **No driver with DMA or interrupts:** the copying is about 3% of core 0's time at stereo's 384 KB/s.
- **One setting, two ways.** `"stop"` is the code it was. It needs no more memory than the recording, and works on a Pi with one core, where `"background"` is refused: the sound is made between
  the blocks there.

## How it goes

| | |
|---|---|
| [`recorder`](../src/audio/recorder.h) | always a loop here, and it never stops: once mode's loop is `record.BackgroundMB` (16 MB), loop mode's that much longer than `record.seconds`. `GetSpan` reads it as it goes on, `Holds` says whether what was read was still good |
| [`takewriter`](../src/core/takewriter.h) | frames from A to B (or: until told) into a WAV; the header; how it ended. No Circle in it but the log: the host test runs it as it is |
| [`growfile`](../src/support/growfile.h) | the file: 4 to 16 MB laid out ahead, at most 1 MB at a time, written straight to the clusters |
| [`takenote`](../src/core/takenote.h) | the note that names the file, for a save with the sound muted too ([`recording.md`](recording.md#the-files)) |
| `CTakeTask` ([`recording.cpp`](../src/core/recording.cpp)) | made at the first take. With the SD card it steps aside while Lua works with files (`CWithCard`); a USB drive has a lock of its own |
| [`rectake.lua`](../src/lua/rectake.lua) | which file comes next: a take that waits, the rest after 4 GB, another after a gap; then the MIDI file and the patch, through the jobs |

**A frame's number says where it is,** from the recorder's start. So a save begins at the frame at which the last ended, a second take waits in the loop while the first is finished, and a file's time
(`bext`) follows from it.

## The order of the writes

1. A note, `recording-unfinished.txt` at the volume's root, names the file. No take without it, and it is never written over one that is there.
2. The header, saying 0, is written before the folder has a size for the file: old sound on the card, with its own header, is never taken for this.
3. The folder has a size before anything is written there; the header says how much is sound: after 1, 2, 4 and 8 s, then every 10.
4. At the end the header, then the folder's size, then the clusters behind it are freed (`f_shorten`; FatFs's own `f_truncate` frees first, and a cut then left a file longer than its chain).
5. The note goes; after an abort, or with nothing recorded, only once the file has gone: if the card does not remove it, the note stays and it is said. If it is there at a start, as a drive is plugged in, or before the next take, the file is mended (`md_record_mend`): cut to the whole frames that its header's data size says, and
   the header's other sizes (RIFF's, `fact`'s: in its other sector, which a cut can leave newer) made to agree. The note goes last, so a mend that is cut, or whose card fails, is done again. Until one has
   ended, a new take on that volume is refused (`save_error` -107).

A cut can leave clusters that no name has: one while more is laid out, up to 16 MB in the few writes at the very end. `chkdsk` finds them.

## How it ends

| | The file | What is said |
|---|---|---|
| a stop, a reboot asked for, a reset of Lua | complete (after a reset without its MIDI file) | the display |
| the volume is full | complete, 4 MB left to others | Problems |
| 4 GB | complete; the next has the next sample | the log |
| the loop came round first | complete; another from now, at most three times | Problems, with the cause |
| a write fails, a drive goes | what its last header said | Problems, with its length |
| an abort (a loop's save only) | removed; the loop still holds it for a while | the display; Problems if the file could not be removed |

A panic does nothing to it. Nowhere to write (no drive, a read-only card, a card in RAM): the start is refused, with the reason.

## What was measured

On a Pi 4 on 27 December 2026, with FTP as the writer: 192 KB/s to an SD card with 512-byte clusters for 4 minutes, a note every 10 ms.

| | Notes: mean | 99% under | the most | Late chunks |
|---|---|---|---|---|
| nothing else | 44 us | 100 us | 201 us | 0 |
| while a task writes | 47 us | 250 us | 13.5 ms (one note in 24,000) | 0 |

**The card's pauses:** of 1,378 pieces of 32 KB six took over a second, the longest 2.7 s. So 16 MB, 43 s of stereo float and 10 s of the most there is (8 channels, or 192 kHz), leaves a wide margin. What the one late note waited for is not
known. My guess is a write of the main loop's own (the boot guard notes a good boot on the card), as nothing else of it opened a file then.

## What only real hardware can show

The steps are in [`open.md`](open.md#not-tried-on-real-hardware). What I am least sure of:

- **A USB stick that pauses for over 3 s:** Circle's transfer is given up then, tried once more, and after 5 s of failures the drive is out of use until it is plugged in again. The take ends, and it is said. If real sticks do
  this, the task's transfers need a longer limit than the main loop's.
- **A drive pulled out** holds the main loop until the writer's transfer has ended: 3 s in QEMU. On a Pi 4's controller it should fail at once.
- **Notes over USB MIDI on a Pi 2 or 3,** whose one controller serves the drive as well.
