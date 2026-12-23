# Recording: the plan

Record the output to RAM as it is played. When the recording stops, write it to
the card as a WAV file, with the sound muted until the file is written. Plan
written 2026-12-23; nothing built yet.

## Decisions (agreed)

- **The format is 32-bit float WAV.** Its samples are the floats the mix makes,
  before they are converted for the DAC. Peaks over full scale are kept, and
  nothing needs dither.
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

### Lua (`src/lua/record.lua`, `synthapi` FFI functions)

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
  record = { mode = "off", seconds = 600, folder = "recordings",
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
7. **The docs:** `README.md` (the feature, the time a save takes), `using_lua.md`
   (the API, the config, the event) and this note, which becomes the design
   once it is built.

Each step is committed when it works. Stop and report after step 1 and step 5.

## Open questions

- **Low-memory Pis** (1 GB Pi 4, Pi 3, Zero 2): allow `once` only, with a short
  limit? Or refuse to record? Decide from the heap free measured in step 1 and
  in QEMU.
- **Save during `once` recording:** should `record.save()` without a stop be
  allowed, saving what is held so far and then going on recording? It is the
  same as stop then start, except for the gap. First guess: no; stop first.
- **What is recorded:** the master output only. A TG on its own, or a dry mix
  before the effects, could come later from the same recorder (another tap
  point). Not in this plan.
