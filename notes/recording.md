# Recording: the plan

Record the output to RAM as it is played. When the recording stops, write it to
the card as a WAV file, with the sound muted until the file is written. Plan
written 2026-12-23; nothing built yet.

## Decisions (agreed)

- **The format is 32-bit float WAV.** Its samples are the floats the mix makes,
  before they are converted for the DAC. Peaks over full scale are kept, and
  nothing needs dither.
- **Or 16-bit PCM, if chosen** (`record.format = "16"`). The memory stays
  float. Each piece is converted as it is written, with TPDF dither and samples
  over full scale clipped and counted. That halves the bytes, and so the save
  time.
- **Two modes, chosen in the config:**
  - `once`: an explicit start and stop.
  - `loop`: always recording, keeping the last N seconds. Saving writes those N
    seconds.
  - `off` (the default) uses no memory.
- **Saving mutes the sound and stops the instrument.** Playing during a save is
  not supported. Inputs are read only now and then, a few times in each few
  seconds, so the screen can show progress and a save can be aborted.
- **A reset loses the recording.** A reset is meant to bring the instrument back
  live as fast as possible, and clearing a recording is one of its jobs. Nothing
  is saved or warned about first.

## What we know already

- **Speed of the card** (`refinements.md` §9.6, measured 2026-12-12): writes of
  4–8 KB from the main loop to a file that grows as it goes ran at about
  435 KB/s, typically 7–15 ms a write, worst about 0.5 s. One 16 KB write took
  over a second.
  - Float stereo at 48 kHz is 384 KB/s, so at that rate a minute of recording
    takes about 53 s to save.
  - That is too slow. The slowness is probably the FAT's bookkeeping (the
    clusters given to the file one at a time) rather than the card. Step 1
    measures it.
- **The cores:** sound is made on cores 1–3 (`CMiniDexed::Run`). The card, Lua,
  MIDI, USB and the network share core 0. A save blocks only core 0.
- **Where the output is tapped:** `ProcessSound` on core 1, at the
  `WriteOutput` call.
  - `m_Mix` holds the chunk as floats: 2 channels, 8 with the quad DAC, 1 on a
    single core.
  - `FinishStereo` has already swapped left and right if
    `m_bChannelsSwapped` is set, so the recorder swaps them back: the file has
    left and right as they are meant.
  - The HDMI copy (`WriteHDMI`) is the same signal, so it needs no tap of its
    own.
- **Memory:** on a Pi 4, Circle puts memory above 1 GB in `HEAP_HIGH`, up to
  3 GB (8 GB in some builds: `memorymap64.h`). `new` and `malloc` take the low
  heap unless asked otherwise. Stereo float takes 23 MB a minute:
  - 2 GB Pi: about 40 minutes.
  - 4 GB Pi: about 80 minutes.
  - 1 GB Pi: only what the low heap has spare.
- **FatFs** is built with `FF_USE_EXPAND 0` (no `f_expand`) and
  `FF_USE_FASTSEEK 0`. Writes of whole sectors from a buffer go straight to the
  card, with no copy in FatFs's own buffer.
- **The watchdogs:** the hardware watchdog (`KickHardwareWatchdog`, at most once a
  second), Lua's per-pass limit (`CLuaEngine::StartWatchdog`), and the check that
  the sound is still running (`m_bAudioStopped`, `AudioStallMicros`).
  - A save must keep the hardware watchdog fed.
  - It must not run inside a Lua pass.
  - The sound cores must keep running and output silence, so the sound check
    does not fire.

## Design

### The recorder (C++, `src/audio/recorder.{h,cpp}`)

- **The buffer:** one block of floats, frames × channels, taken from
  `HEAP_HIGH` (`HEAP_ANY` on a Pi without high memory).
  - It is allocated on core 0 when the mode is set, at boot or later, and freed
    when the mode returns to `off`.
  - Its size is `record.seconds` × rate × channels × 4 bytes, cut down if the
    heap must keep a margin for Lua and the rest (64 MB is a first guess). The
    length actually given is reported.
  - The buffer is not cleared: only what has been written is ever read.
