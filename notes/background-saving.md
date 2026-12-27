# Saving a recording while it plays: can it be done?

**Nothing of this is built.** Written on 27 December 2026, from reading the code and two small probes on a computer; no real card or drive was
measured for it. What is guessed is said. How it is now: [`recording.md`](recording.md).

**The answer: yes, on a Pi 4, to the SD card or a USB drive,** with no halt, no mute and no gap in the sound. No new driver is needed, only another place to call today's from. A Pi 5 and 2 most likely too; a Pi 3 and Zero 2 after a small change to their card's driver; a Pi 1 or Zero with few notes.
What is not known is how long real cards and sticks pause. RAM covers that; a stick that pauses for over 3 s is the one real trouble.

## What forces today's mute

Not the card, nor the sound cores: **the save is made by the main loop itself.**

- `CKernel::Run` calls `RecordSlice` in each pass ([`kernel.cpp`](../src/core/kernel.cpp), line 487), which writes for 250 ms (`RecordSliceMicros`, [`minidexed.h`](../src/core/minidexed.h), 163) in pieces of 2 MB, 130 to 170 ms each. Notes that come are not taken meanwhile. So the output is
  muted ([`minidexed.cpp`](../src/core/minidexed.cpp), 684) and the TGs silenced at the end (701).
- What is recorded can only be read once the recorder has stopped ([`recorder.cpp`](../src/audio/recorder.cpp), 171).

**Circle's drivers do not hold the Pi while they wait,** but for one. We build with `NO_BUSY_WAIT`, so each wait gives way to the other tasks of core 0:

| | How it moves data | Where it waits |
|---|---|---|
| SD card, Pi 1, 2, 4, 5 | core 0 copies 512 bytes at a time to the controller (`emmc.cpp:1120`), interrupts on; the driver takes none and uses no DMA | `TimeoutWait` (`emmc.cpp:2682`) yields: when the controller is not ready for a block, and while the card is busy |
| SD card, Pi 3 and Zero 2 | another driver (`USE_SDHOST` in [`tools/build.sh`](../tools/build.sh), as Wi-Fi has the other controller): 512 bytes at a time inside its interrupt, some 40 us each (reckoned from the bus) | **`mmchost.cpp:116` spins** until all is written, the card's pauses included |
| USB, Pi 4 and 5 | the controller's DMA, 64 KB a command, and an interrupt for each of its three transfers | `xhciendpoint.cpp:292` yields |
| USB, Pi 1 to 3 | DMA, 32 KB a command; the cache is cleaned for all of it inside the interrupt (`dwhcidevice.cpp:1287`) | `dwhcidevice.cpp:862` yields |

**Found on the way, for a Pi 3 and Zero 2:** that driver refuses more than 512 KB at once (`mmchost.cpp:140`), and today's save writes 2 MB at once where the clusters lie together. So by the code a recording of more than that cannot be saved to the card there. Not tried: nobody has one here.

**It has been seen to work:** an FTP upload is a task that writes to the card beside the main loop. With notes playing, 5 MB on a Pi 4 made no gap of the main loop over 286 us, and no note over 163 us late
([`upstream_patches.md`](upstream_patches.md)). A recording is the same work, with the sound coming from RAM in place of the network.

The sound cores lose nothing: a megabyte a second is nothing beside a memory that gives gigabytes, and on a Pi 4 no interrupt is held off.

## The rate, and the RAM

| Recorded | KB/s | 2 s of pause | 16 MB of RAM last |
|---|---|---|---|
| stereo, 48 kHz, 16 bits | 192 | 0.4 MB | 87 s |
| the same, 24 bits (not offered today) | 288 | 0.6 MB | 58 s |
| the same, float | 384 | 0.8 MB | 44 s |
| 8 channels at 48 kHz, or stereo at 192, float: the most | 1,536 | 3.1 MB | 11 s |

- **The card** takes 12.4 MB/s written straight to its clusters: 32 times the usual rate. `f_write` on 512-byte clusters gives 0.4, which is not enough: the straight way is a must.
- **Its pauses:** the SD specification allows about a quarter to half a second a write (from memory, not looked up). Over 2 s has been seen on ours ([`jobs.lua`](../src/lua/jobs.lua), `CardWaitUs`).
- **A USB drive:** never measured here. The cheapest sticks give a few MB/s, and pause for a second or more once a cache of theirs is full (a guess). Each write asks the drive to have it on its flash before it answers (`SCSI_WRITE_FUA`, `usbmassdevice.cpp:613`), which may make it slower.

RAM is no difficulty: the recorder's loop buffer is already the ring that this wants, and every Pi has 16 MB to spare.

## The ways

| | Price | |
|---|---|---|
| **A task on core 0** that takes pieces of 64 KB from the ring | little code; 3% of the time in the card's driver at the usual rate | **this one** |
| Small steps in the main loop | the loop itself waits for the card: a pause of 2 s is 2 s without notes | no: today's fault, in smaller pieces |
| A new SD driver, with DMA or interrupts | a driver to write for two controllers, and it saves about 1% of core 0 (a guess) | not needed: it yields already |
| Asynchronous USB transfers | Circle has them (`TransferAsync`), but the drive's protocol is a command at a time | not needed: it yields already |
| Another core | cores 1 to 3 make the sound; Circle's scheduler, FatFs's locks and, with `NO_BUSY_WAIT`, the drivers are for core 0 alone (`sysconfig.h:287`) | no |
| Clusters laid out before | the file grows by 32 MB at a time, and only sound is written in between | **with the first** |

