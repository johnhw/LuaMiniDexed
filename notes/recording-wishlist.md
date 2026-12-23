# Recording: wishlist

Follow-ups to recording (`notes/recording.md`, built 2026-12-23), from the user after the
tests on .233 (2026-12-23). **Planned, not built.** Each item says what is wanted, how it
fits what exists, and what is still to decide. The rule throughout: one recording at a
time, and nothing new on the sound cores beyond a copy of a buffer.

Order of work (decided 2026-12-23, easiest first): **1**, **3**, **4**, **2**, then **5**
in three steps: **5a** MIDI in, **5b** MIDI out, **5c** the settings transcript. Each is
committed when it works and tested as recording was: host tests where the code allows,
`test record` in QEMU, `tests/hw/record.sh` on .233.

## 1. Dry recording (small)

**Built** (2026-12-23, 15ad1ad): `record.source`; on .233 the mix's reverb tail after a note is
0.0019 of its start's energy, the dry's 5e-63.

**Wanted:** a setting to record the sound without its effects. It only changes where the
recorder's buffers come from; one source at a time, no recording of both at once.

- A setting `record.source = "mix" | "dry"` (default `mix`, as now).
- **Dry** is the TGs' stereo sum after each TG's level and pan, before chorus, delay,
  reverb, the master EQ and compressor; the master volume applies (decided 2026-12-23).
- The tap moves in `CMiniDexed::ProcessSound`: the recorder's `Write` takes the dry sum
  instead of `m_Mix`. The dry sum has to exist as a buffer in each of the three paths:
  - stereo (`FinishStereo`): the TG sum is made before the effects; copy it there.
  - mono (`MixMono`): the same, one channel.
  - 8-channel output (`Mix8`): there is no stereo dry mix. Either dry is not offered
    there (the setting falls back to `mix`, logged), or dry means one channel per TG.
    Proposed: not offered, for now.
- A change takes effect at the next start, never during a recording (`record.lua`
  refuses it while recording, or holds it until the stop).
- Costs a copy of one chunk per chunk when on; nothing when off.
- Tests: `test record` records with `dry` and an effect on (reverb), and checks the
  dry file has no tail after the note's release while the mix does.

## 2. USB storage: an indicator (small to medium)

**Built** (2026-12-23): Circle's USB storage had been left out of the build (an empty card
reader held the main loop 10 s at each plug-in): back in, with `circle-usb-storage.diff` (no
medium: no wait; else 2 s at most). exFAT on (`circle-fatfs-bulk.diff`). `storage.lua` mounts
USB:, USB2:, USB3: as drives come and goes (hook `storage.changed`, `storage.mounted`, held
while a save writes); `hardware.usb("storage")`; the dashboard's Disk light.
`md_device_present` now sees block devices (it never saw `umsd1`, so the mount on a save
could not have worked). `tests/run-usbdrive.sh`: QEMU with a FAT32 drive (mounted, a
recording saved there and read back on the host) and a blank one (not mounted, why logged,
recordings to the card). Not tried: exFAT (no formatter here), a real drive, an empty card
reader, pulling a drive out mid-save.