- **Core 1's part:** `Recorder.Write (m_Mix, nChannels, nFrames, bSwapped)`
  after the mix and before `WriteOutput`.
  - If the recorder is not running, that is one test and a return.
  - If it is running, it copies the chunk (swapping back if needed) and moves
    the write position on.
  - `once`: stops by itself when the buffer is full and says so.
  - `loop`: wraps to the start and counts the times it has wrapped.
  - There is no lock and no allocation. Core 0 reads the position and the state
    after a `DataMemBarrier`, as the cores already do for each chunk.
- **Start and stop from core 0:**
  - Start sets the position to 0, then sets "running".
  - Stop sets "stopping"; core 1 finishes its chunk, records where it ended, and
    sets "stopped". Core 0 waits at most a chunk for that.
  - The segment to save is then fixed:
    - `once`: 0 to the end position.
    - `loop`: the last N frames, which may be two pieces (the end of the buffer,
      then its start).
- **Peak and clip counts** are kept for the status, from the peaks `WriteOutput`
  already measures.

### The WAV file

- **The header:**
  - `RIFF`/`WAVE`.
  - A `fmt ` chunk with format 3 (IEEE float), 32 bits, the output's rate and
    channels. With more than 2 channels it uses `WAVE_FORMAT_EXTENSIBLE`
    (float subformat, a channel mask).
  - A `fact` chunk (the frame count), which the standard requires for float.
  - Then `data`.
- **The size is known before writing,** so the header is written once, at the
  start. There is no patching afterwards.
- **The header is padded to a whole sector** with a `JUNK` chunk. Every write
  of samples then starts on a sector boundary and goes straight to the card.
- **The name** is the next free `record.folder/record.prefixNNNN.wav`, by default
  `recordings/rec0001.wav`. The folder is made if it is missing. A name may
  also be given in the call.
- **WAV's 4 GB limit** is about 2.9 hours of stereo float. The buffer is
  limited to it.

### The save

- **It runs in the kernel's main loop as a mode, not inside a Lua pass.**
  `record.save()` (or a stop in `once` mode) asks for it. When that Lua pass
  ends, the kernel enters the save.
- **First it mutes:**
  - All notes off on every TG.
  - The master gain fades to 0 over a few ms, with the click-free ramp the gains
    already have.
  - The recorder stops (in `loop` mode it stopped as the save began).
- **Then it writes:**
  - Open the file, reserve its space in one go (see step 1: `f_expand` or
    `f_lseek` past the end), and write the header.
  - Write the samples in large pieces straight from the buffer, 256 KB to 1 MB
    each, chosen in step 1.
  - Then `f_sync` and close.
- **About once a second**, between pieces, a *quiet pass*:
  - Feed the hardware watchdog.
  - Yield to the scheduler once, so USB, the network and telnet run.
  - Give Lua the status. One call, `record.on_saving(done, total)`, redraws the
    LCD and HDMI screens. It runs under the usual pass limit.
  - Read the inputs once and look only for an abort. MIDI that arrives is
    thrown away: the sound is muted, and notes from during the save would hang.
- **Abort:**
  - The reset button on the save screen; the menu's back or cancel key; a MIDI
    message set in the config (by default CC 120 or 123 on any channel, so a
    panic aborts too); or `record.abort()` from the console.
  - The partly written file is removed. The recording stays in RAM, so it can
    be saved again.
- **Afterwards:**
  - Empty the MIDI queues.
  - Raise the master gain again, with the same ramp.
  - `loop` mode starts recording again.
  - Emit the event `record` with `{ state = "saved", file = ..., seconds = ... }`
    (or `"aborted"` or `"failed"`).
  - A failure (a full card, a write error) is reported, and the recording stays
    in RAM.
- **FTP and telnet during a save:** core 0 runs one thing at a time, so their
  file operations fall between the save's writes and cannot corrupt it.
  `FF_FS_LOCK` (`circle-fatfs-lock.diff`) stops them opening the file being
  saved. They are merely slow.

### Where it is written: the SD card or a USB drive

