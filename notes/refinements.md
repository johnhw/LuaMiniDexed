# Refinements: a review and a plan

Where the Lua branch stands after Steps 1–11, and what to do next. It covers the core and
small changes to Synth_Dexed. DX7-style synthesis stays as it is: nothing here replaces
the engine, and every engine change sounds exactly the same as today until a script
uses it.

## 1. Where we are

**The goal is largely met.**
- Everything that isn't audio is Lua: the UI, menus, MIDI handling, settings,
  performances, voice banks, microtuning, the scheduler, curves, effects routing,
  learn, controls and recovery. That's about 10,000 lines in 35 modules.
- What remains in C++ (about 10,800 lines) is drivers, the audio path, the four
  effects and a thin native API.
- A user can change behaviour at several levels:
  - **Settings:** `minidexed.lua`, which is itself Lua.
  - **Scripts:** `SD:/lua/scripts/` or SysEx, attached through about 20 hook points.
  - **Menus:** menu items, actions and console commands.
  - **Modules:** any module can be replaced by a copy on the SD card.
- Robustness work (Step 8) keeps a broken script from silencing the instrument.

**The gaps are below the level of a TG.** Everything a script can touch is per TG or
global:
1. **No per-note or per-voice control.** A script can't give one note its own pitch,
   level, pan or pressure once it is playing. Poly aftertouch, MPE-style bends, per-note
   drift or velocity-to-pan are out of reach, so the "layers" use of many TGs is the
   only way to get variety.
2. **Timing is quantised to the audio chunk.** A note from Lua or MIDI takes effect at
   the start of the TG's next chunk, 128 frames (2.7 ms) at the defaults. So a
   scheduled delay of 0.5 ms or 2 ms sounds the same, and micro-delays,
   strums and humanising have a coarse floor.
3. **Scripts can't see voice state.** There's no way to ask how many voices are
   sounding, which notes are held, or how loud a voice is. Meters, smarter CPU
   guarding and voice-aware scripts need this.
4. **Response curves are fixed.** The controllers (wheel, breath, foot, aftertouch) map
   linearly or reversed, through one of three hard-coded modes. Velocity can be
   remapped in a note hook, but not the controllers' internal response.
5. **No MIDI routing by device.** Each TG only has a channel, so with 32 TGs, or two
   keyboards, TGs can't be split by input port.

## 2. Bugs found in this review

To fix first: each is small.