**Wanted:** a light in the status pane while a USB storage device is plugged in. (The
free space in the log is dropped, 2026-12-23: the user has other ways to find it, and
a second's stall on a large drive is not worth it.)

- **exFAT first** (`FF_FS_EXFAT 1` in Circle's `ffconf.h`, a line in
  `circle-fatfs-bulk.diff`): most sticks of 64 GB and more come as exFAT, and a light
  for a drive we cannot write would mislead. Check the kernel's size and that FAT32 cards
  behave as before. `CBulkFile` reserves with `f_expand` and maps the chain the same way
  on exFAT (FatFs handles both); the run map needs checking there (exFAT's contiguous
  files have no chain: `f_expand` must succeed or the map is empty).
- **Mounted when plugged in**, not only when a save looks: the main loop already sees USB
  devices come and go (Circle's plug and play, the HDMI dashboard's USB MIDI, keyboard
  and pad notices). On `umsd1`'s arrival, `md_fs_mount("USB:")`; on its removal, the
  unmount (as `record.lua`'s poll does now). A hook point `storage.changed (volume,
  present)` for scripts.
- **The light:** the HDMI dashboard's status pane gets a USB storage marker beside the
  MIDI, keyboard and pad ones; the LCD's status line a character, if there is room.
  While a save writes to the drive, the marker shows it (blinks, or a second state).
- No free-space report. (A save still checks the room first, `CBulkFile::Open`'s
  `f_getfree`: on exFAT that is the stall, once a save.)
- Not testable in QEMU (no USB storage there); on .233 with a drive plugged in, FAT32 and
  exFAT both, and pulled out mid-idle and mid-save (the save must fail cleanly, the
  recording kept).

## 3. Loop mode: each save starts a fresh window (small)

**Built** (2026-12-23): the clearing was already there (`CRecorder::Start` begins from empty, and
loop mode starts it again after each save); added the `bext` chunk (`CWavSave::TBroadcast`, the
header now 1024 bytes), its time reference from the recorder's clock (every chunk's frames since
the boot: `GetHeldStart`). No date or time in it: the Pi has no clock set (no NTP).

**Wanted:** activating loop recording, and each save in loop mode, clears the loop
buffer, so consecutive loop saves are consecutive pieces of the performance: no repeat,
no overlap.

- Today a save in loop mode keeps the last `record.seconds` and recording starts again
  after the save, from the buffer as it was. Instead: after each save, and when loop mode
  is switched on, the buffer is emptied (`CRecorder::Clear` then `Start`).
- Nothing is lost across a save: the sound is muted while the file is written, so the
  next piece starts where the last ended, in what was heard.
- Something can still be lost: if more than `record.seconds` passes between saves, the
  oldest of it is gone. That is the point of a loop, but the gap should be visible:
- **A Broadcast WAV `bext` chunk** in every file (once and loop), with `TimeReference` =
  the file's first sample counted from the session's start (§4's session), plus the
  originator (MiniDexed, its version) and the date and time if the clock is set (NTP).
  Most DAWs place a BWF file at its time reference when it is dropped in, so the pieces
  line up on the timeline by themselves, and a gap shows as a gap. The header has room:
  it is 512 bytes now with JUNK padding; `bext` is 602 bytes plus its header, so the
  data moves to 1536 (a multiple of the sector, as now).
- The recorder already counts every frame since its start (`GetTotalFrames`); the session
  count is a 64-bit frame counter in C++ that survives Lua resets.
- Tests: host test of the header (`bext` parsed, the reference right across a wrap); in
  QEMU, two loop saves whose references differ by the first's length plus the time
  between them.

## 4. File names: the Pi's name, the session, numbers (medium)

**Changed** (2026-12-23, the user): nested under one root, `recordings/NAME/SESSION/` (auto) and
`recordings/` (basic): the card's root gains one folder however many Pis and boots, each Pi's
sessions together; the bext description names the Pi and the session.

**Built** (2026-12-23): `record.naming` (auto, basic, custom) and `record.path` in place of
`record.folder` and `record.prefix`; `unit.name` (a new section, `unit`): the folders and the
mDNS name (always `MiniDexed-NAME` when set); `md_session_id` (Circle's RNG, RNG200 on the Pi
4 and 5; kept in C++ across Lua resets), `hardware.session`, `hardware.session_name`,
`hardware.name()`; `words.lua` (the list, 2048 words); `record.status().next_file`, shown as
File in the Record menu and as Recording in the dashboard's Configuration panel. A numbered
file is never overwritten (one there since is skipped); an aborted or failed save gives its
number back. .233 is `rabbit`; a boot there was `hockey-oval`.

**Wanted:** three naming modes:

| `record.naming` | the file |
|---|---|
| `auto` (default) | `<pi name>-<session name>/recording-<number>.wav` |
| `basic` | `wav/recording-<number>.wav` |
| `custom` | `<record.path>/recording-<number>.wav` |

Example: `tiger-acre-ruby/recording-0001.wav`.

- **The Pi's name:** its animal (`hardware.animal`, from the serial number's last byte:
  `animals.lua`), or a name the user gives it in the settings. One setting, e.g.
  `system.name` (default: the animal), letters, digits and `-`, used both here and as
  the network suffix: it overrides the animal in mDNS (`net.lua`'s candidates
  `MiniDexed`, `MiniDexed-<animal>`, `MiniDexed-<animal>-<serial8>`). There are only 256
  animals, so two Pis can share one (1 in 256); a given name is the fix, and session
  names keep their folders apart regardless.
  - Decided (2026-12-23): with a name set, the suffix is always used
    (`MiniDexed-tiger.local`); without one, as now (the animal only when the plain name is
    taken).
- **The session:** a 64-bit ID drawn at boot from the Pi's hardware RNG (Circle's
  `CBcmRandomNumberGenerator`; to check that it drives the Pi 4's RNG200 and the Pi 5's,
  else a fallback from the timer and serial), kept in C++ so a Lua reset keeps the
  session and a reboot starts a new one (decided 2026-12-23). Lua reads it as it reads the
  hardware ID: `hardware.session` (16 hex digits) and `hardware.session_name`.
- **The session's name:** two words from a 2048-word list, chosen by 22 bits of the ID
  (11 bits a word): `acre-ruby`. The list is `notes-local/sanitised_wordlist_2048.txt`
  (the BIP-39 English list, cleaned; 2048 unique words, at most 6 letters). It ships in
  the firmware, so it moves into the source (`src/lua/words.lua`, one string, split at
  load), with its origin noted; the user agreed (2026-12-23).
- **Numbers:** four digits, from 0001. A session folder is new at each boot, so it starts
  at 1; `basic` and `custom` folders are shared across sessions, so the next number is
  one past the highest there (as `next_name` does now). Past 9999 nothing special is done
  (the user: not a worry): `%04d` simply gives five digits.
- `custom`: `record.path` is a folder on the target volume (`record.target`), created
  if missing, both levels for `auto`.
- Replaces `record.folder` and `record.prefix` (a break, fine on this branch; the schema
  and `tools/ini2lua`-style porting notes say so).
- **Shown:** the current recording's name in the HDMI screen's configuration panel and as
  a read-only line in the Record menu. The number is fixed when a save begins, so it
  shows the next file's name until then, the file being written during a save, and the
  last saved after (`record.status().next_file`, `.file`).
- Tests: in QEMU, a fixed session ID through a test native so names are reproducible;
  the three modes; numbering across existing files; the menu line (menu test refrozen).

## 5. MIDI and the patch, recorded with the sound (large)

In three steps (2026-12-23): **5a** the MIDI in (track 1, with the file and its timing:
the easy one), **5b** the MIDI out (the TG tracks) and the patch, **5c** the settings
transcript.

**5a built** (2026-12-23): `recmidi.lua` keeps every message as it comes in (midi.lua's
`handle`, before the hooks: `midi.capture`), in an FFI buffer (131072 messages, 16 bytes
each; loop mode a ring, once mode stops when full), SysEx too, not the clock or system
messages. Each is stamped with its arrival on the recorder's clock:
`md_record_clock_at(us)`, from a stamp the audio core writes after each chunk
(`CRecorder::Stamp`: the clock and the time, under a sequence count). The frame: the
stamp's (the next chunk's start), plus the time since at the rate (at most a chunk), less
half a chunk: within half a chunk of the note's onset if Lua sees it at once. The save
writes `NAME.mid` (format 1, one track for now, SMPTE 25 x 40: milliseconds) of the WAV's
window (`md_record_info.held_start`, `frames`) after the WAV is saved. `record.midi`
(default on). Tests: the host (ClockAt), test record (notes from the kernel timer and a
SysEx: the file, the ports, evenly apart, the first note's onset in the WAV within 8 ms;
off; loop mode's window, emptied at each save). QEMU's sound runs slower than real time
(150 ms of notes are 79 ms of WAV there): the file is in the WAV's time, so it still fits.

**5b built** (2026-12-23): the engine calls a hook (`CSynthEngine::SetEventHook`) in
`KeyDown`, `KeyUp`, `SetTGControl` and `SetTGParam` (an active TG's, as given: every path
meets there, scripts, sched and midi.play's delays included); synthapi.cpp's hook puts each
into `CEventLog` (audio/eventlog.h: a ring of 16-byte events, 131072, set aside at the first
start) with its frame (`ClockAt` now, plus the delay), under `EnterCritical` (the panics
come from an interrupt). `md_record_tg_log(mode, n)`, `_count`, `_read` (paused only).
recmidi.lua writes a track per TG: notes, the pedals, wheel, breath, foot, aftertouch,
notes off, panic, pitch bend, volume, expression, pan (no other parameters: §5c). The patch
(`record.patch`): `performance.text()` (the performance file's text, voices as hex) taken
at each begin() (once: the start; loop: each restart), written as `NAME.lua` with the WAV.
Tests: host (the ring), test record (TG 1's notes as they came; a midi.in hook moving
notes up an octave and a midi.play delayed 50 ms seen in TG 1's track only; the patch's
TG 1 voice). Checked with an outside parser (Python) too.

**Wanted:** with each WAV, the MIDI that made it: the merged input stream (all devices,
before any processing) and the output stream (after Lua), and the patch at the time,
timed to fit the WAV. Optionally, later, every setting change as a stream.

- **The file:** a Standard MIDI File beside the WAV (`recording-0001.mid`), format 1:
  - track 1: the merged input before Lua, one track with every channel, as it was
    received (device, channel and data; the device as a port meta event);
  - tracks 2 to N+1: what each TG was given after Lua (note on/off, controllers, pitch
    bend, aftertouch), one track per TG, its channel the TG's (decided 2026-12-23).
  - Parameter changes (sysex, Lua's direct parameter sets) as SysEx where a DX7 message
    exists, else a private meta event (or left to the setting stream below).
- **Timing:** SMPTE division (25 fps x 40 = millisecond ticks) so time is absolute and
  lines up with the WAV in a DAW, with no tempo map. Each event is stamped with the
  recorder's frame count when it is taken; that can be a chunk late (about 2.7 ms at 128
  frames), so the event's arrival time in microseconds is mapped to frames instead,
  using the time of the current chunk's start.
- **Where it is taken:**
  - input: where C++'s input queue hands events to Lua (before `midi.in` hooks and the
    routing), one place for every device;
  - output: the native calls that reach the TGs (`md_tg_keydown` and the like), at the
    FFI boundary, so whatever Lua did is seen.
  - Both are on core 0 (the main loop), into an event buffer in memory (16 bytes an
    event; a few MB is hours of playing). Nothing on the sound cores.
- **Loop mode:** the event buffer is cut to the same window as the audio (events older
  than the window's start dropped at the save), and §3's clearing applies to it too.
- **The patch:** the performance as a Lua table (as `performance.lua` writes it) saved
  as `recording-0001.lua` beside the WAV. In once mode, taken at the start; in loop mode,
  the patch at the start of the kept window is not known unless taken then, so: a
  snapshot at each start and each save, and the changes between as events (§5's stream
  below makes that exact).
- **The setting stream (optional, later):** every change to a setting or patch
  parameter, timestamped, written as Lua lines (`t=12.345 tg[3].cutoff = 55`), so the
  replay format is Lua itself, run through the scheduler. It is only complete if every
  change goes through a few choke points: performance edits mostly do; menu edits and
  scripts calling the engine directly need checking first. With the input MIDI and the
  starting patch, it makes a recording reproducible: it could be rendered again, with
  other effects or at a better quality. Worth deciding after the MIDI files work; its own
  item then.
- Tests: in QEMU, notes injected at known times; the .mid parsed (a host-side checker in
  Python) and its events within a millisecond of the notes' onsets in the WAV; loop mode
  across a wrap; the patch file loads back as the same performance.

## Decided (2026-12-23)

1. Dry: the master volume applies. 8-channel output: dry not offered, for now.
2. The Pi's name: with a name set, the network suffix is always used.
3. The session: kept across a Lua reset, new at each reboot.
4. Numbers past 9999: no special case.
5. MIDI: the input before Lua as one multi-channel track, as received; the output after
   Lua one track per TG.