- **Circle supports USB mass storage.** `CUSBBulkOnlyMassStorageDevice` is made
  by Circle's USB device factory for any drive plugged in, as `umsd1`–`umsd3`.
  FatFs names those volumes `USB:`, `USB2:` and `USB3:` (`diskio.cpp`,
  `FF_VOLUME_STRS`). Nothing in MiniDexed uses them yet.
- **The setting:** `record.target = "auto" | "SD:" | "USB:"`.
  - `auto` (the default) uses the first USB drive if one is plugged in,
    otherwise the card.
  - The status says which was used.
- **Mounting:** `f_mount` on the first save to the drive, after Lua sees the
  device (`md_device_present("umsd1")`). It is unmounted when the drive is
  taken out.
  - USB starts after the first performance (2 s after Lua at the latest), so a
    drive plugged in at power on is there before anyone saves.
- **The write path is the same** on either: `disk_write` takes the volume's
  drive number.
- **A drive taken out during a save** ends the save as `failed`. The recording
  stays in RAM.
- **exFAT:** drives over 32 GB, and SDXC cards, come formatted as exFAT, which
  FatFs only reads with `FF_FS_EXFAT 1` (now 0). Turn it on, so a drive works
  as it comes out of the packet: a few KB of code. exFAT's specification has
  been open since 2019. `f_expand` and fast seek work on it.
- **Speed:** not measured yet. The bench from step 1 can measure it on .233
  with a drive plugged in (step 1b).
  - Circle's bulk-only transport sends one request at a time.
  - Circle's xHCI handles USB 3 speeds. Expect a typical drive to be at least
    as fast as the card.

### The card's fast mode (`sdfast`)

- **Off by default.** Circle's `SD_HIGH_SPEED` (50 MHz, after CMD6 if the card
  says it can) becomes a runtime flag: `circle-emmc-highspeed.diff` adds
  `CEMMCDevice::SetHighSpeed (bool)`.
- **It is set from `cmdline.txt`,** as `sdfast=1`. `circle_stdlib_app.h` reads
  it with `mOptions.GetAppOptionDecimal` before `mEMMC.Initialize ()`.
  - It cannot be a Lua setting: the card is started before Lua runs.
  - A card that misbehaves is fixed by deleting the option on a PC.
- **What it gives,** on .233: card writes about 20% faster, reads twice as fast
  (loading banks, the boot).
- **What it is not:** the 100 MHz modes (SDR50/SDR104) need 1.8 V signalling,
  which Circle does not do.
- **The status shows the card's bus speed** (`record.status().card_mhz`).

### The release image: 7 GiB, 32 KB clusters

- Today the image's file system is 256 MB. The images are to fit any card sold
  as 8 GB, as smaller cards are rare.
  - A card sold as "8 GB" holds 7.4–7.9 GB (10^9 bytes, less what the card
    keeps for itself), so an image of exactly 8 GiB would not fit.
  - Make it **7 GiB** (7.5 GB), FAT32 with 32 KB clusters (`mkfs.vfat -s 64`):
    229,000 clusters, well over FAT32's minimum of 65,525.
  - `make-image.sh` takes the size and the cluster size. `package-release.sh`
    passes `7G`.
- **The download stays small:** the image is mostly empty, so the zip barely
  grows. The image file is made sparse (`truncate`), so building it uses no
  more disk.
- **Writing it does take longer.** Imager and Etcher write every byte: about 7
  GB at the card's 10–20 MB/s, 6–12 minutes, against seconds today. Say so in
  the README.
- **Other sizes** use `MiniDexed-VERSION-files.zip` instead:
  - Format the card as FAT32 (exFAT will not boot the Pi), with 32 KB clusters,
    and copy the files on.
  - The README gives the steps for Windows (`format /FS:FAT32 /A:32K`, or a tool
    for cards over 32 GB, which Windows will not format as FAT32), macOS
    (`diskutil eraseDisk FAT32 ... MBRFormat`) and Linux (`mkfs.vfat -F 32 -s
    64`).

### Lua (`src/lua/record.lua`, `recordapi` FFI functions)