| # | Where | Bug | Effect |
|---|---|---|---|
| B1 | Synth_Dexed `Dexed::keydown`, new-voice path | It sets `voices[i].key_pressed_timer`, where `i` is the loop counter, not the voice `note` just started | Stealing the "oldest" voice picks the wrong one, often a just-pressed note |
| B2 | Synth_Dexed `millis()` (synth.h) | `CTimer::GetClockTicks()` is 32-bit microseconds, which wrap every 71.6 minutes | After about 72 minutes of uptime the oldest-voice comparison inverts for notes held across the wrap |
| B3 | `CDexedAdapter` locks (dexedadapter.h) | Note calls on core 0 and `getSamples` on cores 1–3 share one `IRQ_LEVEL` spinlock per TG. Core 0 waits with interrupts off while a TG renders, and a burst of note calls on one TG can starve the audio core | Unmeasured so far (this session's dropouts turned out to be throttling), but a latent risk at 32 TGs. Section 4, C1 removes it |
| B4 | The `watchdog` QEMU test | Hung once, after a full reset into safe mode while the suite was loaded. Passed 3 of 3 on its own | Possible rare hang in the safe-mode reset path. Reproduce under load, then fix |
| B5 | The FTP server (src/net) | After a run of RETRs for missing files it refuses connections, and after stopped transfers it answers "421 Maximum number of connections reached" for a while | `deploy.py` and `load.sh` work around it. Free a worker's slot when its connection closes |
| B6 | Upstream `cmdline.txt`, fixed on this branch | Without `fast=true`, the first time the SoC passes 60 °C Circle drops the CPU to 600 MHz for good | Fixed here (`fast=true socmaxtemp=78`). Worth reporting upstream |

## 3. Core: low-hanging refactors

| # | Change | Why | Effort |
|---|---|---|---|
| R1 | A `channels.lua` (or a `midi` export) for `Omni = 16, Disabled = 17` and the 1–16 ↔ 0–15 conversions | The same constants are redefined in menu, midi, synth, perf and ui | Small |
| R2 | An `audio.budget()` helper: µs per chunk from the settings | Computed separately in cpuguard, the load test and the profile | Small |
| R3 | Split `menu.lua` (1633 lines): the menu data (parameter tables, menu lists) from the engine (navigation, editing, display) | It's the largest module and the one users most want to customise. Split, a user can replace the data without copying the engine | Medium |
| R4 | `md_boot_mark`: drop the 16-name cap, or add marks to the C++ table directly | Hit while measuring boot time | Small |
| R5 | `console stats`: add the CPU temperature and clock, cpuguard's state and voices per TG | Diagnosis without a script | Small |

## 4. Core: features worth adding

| # | Feature | What it unlocks | Effort |
|---|---|---|---|
| C1 | **A lock-free, timestamped event queue per TG.** Note on/off, pedals, panic and controller refresh are queued from core 0 with a sample time. `CDexedAdapter::getSamples` renders the chunk in blocks of `_N_` (64 frames, 1.3 ms) and applies each event at its block | Removes B3 (no shared lock on the note path), and timing gets 2× finer for free (block, not chunk). Opens `md_keydown_at(tg, note, vel, delay_us)` for micro-delays, strums and humanising, with the delay chosen in Lua (velocity-mapped, random, per layer). No Synth_Dexed change: the adapter splits the call | Medium |
| C2 | **Voice state for Lua:** `md_voice_count(tg)` (sounding, held) and `md_voice_info(tg, i)` (note, key down, level from `peekVoiceStatus`) | Meters, voice-aware scripts, a smarter cpuguard (count voices actually sounding), tests | Small |
| C3 | **MIDI routing by device:** each TG gets an optional input device (or device mask) as well as its channel, in midi.lua with a performance field | Two keyboards, or splits for 17–32 TGs (MIDI's 16 channels) | Small/medium, all Lua |
| C4 | **cpuguard, gentler:** fade voices out over one block instead of cutting them, and drop the quietest releasing voices first | Removes the click when it drops voices. Needs E3 | Small, after E3 |
| C5 | **Velocity and controller curves as data:** a 128-entry table per TG from Lua (`tuning.lua`-style helpers: power, S-curve, from points) for velocity, wheel, breath, foot and aftertouch | Playable response tuned per keyboard or per patch without scripts. Velocity is Lua-only; the controller curves need E4 | Small |
| C6 | **Note-limit splits in the menus** (they exist as performance fields), with a "split at the next key" action | Live splits and layers without editing files | Small, Lua |

## 5. Synth_Dexed: small changes

These are added to `src/patches/`, beside `synth-dexed-tuning.diff`, and applied the same
way (`Synth_Dexed.mk`, applied once, the build fails if it doesn't apply). Each one:
- **Changes nothing by default:** sound is bit-identical until a script uses it. That
  holds by construction: the original code runs while the feature is unused. The QEMU
  suite does not capture audio, so it does not check this.
- **Costs nothing when unused:** a branch per voice per block at most. The load test
  measures it.
- **Is one patch per feature**, so any of them can be dropped or sent upstream.

| # | Change | Unlocks | Size |
|---|---|---|---|
| E1 | B1 and B2: the right voice's timer, and 64-bit ticks for `millis` | Correct oldest-note stealing | A few lines |
| E2 | **Voice allocation preference.** A free voice first: one not sounding at all, then the quietest releasing voice (`env_[].getsample()`, already computed), then the oldest held. Today it's round-robin: the next voice whose key is up, even if its release is still loud | Fewer audible steals at full polyphony, which matters more at 24 notes × 32 TGs | ~20 lines in `keydown` |
| E3 | **Per-voice gain and pitch offset.** Two fields in `ProcessorVoice`: `gain` (float, 1.0) and `pitch_offset` (logfreq, 0). The gain is applied in the mix loop of `getSamples`, the offset added to `pitch_mod` in `Dx7Note::compute`. Set by MIDI note: `setNoteGain(note, g)`, `setNotePitch(note, offset)`, found through the voices playing that note | **Poly aftertouch** (pressure → per-note level: a Lua mapping), **MPE-style per-note bends**, per-note drift and detune ("analogue" spread), velocity-mapped detune, glides on one note of a chord. Lua does the mapping; the engine only applies two numbers | ~40 lines |
| E4 | **Controller response tables.** In `Controllers::applyMod`, an optional pointer to a 128-entry table per source (wheel, breath, foot, aftertouch), used in place of the linear/reverse/direct formula when set | Expressive curves (breath, aftertouch) from Lua data (C5) | ~15 lines |
| E5 | **Per-voice EG bias from poly pressure.** Like E3's gain, but added to the voice's `eg_mod` input (`amod_3` in `Dx7Note::compute`), so pressure acts through the patch's amp-mod sensitivity, as the DX7's own aftertouch does, but per note | Poly aftertouch that respects the voice's AMS settings (more DX-like than E3's plain gain) | ~20 lines |
| E6 | **Stereo voices.** `getSamples(L, R)` with a per-voice pan (E3-style field, centre by default). The TG's mixer channel becomes stereo in, with the TG pan applied on top | Note-to-pan, round-robin spread and unison width inside one TG (today spread needs several TGs: `examples/scripts/spread.lua`) | Medium: also changes CMiniDexed's TG buffers and mixer. **Last, and optional** |

Leave alone: the operators, the envelopes' shapes, the LFO (one per TG, as on the DX7),
the algorithms, the filter (PluginFx), and the msfa/MkI/OPL engines.

## 6. Order

Each stage is committed and tested on its own. For the engine stages: the QEMU suite
must still pass, and `tests/hw/load.sh` on the Pi must show no added cost.

1. **Fixes:** E1 (B1, B2) and E2, then B4 and B5.
2. **C1, the event queue:** it removes B3 and is the base for timing features. A
   test checks event order and timing within a chunk (keydown, keyup, panic).
3. **C2 voice state and R1, R2, R5:** quick, and C2 helps test everything after.
4. **E3 per-note gain and pitch,** with a Lua `expression.lua`: poly aftertouch → level,
   per-note pitch, and an example script (MPE-style bends on one channel per note).
5. **E4 and C5 curves,** with menu entries for the common shapes.
6. **C3 routing by device and C6 splits:** completes the 32-TG layering story.
7. **C4 gentler cpuguard:** needs E3's gain.
8. **R3 menu split.**
9. **E5 and E6:** only if E3 proves popular; E6 is the largest change here.

## 7. Not planned

- Per-voice LFOs, new operators or algorithms, a new filter: these change the synthesis
  model.
- A general audio graph: the effects route (Step 10) already covers the four
  effects. More effects are separate work.
- Sample-accurate (rather than block-accurate) events: at 64 frames (1.3 ms) the
  remaining jitter is below what is audible in note timing. Going further means
  changing Dexed's inner loop.

## 8. Progress

**Stage 1, fixes.**
- **E1 (B1, B2):** `synth-dexed-voices.diff`. Each key press gets the next number of a
  counter, in place of `millis()`, and the new voice's own. Ties no longer depend on
  the clock, and nothing wraps for 4 billion presses.
- **E2:** a new note takes, of the voices whose key is up, one that has never
  played, then a released one rather than a sustained or held one, the quietest first
  (the loudest carrier's level), with round robin from `currentNote` in a tie. Mono
  mode is as before. The Synth_Dexed patches now stack: `apply-synth-dexed.sh`
  applies them in order and records the set applied.
- **B4:** two faults, both seen under heavy host load:
  - **The double stop:** after the watchdog stopped a runaway loop, the console's
    pcall caught it and the tick went on. But the stop limit still counted from the
    tick's start, so the watchdog armed again 10 ms later and stopped the rest of the
    tick, outside any pcall. That failed the tick, so an unwanted automatic reset
    followed, and a later one (within 10 s, in safe mode) left Lua stopped. The limit
    now counts from the last stop.
  - **The give-up message** now says why Lua was left stopped.
  - **A test flake:** the watchdog test's busy helper now injects any events it had
    not reached by the end of its window.
  - **Not reproduced:** one hang, during a reset's boot, did not come back in 32
    loaded runs after the fix.
- **B5:** after RETRs of missing files, data connections were refused. The client
  connects to the passive port before it sends RETR, so each failed RETR left one
  connection queued, and four filled the backlog. Each PASV now opens a new listener
  (ports 9000–9015 in turn), and it is closed after the transfer command. The "421"
  in `load.sh` was only its own sessions overlapping (one connection is allowed).
  Killed clients free the slot at once.
- **Tests:** the QEMU suite passes unchanged. On the Pi 4 (32 TGs × 24 notes),
  the worst chunks are 1986 µs (notes on) and 1941 µs (struck again), against 1962
  and 1931 µs before: no added cost.

**Stage 2, C1 (delayed events), with a change of plan.**
- **What was built first:** every note and control queued, and applied by the
  rendering core. That moves each note's set-up (`Dx7Note::init`, a few µs) from
  core 0 into the audio budget. On the Pi 4, at 32 TGs × 24 notes all struck at once,
  the worst chunk went from 1941 µs to 2876 µs (108%, dropouts).
- **What was kept:** an event with no delay is applied at once on core 0, under the
  lock, as before. Only delayed events are queued (lock-free: one writer, core 0 with
  IRQs masked; one reader, the rendering core). While any are waiting, events with no
  delay are queued too, so the order holds.
- **The effect on B3:** it stays for undelayed notes. The lock is the cheaper of the
  two, as the measurement shows.
- **Rendering:** a chunk is split into 64-frame blocks only when a delayed event is
  due inside it, so it is bit-identical when there are none.
- **The rules:**
  - Events apply in time order, and in the order queued when times tie.
  - A key up never applies before a waiting key down of its note (a quick key
    under a strum).
  - A panic or All Notes Off drops the note ons still waiting.
- **The API:**
  - The natives `md_keydown_at`, `md_keyup_at` and `md_tg_control_at` take a delay
    in µs.
  - `midi.play(status, d1, d2, delay_ms)` delays a note.
  - The in-kernel test `events` covers order, blocks, ties, key-up ordering,
    panic and `midi.play`.
- **Tests:** the QEMU suite passes. On the Pi 4 (32 × 24), 1941 µs (notes on) and
  1931 µs (struck again): the same as before.

**Stage 3, C2 voice state and R1, R2, R5.**
- **C2:** `md_voice_count(tg, &down)` (voices sounding, as
  `Dexed::getNumNotesPlaying`, and keys down) and `md_voice_info(tg, i, &info)`:
  - `note`: the key, without the voice's transpose;
  - `down`, `sustained`, `sounding`;
  - `level`: the loudest carrier, log2.

  Both are read under the TG's lock, and Lua has `synth.voice_count` and
  `synth.voice_info`. The in-kernel test `voicestate` checks them, and through them
  stage 1's voice choice and oldest-note steal (B1 would fail it).
- **R1:** `channels.lua` holds `Omni`, `Disabled`, `from_setting`, `matches` and `name`,
  used by menu, midi, synth, ui and perf. midi.lua keeps its own inline `matches`,
  since it runs for every message.
- **R2:** `config.audio_chunk(cfg)` returns the frames and µs of a chunk, for
  cpuguard and the load test.
- **R4** (in no stage of the order, so done here): the boot marks copy their names,
  64 of them; the separate 16-name table for Lua's is gone.
- **R5:** `console stats` adds the temperature, the clock (and its most), the guard's
  state, the voices per TG, and the voices sounding and down per TG.
- **Tests:** the QEMU suite passes. On the Pi 4 (32 × 24), 1951 µs and 1934 µs.

**Stage 4, E3 per-note gain and pitch.**
- **The patch:** `synth-dexed-notes.diff`.
  - `ProcessorVoice` gets a `gain`, ramped over one 64-frame block from where the
    last block ended. The original mixing loop runs when both ends are 1.
  - `Dx7Note` gets a `pitch_offset_`, added to `pitch_mod`, so fixed-frequency
    operators don't move.
  - Both are set by key with `setNoteGain` and `setNotePitch`, for the live voices
    on that key, and reset when a voice takes a new note.
  - There's no lock: they're single-word writes that the renderer only reads.
- **MiniDexed:**
  - `md_note_gain` (0 to 8) and `md_note_pitch` (semitones, ±48) apply the TG's
    note limits and shift, like notes do.
  - `md_voice` gains `gain` and `pitch`.
  - `md_tg_peak(tg)` reads a TG's last chunk, as a meter.
- **Lua:** `expression.lua` has `note_gain`, `note_pitch`, `tgs(ch)` and
  `poly_pressure(depth_db, curve)`, a hook on `midi.poly_aftertouch`. The example
  `mpe.lua`:
  - applies per-channel bend and pressure to that channel's notes;
  - re-applies a channel's last bend and pressure to its new notes in `midi.after`,
    since an MPE controller sends them before the note on.
- **Tests:** the in-kernel test `expression` checks:
  - gain 0.5 halves the TG's peak;
  - the voice shows its gain and pitch;
  - the other key is untouched, and the pitch is clamped;
  - a new note starts afresh;
  - poly pressure works, and switches off.

  `mpe.lua` was checked by hand in QEMU: a bend before the note on, a second channel,
  pressure, and the master channel. Bit-identity by default isn't checked by any test
  (the suite has no audio capture); it holds by construction, since the unchanged
  code runs whenever the gain is 1 and the offset 0.
- **Load:** the QEMU suite passes. On the Pi 4 (32 × 24), 1961 µs (notes on), 1947 µs
  (struck again) and 1790 µs (held), against 1941–1986, 1931–1941 and 1745–1776: within
  noise, and at most 1–2% for the gain check per voice and block.

**Stage 5, E4 and C5 response curves.**
- **The patch:** `synth-dexed-curves.diff`. `FmMod::curve` is an optional table of 128
  values; `applyMod` maps the controller's value through it before range and mode.
  `Dexed::setControllerCurve(source, table)` sets it. It runs at controller refresh,
  not per sample, so it costs nothing.
- **MiniDexed:** `md_tg_response(tg, source, table)` copies the table into a per-TG
  store and refreshes the controllers.
- **Lua:** `response.lua` has:
  - the shapes as text: `linear`, `soft` (power 0.6), `hard` (power 1.7),
    `s-curve`, `power G` and `points X Y ...`;
  - the builders `power`, `s_curve` and `points`;
  - `set`, `get` and `table`.

  Velocity is Lua-only: `midi.lua` looks up the TG's table per note on, and never
  maps a velocity to 0.
- **Performance and menu:** five optional performance fields under `response`, and
  the TG menu has a Response submenu (Velocity, Mod Wheel, Foot, Breath,
  Aftertouch). It steps through the named shapes, and a curve set elsewhere shows as
  "Custom".
- **Tests:** the in-kernel test `response` covers:
  - the shapes and the errors;
  - velocity 100 through `points 0 0 127 64` plays at 50;
  - velocity 1 still plays;
  - the wheel at full gives 125, 63 through its curve, and 125 again when linear
    (`md_test_tg_modulation`).

  Saving and reloading a performance keeps the responses (checked by hand in QEMU).

**Stage 6, C3 routing by device and C6 splits.**
- **Routing:** `midi.tg_device(tg, "umidi1,ttyS1")` limits a TG's channel messages
  to those inputs. It costs one table lookup per TG and message.
  - Notes played by scripts and the panic CCs reach every TG.
  - SysEx is not filtered.
  - Performances keep it as the optional `device` field.
  - The TG menu has a Device item: Any, then each input that is not "ui".
    `events.devices()` lists them.
- **Splits:** in Note Limits, Select on Low or High arms learning, and the next note
  on sets the limit (the note is not played). Split sets this TG's low to the key and
  ends the other TGs on its channel (omni included) just below it. If the menu
  leaves the item first, the learning is dropped and the note plays.
- **Test:** the in-kernel test `routing` covers any device, a single device, others
  only, a list, a script's notes, and a panic CC from a filtered input.
- **The menu test's walk was stale:** its TG menu indices predated Delay-Send, so
  "cutoff" swept Detune, and so on. The indices are corrected, and Delay-Send,
  Device and Note Limits are walked too.

**After stage 6 (outside the plan, on request):**
- Response curves are point tables interpolated by `curves.eval`, and scripts can add
  named curves.
- `patch.lua`: voices as tables, with single-voice and 32-voice SysEx in and out.
- `performance.capture` and `apply_table`.
- `checkpoint.lua`, with button actions.

## 9. Second review (after stage 6)

The question: is it clean, user-configurable, flexible and powerful, and what is still
simpler than it looks? Sizes: 38 Lua modules, 10.6k lines (menu.lua 1.8k; synth, midi,
config and performance 0.7–0.8k each). The C++ outside third-party code is 17.6k lines,
and 4k of that is networking.

### 9.1 Simplifications

1. **One table per TG setting.** A TG setting has up to six names. Pitch-bend range,
   for example:
   - the parameter number `P.PitchBendRange` = 11 (CMiniDexed's enum order, kept for
     the traces);
   - the setter `md_pb_range`;
   - the state key `pb_range`;
   - the performance's in-memory name `PitchBendRange` (the ini name);
   - the file path `pitch_bend.range`;
   - the menu's parameter.

   Adding a setting means editing perf.lua's schema, performance.lua's `apply` and
   `gather`, and the menu. Stages 5 and 6 each did all four. Instead:
   - Give each schema row its getter and setter (or a `synth.params` name). `apply`
     and `gather` become loops, and the ini-era middle names go.
   - `tools/ini2lua.py` reads those names from perf.lua, so it would keep its own
     table.
   - About 150 lines less, and no "set but never saved" bugs.
2. **Equivalence shims from the migration:**
   - in synth.lua: the `md_*` setter names, the `P` numbering, `%u` formatting and
     "as C++ stored it" clamping for inactive TGs;
   - in perf.lua, unsigned 32-bit numbers.

   These were there to prove the Lua matched C++ line by line, and that is done. Retire
   them once, at a quiet point (after stage 9), with a single refreeze of the trace
   hashes.
3. **The menu test navigates by position.** It went stale without anyone noticing: it
   predated Delay-Send, so "cutoff" swept Detune (fixed in stage 6). Add a console
   `menu goto TG1/Note Limits/Low` that finds items by name, and generate the walk by
   names. Then new items don't shift it, and an index can't silently point at the wrong
   item.
4. **menu.lua** is 1.8k lines: this is R3, stage 8.
5. **Small:**
   - `CMiniDexed::GetTGParam` is never called.
   - `midi.lua` keeps its own copy of channel matching (noted in stage 3).

### 9.2 Configurability

6. **Settings can't change at runtime in one general way.** minidexed.lua is read at
   boot. Some modules have `configure(cfg)` (midi, fx, ui), and others read `cfg`
   once. Add `config.set(path, value)`: check the value against config.lua's schema,
   update `config.current`, and run a `config.changed` hook that the modules'
   `configure` listen to. Scripts, the console and SysEx could then change settings
   without a reboot. A checkpoint could also include the settings that differ from the
   file.
7. **The scope of a checkpoint:** the performance (all per-TG state, effects, routing,
   responses, voices), the master volume, the tune offset and tunings. It doesn't
   include settings (see 6) or which scripts are loaded. That is deliberate: a
   checkpoint is data, and a script keeps its state through the performance hooks.

### 9.3 Power

8. **Recording** (requested, not started). Feasible in the plan's terms:
   - The output stage (core 1) copies each chunk into a lock-free ring: 16- or 24-bit,
     about 2 MB, which is 5–10 s of slack.
   - Lua, on core 0, writes the ring to `SD:/recordings/NNNN.wav` a few KB per pass,
     and fixes the header sizes on stop.
   - The cost on the audio core is a copy of 128 frames: negligible.
   - The risk is SD write stalls on core 0 (MIDI handling waits during a write). That
     needs measuring on the Pi. If writes of 4 KB stay under about 2 ms, it is
     acceptable; if not, recording waits for a write path off the main loop.
9. **Performances could save voices as tables** (readable diffs) instead of hex, as a
   setting. Hex stays the default: it is short, and older builds read it.
10. **Remaining stages:** 7 (gentler cpuguard), 8 (menu split), 9 (E5/E6).

### 9.4 Robustness

11. **`checkpoint.save` writes its file at once** (10–20 KB): a pause in MIDI handling
    while it writes. Use performance.lua's chunked writer, or measure first.
12. **Velocity curves are applied in `midi.lua`.** Notes from the MIDI inputs and from
    `midi.play` go through them. A script calling `md_keydown` directly does not, and
    that is intended (the natives are the raw layer).

### 9.5 Suggested order

1. 9.1.1, one table per TG setting: the biggest simplification. It touches perf.lua,
   performance.lua, synth.lua and the menu. File formats don't change.
2. 9.2.6, runtime settings.
3. Recording (9.3.8), measured on the Pi first.
4. Stages 7–9.
5. 9.1.2 and 9.1.3, test-facing cleanup with one refreeze.

### 9.6 Progress

- **Done:** 9.1.1 (one table per TG setting), 9.2.6 (`config.set`, the console `set`,
  checkpoints keep changed settings), stage 7 (C4: dropped voices fade out, held notes
  kept), stage 8 (R3: `menus.lua`). Checkpoint files are written a sector per main-loop
  pass, like performance saves.
- **Recording: pinned** (left for later, at the user's decision), blocked by the card. Measured on the Pi 4 (the card in use), writing
  from the main loop:

  | Write size | Typical | 99th percentile | Worst | Rate |
  |---|---|---|---|---|
  | 4 KB | 7.3 ms | 23 ms | 472 ms | 437 KB/s |
  | 8 KB | 15 ms | 36 ms | 343 ms | 435 KB/s |
  | 16 KB | | | over 1 s (watchdog) | |

  Stereo 16-bit at 48 kHz is 192 KB/s, so the card would be busy about 45% of the
  time. Each write blocks core 0 (Lua, MIDI, USB) for 7 ms on average and up to a
  second. A ring buffer covers the audio side, but MIDI would stall. Options: record
  to RAM (a Pi 4 holds tens of minutes) and write the file after stopping, a sector
  per pass as checkpoints are; or drop recording.
- **Stage 9 (E5, E6):** waits on E3 being used, as planned.
- **9.1.2, 9.1.3, 9.1.5 done:** the TG parameters are set and got by name only (the
  numbering, the if-chain and the unsigned conversions gone: synth.lua, perf.lua);
  `menu goto PATH` goes to an item by name, and the menu walk is written with names;
  `CMiniDexed::GetTGParam` and midi.lua's own channel matching removed. One refreeze:
  the synth traces name the parameter (`tg_set tg=0 volume=100`, `delay_send` traced
  too), and the menu walk takes direct routes. The parameter changes are otherwise the
  same, line for line, and the performance files the walk saves are unchanged.

### 9.7 Hardware test pass (Pi 4)

Run over FTP (there is no serial console): a test script as `lua/startup.lua`, its
results written to the card. The card's own settings and performances were put back
after each run.

**Equivalence.** Every in-kernel test (tests/lua) ran on the Pi with QEMU-like
settings. All passed. The hashes for config, configlua, patch, perf and voices differ
from QEMU's because of the environment: Wi-Fi/I2S settings, the Pi 4's default
polyphony and the card's own banks.

**Under play** (the card's settings, 16 TGs, 32 voices each, 256 notes held):

| Phase | Longest chunk | Longest main-loop tick | Result |
|---|---|---|---|
| idle | 169 us (6%) | 1.1 ms | |
| voices 32/8/2/full x10 | 747 us | 1.1 ms | no TG over its count |
| `config.set` x200 | 877 us | 3.6 ms | 0 errors |
| effects routes x40 | 979 us | 1.0 ms | 0 errors |
| panic, CC 120 + 123 | 1127 us (42%) | 1.2 ms | 512 voices silent in 4.9 ms |
| checkpoint save/restore x30 | 680 us | 50 ms | 0 errors |
| every performance (122) | 781 us | 37 ms | longest load 97 ms |
| program changes, 27 banks | 166 us | 9.4 ms | 0 errors |
| performance save x5 + delete | 672 us | 54 ms | all saved and deleted |

No audio overruns and no faults in any phase. Lua memory stayed between 1.7 and 3.7 MB.

**Bugs found and fixed:**
- A 16 KB card write took over a second. The watchdog stopped Lua and the kernel
  reset it. Card I/O now kicks the watchdog, and a tick the watchdog stops is
  tolerated twice before a reset (88afbd3, bf83196).
- With the card's performance (TGs 3-16 on channel off), CC 120 on every channel
  left the notes that scripts played on those TGs sounding. A panic CC now reaches
  channel-off TGs (bf83196).
- Two tests depended on the order they ran in (fdf5a68).
- The Pi had no MIDI device, so the hook robustness checks injected nothing.
  `midi.input` now feeds a message through the hooks and routing as if from a device.

**The Pi stopped after the fifth full reset (once).** `robust.lua` (old kernel) did four
full resets in a row, each about 270 ms plus the script's 5 s wait; after the fifth
request the Pi did not come back, not even to ping, until it was power-cycled. Then
the kernel with this pass's fixes did 40 resets in a row (about 0.9 s each, the C heap
steady at 969 MB free, Lua 1.4-1.6 MB) and the same `robust.lua` again (5 resets),
without a fault; it has not happened since. No log survived it (no serial console).
A hang outside Lua (C++, a driver) had no way back, so the chip's watchdog is now on:
the main loop restarts its time once a second, and if the loop stops for
`lua.watchdog_hardware` seconds (default 15, the chip's most; off in QEMU) the Pi
restarts (7406f20). Tested: Lua's watchdog off and a script looping forever, the Pi
restarted by itself and came back; never fired in 45 minutes of soaks.

**Found on QEMU while the Pi was down** (probing failure cases; each fixed and tested):

| Probe | Before | Now |
|---|---|---|
| A full reset during a chunked save | the performance or checkpoint file cut short (lost) | written to `.tmp`, swapped in within one pass: the old file stays whole |
| 10 keys down, then 600 CCs in one burst | the queue full, the note offs dropped: 10 stuck notes | the queue's last 64 places take only messages that end sound |
| A script taking all memory | Lua got "not enough memory", then C++ `new` threw: the kernel stopped | `lua.memory_limit` (default: all but 64 MB), the heap's block sizes up to 16 MB (Circle lost freed blocks over 512 KB for good) |
| `print` of a long text | one garbage byte (a stack slip in `Print`) | right, cut at 1 KB with its length |
| `synth.set(tg, "channel", 99)` | a C++ assert: the kernel stopped | the channel is kept to 0-15/omni/off; values are kept to range; non-numbers refused |
| A performance file that loops | Lua held for the watchdog's 1 s | stopped after 10M instructions, as the settings file |
| "Lua was busy for N ms" | measured from the last card access (0 ms shown) | the whole tick |

Probes that found nothing wrong: 18 resets with the network up (the C heap
steady); 3 minutes of random MIDI (Lua and the heap level off); erroring,
looping and deeply recursive hooks (removed, notes still play); scripts that
loop at load time (stopped after the boot limit of 10 s, then skipped) or in a
task (cancelled after 1 s); errors in `__gc`, an error object whose
`__tostring` fails; curves with NaN, infinite or badly ordered points; the
32-bit clock's wrap (every use is a difference). An 8-minute soak with everything at once
(random MIDI every 20 ms, a performance change every 3 s, a setting every 2 s,
checkpoints, effect routes): 0 errors, 0 faults; Lua memory 1.6 to 2.0 MB and
levelling off, the C heap 4 MB down at a falling rate (buckets filling). The
console over QEMU's serial loses input past 2 KB at once (Circle's buffer): a
limit of the test input, not a fault. One observation: a script
that hangs while loading at boot holds the boot for the 10 s boot limit.

**After the power cycle, on the Pi** (the kernel with every fix above):

- The hook checks through `midi.input`: an erroring `note_on` hook is removed and the
  note plays; a looping one is stopped after 1.1 s (the audio's longest chunk 106 us
  meanwhile) and the next note plays; a failing task is cancelled and the others go on.
- A note that arrives while the boot's performance is still being applied (the first
  second or so) is lost, as in the C++ version: the load sets every TG.
- Boot (three cold boots, from reset): the first audio buffer at 0.70 s, Lua main at
  0.85 s, the performance applied at 0.98 s, USB at 2.2 s.
- Load, 16 TGs x 32 voices, all notes, every effect: longest chunk 47% of the budget.
  Soaks with a 3 MB file going to the card and back by FTP all the time: 10, 5, 5 and
  30 minutes at 46-47%, 71 C at most, Lua 1.7-3.0 MB with no growth. One chunk in one
  5-minute soak took 3017 us (113%); it did not happen again in the 45 minutes after.
  With the CPU guard on: 47% (it had nothing to do at 1500 MHz). 8 TGs: 25%. Notes held
  5 minutes: 42-46%.
- The in-kernel tests again: all pass but reverb's "enabled" check, which reads the
  reverb's state at boot; the card's start-up performance (`SD:/performance.lua`)
  turns the reverb off. Like the config, patch and voices hashes, an environment
  difference, not a fault.

**FTP uploads held up the main loop** (fixed, 4a6421e). FTP's upload synced the file
after every 1.5 KB network block: 2000 syncs for 3 MB, 100 KB/s, and during the soak
the main loop stood still for up to 1.9 s at times (a MIDI note waiting that long is
skipped as late). Now the file is written through and closed once: 3 MB in 9 s
rather than 28, round trips byte-identical, the soak's longest gap 0.2-1.0 s.

**The card is slow at times: a known limit.** Circle's card driver waits busily (its
`NO_BUSY_WAIT` is off), so whatever touches the card holds core 0 until the card is
ready. With no FTP, a script's small writes took 20-100 ms; just after a big upload
the card paused up to 2 s for its own housekeeping, and a Lua write then waited that
long ("Lua was busy for 2039 ms"). Nothing writes the card by itself while playing:
only saves, checkpoints, MIDI learn and FTP, all asked for. The boot's USB start holds
the main loop 2.3 s (by design: after the first performance sounds). Letting the card
and USB drivers yield (`NO_BUSY_WAIT`), with saves done by a C++ task, would take these
off the main loop; not tried (it changes the drivers' rules).

## 10. Third review (after the operator waves)

The question: is the code simple and Lua-first, with no habits left from the C++ port?
The C++ side was already thin: the engine, the drivers, and the panics (in C++ on
purpose, step 9). The warts were in naming and in arithmetic copied from C++. All are
fixed (2026-12-15):

1. `synth.voice_set` wrapped a value past its range (300 set 44, a C byte cast); it
   now holds it to the range (3ed7a08).
2. Unused natives went (`md_fs_rename`, `md_fx_get`, `md_tg_controller` with
   `CMiniDexed::SetTGController`). The boot marks and the free heap had no reader: the
   console's `boot` and `stats` show them (c99256d).
3. The operator extension was seven stacked Synth_Dexed patches, each a diff on the
   ones before; now one, `synth-dexed-waves.diff` (6b6015d).
4. Targets had two vocabularies: `targets.lua` for CCs, learn and actions (setting
   units, `"tg3.cutoff"`), and the curves' own list for curves and modulation (0..1,
   the TG apart). Now one list, one unit: curves and routes take any `targets.lua`
   name in its own units. A route also moves voice parameters and other numeric TG
   settings at control rate, without saving the modulated value (47980e4).
5. The menu's frequency text was code in `menu.lua`, with a magic `== 2`; it is the
   layout's formats now. The TX81Z tables were copied into Lua; `tx81z.lua` asks the
   engine (`md_tx81z_freq`).
6. C arithmetic: CC scaling truncated toward zero (`maplong`); `synth.lua` cast as C
   (`int`, `u8`); the menu imitated single precision. All round now.
7. Names: `perf.lua` is `perffile.lua`, `menus.lua` is `menu/layout.lua`, `amount`
   (an alias of p1) is only the modulation target. The boot's one `modules` step is
   a step per module (bcc46c8).

Kept on purpose: the settings defaults in both `config.h` and `configschema.lua`
(C++'s are the fallback when Lua fails; `tests/host/config-defaults.sh` checks that
they agree).

## 11. Fourth review (before the release)

The question: simplicity, uniformity and extensibility, for the scripts' side above all.
The model held (hooks with owners, a release per module, actions, targets, the boot
and tick lists); the warts were two broken examples, and places where one thing was
done two ways. All fixed (2026-12-15), but the per-pass names (`tick`, `run`,
`poll`, `drain`, `flush`): renaming them was judged churn for nothing.

1. `examples/scripts/mpe.lua` hooked `midi.pitchbend`, a point nothing runs: its
   per-note bend did nothing. `spread.lua` called `synth.md_voice_load`, which does
   not exist. Both fixed; `tests/lua/examples.lua` loads and plays every example
   (failing both before), and `hooks.on` warns of a point nothing runs or declares
   (`hooks.point`).
2. `config.on_change` ran only the first handler of a setting: `midi.lua` configured
   the UI for it, and a script's handler never ran nor went with the script. Every
   handler runs now, a script's is its own (released, removed if it fails); each
   module registers its own (cpuguard's was in `main.lua`). A module a script is the
   first to `require` loads with no owner, so what it registers at load stays when
   the script goes (before, it went with the script).
3. A curve on a per-TG target without a TG moved TG 1; `set:` and a route move every
   TG. A curve moves one, so it now asks which.
4. Voice parameters as targets were the voice's bytes (algorithm 0-31, detune 0-14),
   unlike a voice table, the menus and the files (1-32, -7..7). Now in the table's
   numbers, and switches and choices by name too (`set:op1.mode=fixed`).
   `synth.voice_get`/`voice_set` stay the byte layer.
5. Setters: `true`, or `nil` and why. `fx.set` had kept a bad value silently,
   `gpio.write` returned `false`, `midi.send` `false, "dropped"`, `synth.voice_set`
   nothing. `tuning.set(tg, hz)` takes the TG first (`"all"`: every TG), and
   `tuning.offset(c)` (get and set in one) and `logging.set` are
   `tuning.set_offset` and `logging.set_level`.
6. Module constants are in ms (the `modules` setting changes them): `menu.MessageTime`,
   `display.ActivityTime`, `ui.StepInterval` and `main.LongGap` were in us.
7. `events.lua` had a registry of its own beside the hooks, with a kind nobody used;
   it is two lists now, for `midi.lua` and `ui.lua`.
8. Scripts made notes with status bytes (`0x90 + ch - 1`), the one place they saw
   channels from 0: `midi.note_on(ch, note, vel [, delay_ms])`, `midi.note_off` and
   `midi.control` take 1-16. `synth.tg_count()` for the TG count (spread.lua read it
   from the native API).