## For each Pi

| | SD card | USB drive |
|---|---|---|
| Pi 4 | **yes**: the driver's part measured, by FTP | **yes**, not measured. MIDI has endpoints of its own, which the controller serves by itself |
| Pi 5 | most likely: the same code. Nobody has one here | the same |
| Pi 2 | most likely: the same code as a Pi 4 | likely, but MIDI, the drive and the network share one controller that core 0 serves: notes over USB MIDI may come later. To be measured, first with the drive alone |
| Pi 3, Zero 2 | not as it is: `RequestSync` has to yield, and pieces to be under 512 KB. A line or two, but it needs the Pi to try it | as a Pi 2 |
| Pi 1, Zero | with few notes: the one core makes the sound too, and copies each block between chunks | the same, with the doubt above; I would not offer it |

**With the card in RAM** (`boot.sdram`, being built): USB only, and it is the best case, as nothing else uses the drive.

## What can go wrong

- **The power goes.** Tried on a computer, with our FatFs and the power cut after nearly 14,000 different sectors (FAT16, FAT32 and exFAT, small and large clusters, holes in the free space): **once its first clusters were laid out the file was always there, and
  all that its header promised was the sound recorded.** What makes it so:
  1. The folder's entry has the size laid out; the WAV's header says how much is sound, and is written again every 10 s, after the sound. So at most those 10 s are lost.
  2. The header is there before the entry has a size. What was on the card before is never played.
  3. At the end FatFs frees the tail before the entry says that the file is shorter. A cut just there leaves an entry longer than its chain: the sound is whole, but a PC's check complains. Better the size first (a few lines in our FatFs diff).
  4. After a cut up to 32 MB stay taken behind the sound, until `record.lua` trims them at the next start.
- **The card is full, or taken out, or fails:** the file ends at the last header, and it is said. The rest is in RAM as far as that goes. A nearly full large card may be searched for seconds for a free cluster: recording ends with some room left.
- **The card or drive is too slow:** the ring fills. The file is then closed as it is, and another begun when there is room, both with their time (`bext`), so that the hole is seen. Never a silent gap.
- **A USB stick that pauses over 3 s:** a transfer is given up then (`xhciendpoint.cpp:275`), tried once more, and after 5 s of failures the drive is out of use until it is plugged in again. That limit was made for the main loop; a task may wait 10 s.
- **A drive pulled out:** the writer's transfer has to end before the device goes, and the main loop waits for that (`SetGone`, `usbmassdevice.cpp:509`), 3 s at the worst.
- **Something else wants the same card.** The volume has one lock. A file opened from the main loop waits for the piece in progress: 5 ms, but as long as the card pauses if it is just then. Performance loads and saves already step aside, for up to 3 s
  (`jobs.lua` again); other reads do not. An FTP upload has the same effect today. **With the recording on a USB drive and the files on the card there is none of it.**
- **A read-only card** (`boot.mode`): a drive, or refused, as now. **A weak supply:** writing goes on for the whole take, not for seconds, and a stick takes more current than a card (a guess). A supply that the Pi has called too weak is said at the start.
- **4 GB,** 3 hours of stereo float: the next file begins with the next sample.
- **The MIDI beside it** is kept in RAM, at most 131,072 messages, and made at the end: long takes need more, or a file for each WAV.

## What I would do first

1. **Today's save in a task** (about 100 lines). `Slice` runs in a `CTask`, in pieces of 64 KB, each only while Lua is not at work with files (as `CFTPWorker::CWithCard` sees to); the mute, the silencing and the panic's abort go. **It gains the most for the least:** a save, of a loop too, while one plays on.
   Recordings are as long as the RAM still.
2. **Writing while recording** (about 500 lines with the tests). The recorder read behind its writing; `CBulkFile` growing by 32 MB, with only the new clusters mapped; the header every 10 s; a mode `record.mode = "long"`, so that nothing changes for the others.
   Then takes as long as the card has room, and next to nothing left to write at a stop.
3. **USB's limits:** the longer time for a task, and a drive pulled out in the middle.

Guesses of an agent's time, most of it builds and tests: the first an hour, the second two or three, the third one. Then an evening's recording on a real Pi, with its real drives.

## The experiment that settles it

How long do a real card and a real stick pause when written to for minutes, and what do notes notice? It needs no new kernel: `~/build/w-bgsave/probe/bgsave-probe.py IP --minutes 5` (then `--volume USB`) uploads by FTP at a recording's rate while a
note comes every 10 ms, and says how long notes waited and how long each piece kept the card. It writes `recordings/bgsave-probe.*` alone, 32 MB at most, and removes them. It has run only against a made-up Pi, and its Lua in QEMU (whose network cannot take an upload). The probe of the power cuts is beside it (`cut.cpp`).

- **Notes under 1 ms, pauses under 5 s:** all of the above holds.
- **Notes late:** something waits that should not; found before anything is built on it.
- **Pauses of 10 s and more:** more RAM, and that card or stick is named in the docs.
- On 512-byte clusters, as .233's card has, FTP itself reaches only about 0.4 MB/s: `--rate 192` there.