```lua
record.mode(m)           -- "off" | "once" | "loop" (allocates or frees)
record.start()           -- once: from empty; loop: from empty again
record.stop()            -- once: stop and save (unless record.save_on_stop = false)
record.save([name])      -- write what is held (loop: the last N s)
record.abort()           -- during a save
record.status()          -- { mode, state, seconds, max_seconds, peak, clips,
                         --   saving = { done, total, file } }
```

- **States:** `off`, `idle`, `recording`, `full`, `saving` and `held`
  (`held`: stopped, not saved yet).
- **Config** (a `record` table in the Lua config; `config.set` works at runtime):

  ```lua
  record = { mode = "off", seconds = 600, format = "float", -- or "16"
             target = "auto", folder = "recordings",
             prefix = "rec", save_on_stop = true,
             abort = { cc = { 120, 123 } } }
  ```
- **Actions** (`actions.lua`): `record_start`, `record_stop`, `record_toggle`,
  `record_save` and `record_abort`. Buttons, encoders, MIDI maps and the
  keyboard can then use them, as they use other actions.
- **The menu** gets a Record page: the mode, the length, start or stop, save,
  and the state with its time (`menus.lua`).
- **The display:** a small REC mark with the elapsed time on the LCD and HDMI
  status lines, and a saving screen with a progress bar and "press back to
  abort".

## Steps

1. **Measure the card on .233 (results first).** A temporary console command, in
   a kernel put on with `deploy.py try`, writes a 64 MB file and reports for
   each case the MB/s, the typical write time and the worst:
   - 4 KB, 64 KB, 256 KB and 1 MB writes;
   - a file that grows as it goes, against one whose space is reserved first
     with `f_lseek` past the end, against one reserved with `f_expand`
     (`FF_USE_EXPAND 1`).

   It also notes the high and low heap free on .233. The test file is removed
   afterwards. Whether we need `f_expand` (a new upstream patch, with an entry in
   `notes/upstream_patches.md`) and which write size to use are chosen from these
   results. Stop and report.
1b. **A USB drive measured** with the same bench (`USB:`), once one is plugged
   into .233. That needs the drive mounted, and exFAT if the drive has it.
2. **The recorder and the WAV writer, tested on the host.** `recorder.cpp` and
   `wavfile.cpp` are kept free of Circle, apart from a file interface, so the
   host tests can build them. The tests check:
   - the header (Python's `wave` cannot read float, so a strict parser of our
     own, plus `sox --i` if it is installed);
   - `once`: what goes in comes out unchanged, and a full buffer stops it;
   - `loop`: wrapping, with a counter written as the signal so the order can be
     checked across the wrap;
   - the swap undone;
   - 1, 2 and 8 channels.
   - 16-bit: the conversion, the dither's level and spectrum, clipping
     counted, a header of format 1.
   - The writer's runs: a fake volume, with runs of many sizes and a piece cut
     at a run's end (the bug the bench had).
3. **Into the kernel.** The tap in `ProcessSound` (all three paths), the
   allocation, the save mode in the main loop with its quiet passes, the mute
   and the abort, and the watchdogs. The FFI functions and `record.lua`.
4. **Tests in QEMU.** QEMU has no sound output. Is the output path driven
   there? If not, a test hook feeds the recorder from the engine.
   - The Lua API's states and errors.
   - A save that makes a valid file of the right length (read back with
     `md_fs` and checked).
   - An abort that leaves no file.
   - `off` that frees the memory (`md_heap_free`).
   - A buffer too big, cut down.
5. **On .233.** A hardware test (`tests/hw`):
   - Record a known note.
   - Save; check the time taken against step 1's estimate.
   - Fetch the file over FTP, then check its length and rate, that it is not
     silent, and its pitch.
   - `loop` mode across a wrap.
   - An abort, and the sound back afterwards.
   - The underrun count unchanged by recording. A 30-minute recording, if the
     memory allows.
6. **The menu, actions, display and config,** with their menu tests refrozen.
7. **The card's fast mode** (`sdfast`) and **the release image** (7 GiB, 32
   KB clusters, the README's formatting steps). Both are separate from
   recording and can go in at any point.
8. **The docs:** `README.md` (the feature, the time a save takes), `using_lua.md`
   (the API, the config, the event) and this note, which becomes the design
   once it is built.

