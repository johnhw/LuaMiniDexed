# Recording: wishlist

Follow-ups to recording (`notes/recording.md`, built 2026-12-23), from the user after the
tests on .233 (2026-12-23). The rule throughout: one recording at a time, and nothing new
on the sound cores beyond a copy of a buffer.

Items 1 to 5b are built (below, in brief: the user docs are `docs/configuring.md`,
Recording, and `docs/using_lua.md`, Recording). **5c is on ice** (2026-12-23, the user:
the use case is not clear yet).

## Built (2026-12-23)

| Item | Commit | What |
|---|---|---|
| 1. Dry recording | 15ad1ad | `record.source = "dry"`: the TGs' mix before the effects, at the master volume (copied in `FinishStereo`); stereo output only, from the next start |
| 3. Loop saves join up | 664bd78 | each save starts the loop from empty (it already did); a Broadcast WAV `bext` chunk in every file, its time reference the first sample since the boot, so DAWs place consecutive saves on the timeline |
| 4. File names | a9d9d58, 45339f2 | `record.naming`: auto `recordings/NAME/SESSION/`, basic `recordings/`, custom `record.path/`; files `recording-0001.wav` on, never overwritten. `unit.name` (also the mDNS name); the session: 64 bits from the hardware RNG once a boot, `hardware.session`, `hardware.session_name` (two words, `words.lua`). Shown in the Record menu (File) and the dashboard's Configuration panel |
| 2. USB drives | 45339f2 | Circle's USB storage back in the build (`circle-usb-storage.diff`: no wait for an empty card reader), exFAT on; `storage.lua` mounts drives as they come and go (hook `storage.changed`); the dashboard's Disk light; `md_device_present` sees block devices. No free-space report (dropped by the user) |
| 5a. MIDI in | a616247, 65cccf7 | `record.midi`: every message that came in (all devices merged, before Lua), saved as track 1 of `NAME.mid` beside the WAV, its time in ms from the WAV's first sample (the arrival time mapped to the recorder's clock: `CRecorder::Stamp`, `md_record_clock_at`) |
| 5b. MIDI out, the patch | 03cc235 | a track per TG in `NAME.mid`: what each TG was given after Lua (the engine's event hook into `CEventLog`: notes, pedals, wheel, breath, foot, aftertouch, pitch bend, volume, expression, pan, notes off, panic); `record.patch`: the performance at the start as `NAME.lua` |
| Follow-ups | 41485b0, dd0ecb5 | the MIDI file's tracks end with held notes and pedals let go; what `midi.input` brings in kept in the input's track; `smfplay.lua`, a MIDI file player into the input (loop, the live tempo, a recording's own devices; `patch` and `record` play a take again through its own performance or a new sound and record it: a render); the console's `play`, the action `play_recording` |

Decisions taken on the way: dry has the master volume and is not offered for 8 outputs;
with `unit.name` set the network suffix is always used; the session survives a Lua reset
and is new at each reboot; numbers past 9999 get no special case; the MIDI input is one
multi-channel track as received, the output a track per TG; folders nested under one
root, `recordings/`.

**Not yet tried** (need someone at the Pi): a real USB stick (FAT32 and exFAT), an empty
card reader plugged in (the stall the patch fixes), pulling a drive out mid-save, a stick
plugged in while running (QEMU's test has it there from the boot). GPT-partitioned drives
will not mount (`FF_LBA64 0`). Tests that cover the rest: host `recorder` (the clock, the
stamp, the event ring, the WAV header), `test record` in QEMU and on .233 (the same hash),
`tests/run-usbdrive.sh`, `tests/hw/record.sh`.

## 5c. The settings transcript (on ice)

**Wanted (maybe):** with each recording, every change to a setting or the patch while it
was recorded, timestamped as the MIDI is, so that the MIDI, the starting patch and the
changes together say what made the sound. **On ice** (2026-12-23): the use case is not
clear. A readable record of what changed? An exact re-render (another effect, a better
quality)? They need different amounts of work.

What exists to build on: the engine's event hook (5b) already sees every TG parameter
change (`SetTGParam`: cutoff, resonance, sends, detune, ...), kept in the ring and dropped
when the MIDI file is written (only pitch bend, volume, expression and pan go into it).

The questions to settle first (2026-12-23):

1. **What counts.** (a) TG parameters (seen already); (b) voice edits: whole voices loaded,
   bytes written (SysEx, menus, the editor), operator extensions, gains, wave tables, the
   operator mask; (c) synth-wide: effects parameters, master volume, tuning, response
   curves; (d) Lua state that reaches the engine only as sound: the mod matrix, audio-rate
   curves and LFOs, per-note gain and pitch. Proposed: (a) to (c), with (d)'s set-ups
   (curve definitions, matrix routes) but not their moving values.
2. **Where.** The engine's setters (complete: nothing reaches the sound without them; in the
   engine's terms, translated to names when written) or Lua's (`synth.set`, `fx.set`:
   readable, but anything going round them is missed). Proposed: the engine. Its
   `TRACE (TraceSynth)` lines cover only 8 of its 19 setters (not voice loads and writes,
   the operator extras, response curves, per-note gain and pitch), and effects parameters
   and curves are set elsewhere: so about a dozen more hook points.
3. **The format.** A Lua file that replays itself through the scheduler
   (`recording-0001.changes.lua`: `{ 12.345, "tg", 3, "cutoff", 55 }` rows and a small
   player, or `at(t, function() ... end)` lines); a voice load one row with its hex.
4. **The goal.** A readable record, with a replay good enough to audition (proposed), or
   an exact re-render (needs (d) in full, the notes replayed from the TG tracks, and even
   then timing makes it close, not sample-exact).
5. **Loop mode.** The patch is taken at the loop's restart, the saved window may begin
   later: fold the changes before the window into the patch (proposed), or write both as
   they are.
6. **Cost and default.** Another ring of 16-byte events (voice loads kept aside): a knob
   swept at 100 changes a second is 1.6 KB a second. `record.changes`, default off until
   used.

A cheap middle way, if only (a) is wanted: write the TG parameter changes the MIDI file
leaves out (already in the ring) as text beside it, and nothing else.