Each step is committed when it works. Stop and report after step 1 and step 5.

## Step 1: the card measured (2026-12-23)

**Setup.**
- The bench was `md_card_bench` and `tests/cardbench.lua`, on the branch
  `rec-bench` (temporary, not merged).
- .233 is a Pi 4 with 1 GB: there is no high heap, and 0.9 GB of the low heap
  is free.
- Its card is 30 GB, but its file system is the 256 MB development image
  (`make-hw-sd.sh`), which `mkfs.vfat` formats with **512-byte clusters**.
  228 MB is free.

**How the file is written** (MB/s over the whole call, which includes
reserving the space):

| How | 25 MHz | 50 MHz |
|---|---|---|
| `f_write`, a file that grows (4 KB–1 MB pieces) | 0.38–0.42 | |
| `f_write` after `f_lseek` reserved the space | 0.43 | |
| `f_write` after `f_expand` | 0.45 | 0.44 |
| `f_expand`, then `disk_write` straight to its sectors, 1 MB | 7.7 (32 MB) | 8.5 (32 MB) |
| `f_lseek` reserves, fast seek's map of runs, `disk_write` per run, 4 MB | 5.95 (64 MB) | 5.96 (64 MB) |
| the same, the writing alone (without reserving) | **12.4** | **14.8–16.5** |
| raw multi-sector read | (12.5 at most) | **23.5** |

- **`f_write` is slow on this card** because it stops each write at a
  cluster's end. With 512-byte clusters, a 1 MB write is 2048 writes of one
  sector, each about 1.2 ms. A file that grows is no worse than one whose
  space is reserved.
- **Writing whole runs is limited by the bus.** At 25 MHz, multi-sector
  `disk_write`s of 1–4 MB reach the bus's 12.5 MB/s. At 50 MHz they reach the
  card's write speed, about 15 MB/s. Single writes take 50–400 ms; none took
  over a second.
- **Reserving the space is what remains slow on this card:** 7 s for 64 MB
  with `f_lseek`, and 1.2–1.8 s for 32 MB with `f_expand`. It is per cluster,
  so with 32 KB clusters it takes 1/64 of that. `f_expand` fails (FR_DENIED)
  when there is no contiguous free space as large as the file. Here that was 64
  MB on a 228 MB volume, nearly empty but fragmented.
- **50 MHz (`SD_HIGH_SPEED` in Circle's `emmc.cpp`, off upstream):**
  - The card switched to it, and every byte read back as written (192 MB,
    both read paths).
  - Writes are about 20% faster and reads twice as fast.
  - Circle only switches if the card says it can (CMD6). Tried on .233's
    card only.

**The write path, then:**
- `f_expand` with `opt` 0, which only finds a contiguous run if there is one, then
  `f_lseek` 1 MB a step to reserve the space there (making the chain in one `f_expand`
  held the main loop 1.2–1.8 s for 32 MB, so about 10 s for 200 MB), then
  `CREATE_LINKMAP` for the runs.
- `disk_write` straight to each run in pieces of 1–4 MB, going through the
  sector cache (`circle-fatfs-cache.diff` updates it on writes).
- Then `f_sync` for the directory entry. FatFs needs `FF_USE_FASTSEEK 1` and
  `FF_USE_EXPAND 1` (`circle-fatfs-bulk.diff`).
- Expected save time:
  - On a card with 32 KB clusters: about 1.6 s a minute of stereo float at
    15 MB/s (2 s at 12), so 30 minutes takes about 50–60 s.
  - On the 256 MB image: about 4 s a minute, mostly reserving the space.

**Problems found:**
- **The release image** (`package-release.sh`: `make-image.sh -p IMG
  256M`) is the same 256 MB, 512-byte-cluster file system. A user who flashes
  it can record about 10 minutes before the card is full, and the space is
  slow to reserve. Possible fixes: a larger image with larger clusters, or a
  first boot that grows the partition (not possible on FAT from Circle; it
  would need a tool on the PC).
- `.233`'s own card has the same limits until it is reformatted with a
  larger partition.

## Answered (2026-12-23)

- **Fast mode:** an option, off by default.
- **The release image:** 8 GB-class cards, with instructions for reformatting
  to other sizes.
- **16-bit WAV** as an option, converted as it is written.
- **Recording to USB drives** as well as the card.

- **Low-memory Pis record too.** Every Pi may record; the length is limited by
  the memory spare.
- **No saving while recording.** A save always stops the recording first.
- **The mix only**, for now.

## Built (2026-12-23): steps 2-8

What differs from the plan above:

- **Memory:** the buffer is allocated once per kernel life and kept: Circle's heap never
  reuses a block above 512 KB after a free, so `off` does not free it, and a later larger
  `record.seconds` asks again (from the heap with more free, keeping `record.reserve_mb`).
  The 2 MB staging buffer for 16-bit is kept the same way.
- **Files:** `src/audio/recorder.{h,cpp}` (core 1's tap, the once/loop buffer),
  `src/audio/wavsave.{h,cpp}` (the header, float or dithered 16-bit, a step at a time),
  `src/support/runwriter.h` and `bulkfile.{h,cpp}` (whole sectors straight to the card a run
  of clusters at a time: `f_expand` finds a contiguous run if one is free, `f_lseek` makes
  the chain there 1 MB a step, then the cluster map; `f_write` only when there is no
  map), `src/core/recording.{h,cpp}` (owns them; `BeginSave`, `Slice`), `src/lua/record.lua`.
- **The save:** `CMiniDexed::RecordSlice` in the main loop writes for 250 ms, then lets the
  loop run once (Lua, the display, MIDI). The output ramps to zero over a chunk (the
  notes play on, unheard); at the end the TGs are silenced and it comes back. Abort: Back or Home in the menus (a `ui.event` hook takes
  every menu event while saving), `record_abort`, or a panic (C++, as it arrives, if
  `record.abort_on_panic`). An aborted file is removed, the recording kept.
- **Lua:** `record.start/stop/toggle/save/abort/status`, actions `record_*`, a Record menu
  (in the main menu when `record.mode` is not off at the boot), the save's progress as a
  menu message, hook `record.changed`. A change of mode, seconds or reserve_mb lets the
  recording go; format, target, folder and prefix keep it.
- **Fast mode:** `circle-emmc-highspeed.diff` makes `SD_HIGH_SPEED` a run-time flag; `sdfast=1`
  in `cmdline.txt`; `record.status().card_mhz` says which. Not tried on .233 with the flag:
  a card that fails at 50 MHz there could not be recovered without someone at the Pi (the
  compile-time 50 MHz bench kernel, step 1, did run and read back every byte).
- **USB:** `md_fs_mount` mounts `USB:` (`umsd1`) when a drive is present; exFAT is not on
  yet, and no drive has been tried.
- **The release image:** 7 GiB, 32 KB clusters (`tools/make-image.sh -c 32`), sparse;
  formatting steps in `tools/release-readme.txt`.

**Tests:** host `recorder` (175 checks) and `bulkfile`, in-kernel `test record` (QEMU and .233, the same
hash), `tests/hw/record.sh` (.233, a held A4 for 30 s, all checks passed). Before the space
was reserved in slices, a 59 MB save held the main loop 8.5 s inside `record.save`.
Measured before the chain was always made in steps (a contiguous run was then made by
`f_expand` in one call, quicker): to be measured again.

| | .233, 512-byte clusters, 25 MHz |
|---|---|
| 30 s stereo float (11.0 MB) | saved in 1.8-2.2 s (5-6 MB/s, the space reserved included) |
| the same as 16-bit (5.5 MB) | 0.9-1.4 s |
| loop, 10 s kept of 25 | 0.5-0.9 s |
| 157 s stereo float (57.4 MB) | 15.7 s (3.7 MB/s): the space reserved (a chain: no contiguous run that long free) about 6 s, f_expand's search of the FAT about 1 s, then written. `record.save` returns in 3 ms; the console answers every 0.3 s through the save |
| abort | taken before the first slice ended; no file; the recording kept |
| underruns | none while recording, none from the saves |
| the file | 30.06 s, peak 0.008 (TG 1 at the card's volume), pitch 436 Hz (A4; autocorrelation's step) |
