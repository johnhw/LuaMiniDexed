# Performance

> **Read it** before you change a loop over samples, the DX7's engine, the way of a note, the main loop's work or the boot; and to look up what something costs. The HDMI screen's costs are in [`hdmi.md`](hdmi.md), recording's in [`recording.md`](recording.md), the cores' in [`engines.md`](engines.md).
> **State:** every measurement, on a Pi 4 where nothing else is said; a row more at each release.
> **In short:** the DX7 must stay as fast as at lua-1.5, and what a TG does not use costs it nothing (5% at most). Measure, don't reckon: before and after, by turns, in one session. `synthbench`'s hash (`350aa0e4`) says whether the sound is still the same.

**Parts:** [The rule (the user's, 22 December 2026)](#the-rule-the-users-22-december-2026), [The tools](#the-tools),
[The cost of a note, release by release](#the-cost-of-a-note-release-by-release), [How much fits](#how-much-fits), [Latency, boot and memory](#latency-boot-and-memory),
[The boot](#the-boot), [The card in RAM](#the-card-in-ram), [The loops over samples (25 December 2026)](#the-loops-over-samples-25-december-2026),
[Effects that can be moved (27 December 2026)](#effects-that-can-be-moved-27-december-2026), [What made it fast](#what-made-it-fast),
[The quick path (24 December 2026)](#the-quick-path-24-december-2026).

## The rule (the user's, 22 December 2026)

- **The DX7's 32 algorithms run as fast as at lua-1.4.1 and lua-1.5.** A feature a TG does
  not use should cost it nothing; 5% is the limit.
- **The tight presets still fit** at the same polyphony: 16 TGs of 32 notes at 192 kHz, 32 of
  32 at 96 kHz, 64 of 32 at 48 kHz. (Since 24 December each has about a fifth to spare.)
- What cannot be kept that cheap goes behind a mode chosen once a block for a TG.

**Check it** with kernels from before and after, in the same session, as the Pi drifts by a
few ns from day to day.

## The tools

- **[`tests/hw/synthbench.lua`](../tests/hw/synthbench.lua):** the engine alone, 24 voices of 16 notes. It gives ns a note
  for each block of 64 frames, and a hash of the output. A change meant to leave the sound
  alone keeps every hash (the total is `350aa0e4`).
- **[`tests/hw/dx7speed.py BEFORE`](../tests/hw/dx7speed.py):** the check above in one command: the kernel of a commit and this clone's, built, put on the
  Pi by turns and compared by `synthbench`. It fails if the second is over 1% slower, and puts the Pi's own kernel back.
- **`tests/hw/load.sh TGS NOTES`:** everything on, against the time a chunk plays for (2666 µs
  at the default). The longest chunk varies by about 100 µs from run to run.
- [`tests/hw/filterbench.lua`](../tests/hw/filterbench.lua): the TG filters. `~/build/tgperf/`: scripts to build, load and
  compare kernels, and the profiling sources.

## The cost of a note, release by release

`synthbench`, the mean of three runs or more. Add a row at each release ([`releasing.md`](releasing.md)).

| Kernel | ns a note a block | Hash | Measured |
|---|---|---|---|
| lua-1.4.1 | 2236 (2226-2242) | 350aa0e4 | 2026-12-22, built from the tag |
| lua-1.5 | about 1861 | (350aa0e4) | not itself: its kernel does not come up as a trial boot. f1c484b, with the same Synth_Dexed patches, 1857-1864, 2026-12-22 |
| main c0369ac (no release) | 1867 (1862-1876) | 350aa0e4 | 2026-12-22, after the DX7II features and algorithms |
| main 57a51c8 (no release) | 1878-1890 | 350aa0e4 | 2026-12-23, after the code review (21cffd1 in turn: 1864-1868) |
| the quick path (no release) | 1196-1198 | 350aa0e4 | 2026-12-24 |
| the bug hunt's fixes (no release) | 1197-1199 | 350aa0e4 | 2026-12-24; the boot as before, 1.04 s |
| lua-1.6 | 1203-1214 | 350aa0e4 | 2026-12-24, with the Pi 4's newer firmware; `load.sh 16 32`: 24% at worst |
| 54601a5 (no release) | 1213-1216 | 350aa0e4 | 2026-12-26, a TG's level taken in each chunk; 558fcda in turn: 1201-1209. The pad core's note as before, 4.8 us a block |
| a synth for each TG, a kernel with the DX7 alone (no release) | 1201-1209 | 350aa0e4 | 2026-12-26; `load.sh 16 32`: 23% at worst |
| lua-1.7 (cba39fe4, its Lua and docs not yet the last) | 1217-1220 | 350aa0e4 | 2026-12-31; lua-1.6's own kernel in the same session: 1194-1200, so 1.8% more |

**Several synth cores in a kernel** (Pi 4, 26 December 2026, all five in it: 4.8 MB, 5.97 with its static data of the 6.29 there may be):

| | |
|---|---|
| 32 TGs of 8 notes, the DX7, the pad, the SID and the sampler in turn | the longest chunk 1,124 µs of 2,666, none late |
| a TG given another synth, the first time | 0.3 to 1.3 ms of the main loop; the pad's first of all took 11 ms more for the kernel's own wave, which is made as Lua starts now |
| a voice loaded, on average and at most (16 voices, three times) | the pad 0.4 ms and 0.6, the SID 0.5 and 0.7, the sampler 1.1 and 3.9; the DX7 0.02 and 0.06 |
| every note of 32 TGs of the pad, the SID and the sampler at once: far too many | the CPU guard brings it to 9 a TG, and no chunk is late after that |
| and back to one that it has played | 0.04 to 0.5 ms, its voice loaded again |
| the memory of each synth that a TG has played | the pad 176 KB, the SID 196, the sampler 128, the square 36 |

**What moves each note** ([`notemod.h`](../src/audio/notemod.h); Pi 4, 26 December 2026), 256 notes of the pad, ns a note a block of 64 frames:

| | |
|---|---|
| before, with the pad's own three envelopes and LFO | 5,000-5,030 |
| the host's, no route | 5,110-5,120 |
| 1, 2, 4, 8 routes (the eight with every kind of source) | 5,200, 5,220-5,250, 5,250, 5,270-5,290 |

So eight routes cost 3% of a pad's note. The SID's and the sampler's notes (before both were made quicker) cost what they did, within what one run differs from the next (7%): 8,200-8,500 and 2,400-2,700, and four routes 100 to 250 more. The DX7 has none of it.

**The pad's DX7 envelopes** ([`dx7notes.h`](../src/audio/dx7notes.h); Pi 4, 29 December 2026, both kernels in one session), the longest chunk of 32 TGs, everything else off:

| | before (f5081168) | with them |
|---|---|---|
| 8 notes a TG | 1,171 µs | 1,189 |
| 16 notes a TG | 2,126 | 2,173 |

2% of a pad. The DX7's own sound is the same to the bit (`synthbench`: 350aa0e4, 1,213 to 1,218 ns), as it is in machine code but for where its tables lie.

**A trap:** `synthbench`'s hash was right and a note cost 1,833 ns, as [`fm_core.h`](../src/cores/dexed/synth_dexed/fm_core.h) takes the quick path only if it finds `fm_fast.h`, and a folder had gone
from the include path. The core refuses to build so now. A hash says nothing of the time.

## How much fits

The longest chunk as a share of its time, every effect on, all notes sounding:

| TGs × notes, 48 kHz | Worst chunk | Before the quick path, the same night |
|---|---|---|
| 16 × 32 | 21% | 27% |
| 32 × 32 | 47% | 61% |
| 64 × 24 (the default for 64) | 67% | 85% |
| 64 × 32 | 81% | 94-100% |

| Tight presets | Worst chunk | Before |
|---|---|---|
| 16 × 32 at 192 kHz | 82% | 104% |
| 32 × 32 at 96 kHz | 79% | 104% |
| 64 × 32 at 48 kHz, chunk 256 | 81% | 94-100% |

| Oversampled presets ([`oversampling.md`](oversampling.md)), 48 kHz out | Worst chunk |
|---|---|
| 32 × 32 at 2x | 67% |
| 16 × 32 at 4x | 57% |
| 8 × 32 at 8x | 51% |
| the same, every TG at +40 dB of overdrive and through the `classic` filter | 70% |
| 8 × 16 at 16x | 54% |

The worst chunk is the one in which every key of every TG goes down at once: with the notes
held, 32 × 32 takes 31% (43% before). At 192 kHz two single chunks are over whatever plays:
the effects switched on (1.9 ms) and the reverb's type changed (1.1 ms), of 0.67. (That was Dattorro's 2 MB cleared
at once. Since 27 December they are cleared 128 KB a chunk: not timed again yet.)

- **Oversampling** costs less than its factor: a note takes 1220 ns a block at 1x, 2333 at 2x,
  4345 at 4x, 8492 at 8x (`synthbench`, `SYNTHBENCH_OVER`), and the effects and the mix stay
  at 48 kHz: 32 TGs of 32 at 2x take 67% where the same at `sample_rate = 96000` take 79%. A
  TG's own part (the filter, the overdrive, the volume) does cost the factor. At 1x: no
  slower, side by side in one kernel (the 1220 against the quick path's 1197 is where the code
  landed).
- **Smaller chunks:** 64 frames (`sound.chunk_size = 128`) cost 3-10% more a frame than 128.
  Safe to 32 TGs of 24 (40%); 64 of 24 takes 94%.
- **Used features** (16 × 32 at 48 kHz, every voice; a plain voice was 28% then, 21% now;
  these play as they did): a script's algorithm
  28%, a loop through three operators 45%, two such loops 58%, morphs on every operator 83%
  at the peak against 61% for one table. Each wave: [`waves.md`](waves.md#8-performance-budgets-and-measurements) §8.
- **Long morphs** (25 December 2026, 16 × 32 at 48 kHz, every operator on one, its amount moving all the time):
  `pdsaw`'s eight tables 56% at the peak, `czsaw`'s two 53%. With none in use a note costs what it did: 1208-1211 ns
  against 1207-1211, the hash unchanged. Choosing one holds up the main loop 3-4 ms the first time (its
  harmonics are worked out), then about 1 ms.
- **Filters** (ns a sample for a TG): off 9, `classic` 136, `svf` 56, `ladder` 85.
- **The overdrive:** 46 ns a sample for a TG, whatever the drive; one test a chunk when off.
  Every TG at +30 dB, the worst chunk: 16 × 32, 27% (25% without); 64 × 24, 78% (74%). It is
  about 50 instructions a sample and takes 70 cycles, so it waits more than it works: the
  level's follower, sample by sample, inside the curve's loop is the likely place.
- **The filter and the compressor in every synth** ([`tgtone.h`](../src/audio/tgtone.h); [`chunkbench.lua`](../tests/hw/chunkbench.lua), 29 December 2026, Pi 4, 32 TGs, 48 kHz, main and this in one session): the
  longest chunk, µs of 2666. "On": the overdrive, a filter and the compressor of every TG at once. Off, it is main's time, and the DX7's note is as it was (1200-1202 ns, main 1214-1219; the same hash).

  | Notes of each TG | main | off | on, `classic` | `svf` | `ladder` |
  |---|---|---|---|---|---|
  | the pad, 8 (stereo) | 1179-1185 | 1184-1188 | 1770 | 1473 | 1537 |
  | the pad, 16 | 2148-2151 | 2147 | 2741, five late | 2428 | 2490 |
  | the SID, 4 (mono) | 962-974 | 960 | 1260 | 1163 | 1196 |
  | the SID, 8 | 1815-1823 | 1798 | 2118 | 2014 | 2052 |
  | the sampler, 4 (stereo) | | 497 | 1082 | 787 | 841 |
  | the sampler, 8 | 808 | 792 | 1376 | 1079 | 1137 |
  | the sampler, 16 | 1399 | 1394 | 1985 | 1677 | 1737 |

  So all three on for a stereo TG cost what 5 notes of the pad do (`classic`), or 2.5 to 3 (the others); for a mono one half. By these, on 32 TGs there is time for about 650 notes of the pad with all of it off and 490, 575
  and 560 with it on; of the SID 390, and 340, 355 and 350; of the sampler all its 1,024, and 800, 930 and 905. That is to the last µs: leave a fifth.
- **Switching the delay on** clears its line, 0.3 ms in one chunk.

## Latency, boot and memory

- **Notes through Lua:** 23-62 µs on average and about 1 ms at most; 108,418 serial messages
  in 131 s with none lost. (`run cmd/latency.cmd` on the console.)
- **The longest that the main loop did not look at the queue** ([`tests/hw/notelag.lua`](../tests/hw/notelag.lua), 27 December 2026, a Pi 4 with 32 TGs,
  the HDMI screen on; ms; before: the kernel of 27830ce9; both in one session, 5 to 12 s a row). A note that came at the worst moment waits so long. The table of 25 December below
  has what the notes themselves met, one every 10 ms, and so missed most of it.

  | | Before | After | Of the pass, now |
  |---|---|---|---|
  | nothing else; a voice loaded; a value turned in the menu; a setting changed; FTP both ways | 1.2-2.5 | 1.2-1.9 | |
  | 80 KB of garbage made every 2 ms by a script | 93.6 | 2.6 | |
  | the library read (1,304 banks in a zip) | 101.8 | 8.1 | one bank of it |
  | voices of the library played | 88.8 | 5.6 | one read from the zip |
  | every value of 32 TGs watched over MIDI | 62.2 | 3.1 | |
  | 500 timed tasks made at once | 33.3 | 3.6 | making them |
  | 32 OSC messages at once | 16.8 | 4.7 | the messages |
  | the description asked for over MIDI | 11.9 | 4.3 | |
  | the HDMI help page opened and closed | 54.7 | 21.8, 47.7 later: no gain | the dashboard laid out again: 10 ms, and LuaJIT compiling it, in a long run most of it |
  | a performance loaded (60 KB) | 10.0 | 5.4 | its file run |
  | performances turned through, each a step to undo | 9.6 | 10.3 | a file opened |
  | a script of 25 KB loaded | 12.5 | 13.3 | compiled at once |

- **What it was, but for the card: LuaJIT's garbage collector.** It works as memory is asked for: a step for each KB, once there is twice what the last cycle left. A step of the sweep looks at 200
  objects, 0.14 ms if they are garbage. So a pass that made 100 KB freed 2.4 to 6 MB that others had left: 20 to 35 ms, for any code, some times a minute while much was done. With 24 MB in use
  (the library read), a whole collection was forced besides (`CLuaEngine::CollectAll`): 90 ms. Now each pass of the main loop does a little, 0.1 ms while a cycle lasts and at most about 1 ms
  ([`collector.lua`](../src/lua/collector.lua)). A cycle takes 14 us for each KB in use, 60 ms in all, and begins once memory has grown by a quarter; at rest nothing is done. An idle note's way is as it was: 54 to 78 us on average
  in five runs, 59 and 66 before.
- **Files written by a job** (the evening of the same day, five runs of each by turns on one kernel, before: its Lua as it was; the longest that the queue was not looked at, ms):

  | | Before | After | The job, before and after |
  |---|---|---|---|
  | a performance exported | 14.5 to 47.1 | 4.2 to 5.4 | 0.32 s, 0.31 |
  | a performance saved | 10.8 to 32.8 | 1.3 to 2.4 | 0.23 s, 0.21 (once 0.43) |
  | a checkpoint saved | 7.9 to 14.8 | 2.5 to 4.1 | 0.08 s |
  | MIDI learn | 10.4 to 13.8 | 1.5 to 2.9 | 0.03 s |

  Every write waited for the card, 2 to 15 ms, and the card pauses by itself: six times for 100 to 419 ms in two of eight runs earlier that day (the recorder's writes have met 2.7 s), and note ons that
  waited over `lua.late_note`, 100 ms, were skipped. Now a task does it, and the job yields ([`files.lua`](../src/lua/files.lua), [`filework.h`](../src/support/filework.h)). In one of the new runs the exports took 1.9 s
  each on average, not 0.3: the card paused for seconds, and no note waited over 3.4 ms.
- **LuaJIT's compiler** takes 0.1 to 0.3 ms a trace, now and then 2 to 5; at 1,000 traces it throws all away and begins again, 8 times in these five minutes. `maxtrace=4000` was tried: once, but
  5 MB more in use and no worst time better. Left as it is.
- **How long a note waits while something else is done** (the same script, 25 December 2026, a Pi 4 with 32 TGs, a
  note on or off every 10 ms, µs; the audio was never late):

  | | DX7: mean | 99% under | the most | sampler: mean | 99% under | the most |
  |---|---|---|---|---|---|---|
  | nothing else | 45 | 100 | 203 | 82 | 1,000 | 1,254 |
  | a voice loaded every 20 ms | 45 | 100 | 93 | 74 | 1,000 | 1,101 |
  | a voice on all 32 TGs, 4 times a second | 44 | 100 | 95 | 150 | 1,000 | 22,183 (one note) |
  | a performance loaded | 99 | 2,000 | 5,924 | 236 | 5,000 | 25,351 |
  | a performance written to the card | 433 | 10,000 | 13,651 | 438 | 10,000 | 15,380 |
  | the description asked for over MIDI | 68 | 250 | 1,715 | 80 | 1,000 | 4,047 |
  | the performance asked for over MIDI | 171 | 5,000 | 11,831 | 144 | 2,000 | 8,540 |
  | every value of 32 TGs watched | 149 | 500 | 16,622 | 123 | 1,000 | 13,443 |
  | 17 MB of soundfont read | | | | 739 | 5,000 | 5,588 |

  The texts asked for over MIDI, and an exported performance, are made 2 ms a pass ([`scripts.lua`](../src/lua/scripts.lua), `make_on`). At once they took
  10 ms (the description; a note waited up to 44) and 50 to 100 ms (the performance): at 100 ms a note on is skipped (`lua.late_note`).
- **The DX7's voice as data, kept by Lua** ([`core-design.md`](core-design.md#what-each-core-showed); 25 December 2026, a Pi 4, the build before in brackets), a call: a parameter set 2 us (1.4), read 0.7 (0.5), a voice of a bank
  7.5 (3.4), `voice_update` with 4 bytes changed 5 (1.5), a performance's text 23 ms (23). From power to the start-up performance ready 0.89 s (0.86); Lua's memory 3.5 MB (3.2). (The last two are of all
  that the branch had.) To check a description of 214 parameters takes 0.4 ms on a PC, with LuaJIT's compiler off.
- **The synth asked over MIDI:** [`remote.md`](remote.md#what-it-takes).
- **Boot:** below.
- **Lua's memory** is steady at 2-4 MB over a night. Each of a full card's 376 performances
  loads in 120 ms or less.

- **Soft layers** ([`layers.lua`](../src/lua/layers.lua)): on a Pi 4 a note on that 32 TGs play takes Lua about 20 us with both fades or
  none, and 256 notes at a gain of 0.5 make the longest chunk 435 us, not 418 (4%). A TG's fade set: 27 us.

## The boot

On a Pi 4 (24 December 2026), from the reset to the start-up performance playing: **5.04 s**.

| | To the Pi's clock | On it (`boot`) | In all |
|---|---|---|---|
| Circle's firmware (30 April 2025), the kernel as at lua-1.5 plus the bug hunt | 5.68 s | 1.05 s | 6.7 s |
| the same, the kernel's boot made quicker | 5.68 s | 0.86 s | 6.55 s |
| the firmware of 11 December 2026, that kernel | 4.24 s | 0.87 s | 5.11 s |
| and the last steps (the collector, the card's start) | 4.19 s | 0.85 s | **5.04 s** |

Medians of 6 or 8 warm reboots, each within 60 ms of the others ([`tests/hw/boottime.py`](../tests/hw/boottime.py)), but
the first row's, a sum. The second and third rows are with the development card's settings,
the others with the release's settings and performance.

- **The wiring looked at** ([`design.md`](design.md#bad-wiring), Bad wiring), measured on the Pi 4, 26 December 2026: `pinguard`, at every boot, nothing that can
  be seen (the same within the 10 ms that boots differ by, on or off); `pinsafe`, with the demo only, 0.20 s (0.14 s of it the survey, before the first sound).
- **lua-1.7** (cba39fe4, 31 December 2026, a warm reboot, the development card: 32 TGs, the HDMI screen): the start-up performance applied at 0.96 s on `boot`'s clock,
  three times within 2 ms; with `debug.demo` on, which looks at the wiring too, 1.16 s. The largest steps: Lua's modules 0.08 s, 32 TGs applied 0.10 s.
- **The Pi cannot see its first 4 s:** its clock starts after the boot ROM and the EEPROM's
  bootloader. The console's `boot` counts from there; [`boottime.py`](../tests/hw/boottime.py) times the rest from a PC.
- **Every boot time given up to lua-1.5** (0.80 s for lua-1.5, 4.4 s to 0.79 s in December 2026)
  **is the Pi's clock only,** not the true boot: with that firmware, add about 5.7 s.
- **The firmware:** `start4cd.elf` (what `gpu_mem=16` loads) of 11 December 2026 saves 1.43 s,
  measured in normal boots and in trial ones. Raspberry Pi's log names a 100 ms wait at each
  start of the card taken out, quicker card reads, and the cameras and the Wi-Fi reset done in
  the background. [`tools/stage-card.sh`](../tools/stage-card.sh) puts it on the card for the Pi 4 family only; the other
  models keep Circle's.
- **The EEPROM's bootloader** is most of what is left. .233's is of 11 January 2023; a newer one
  has not been tried. Nothing in `config.txt` shortens the boot (tried: `boot_delay`,
  `initial_turbo`, no HDMI lines; an empty `device_tree=` does not boot).
- **On the Pi's clock:** the kernel starts at 0.57 s, the card is ready at 0.61, the settings
  at 0.66, the first audio buffer plays at 0.71, Lua's `main` runs at 0.76 and the start-up
  performance plays at 0.85. USB is up at 2.7 s and Wi-Fi at 11 s.
- **The performance is applied whole** before the main loop starts, with no fade, and only to
  the TGs that play. What it need not wait for comes after it: the banks' list, the learnt
  CCs, the dashboard, uploads cut short, the recorder.
- **A splash** (`screen.splash`, off by default since lua-1.6) adds 1.5 s with a monitor.
- **Lua's collector** hardly runs until the start is over (`StartPause`): 5 ms of the modules' load.
- **The card is slow to read,** 0.23 ms a 512-byte sector, and every name is looked for from the
  root. [`support/diskio.cpp`](../src/support/diskio.cpp) keeps 1024 sectors (90 ms less), and
  reads eight at a time where they are read in order; Lua lists `SD:/lua/` once and
  does not look for modules that are not there (0.1 s less).
- **Circle waited:** 0.27 s for a delay loop's calibration (`NO_CALIBRATE_DELAY`), and 0.5 s
  at a time for the card to start ([`circle-emmc-poll.diff`](../src/patches/circle-emmc-poll.diff): every 1 ms).
- **Lua's modules** are bytecode: parsing them took 73-98 ms more.
- **Voice banks** are listed at boot and read at their first use (8 ms each at first, 1.3 in a run of them).
  1,304 of them, in 117 folders: listed in 0.15 s.
- **The library** ([`library.lua`](../src/lua/library.lua)) is no part of the boot. 1,304 banks in a zip (41,664 voices): read in 2.0 s when
  first opened, notes meanwhile 1.5 ms late on average and 7 ms at most ([`notelag.lua`](../tests/hw/notelag.lua)); a search of three words
  6 ms, of the letters most names have up to 13; a voice from it 1.4 ms; about 5 MB of Lua's memory.
- **USB and Wi-Fi** start after the start-up performance plays: 1.2 s and 1.1 s of work.
- **The start-up performance** takes 0.05 s (the release's), read, checked and applied.

## The card in RAM

`boot.sdram` on a Pi 4 with 32 TGs, 27 December 2026, a card with 12 MB to load (860 files, a library of 41,664 voices among them):

- **It was loaded before Wi-Fi was up,** 10.7 s after the start. Whether notes are late while it loads was not measured: it was over before a note could be sent.
- **Notes with it on** ([`notelag.lua`](../tests/hw/notelag.lua), a note every 10 ms): 17 ms late at most as performances are written or sent over MIDI, 14 ms as the library is read; no chunk of audio late.
- **A sync:** 1 MB in 0.43 s over FTP, 3 KB in 0.3 s from the console.
- **The same files:** all 850 read over FTP from RAM were the card's, byte for byte. What was synced was there after a restart, on the card and in RAM; what was not was gone.

## The loops over samples (25 December 2026)

[`src/audio/dsp`](../src/audio/dsp/) has the loops that the mixer, the effects, the output and the TGs' compressors share: plain C++
([`portable.h`](../src/audio/dsp/portable.h)), and by hand for a 64-bit Pi ([`neon.h`](../src/audio/dsp/neon.h)). They took the place of ARM's CMSIS-DSP, of which a dozen
functions were used and 1.0 MB was in the kernel (0.9 MB of it tables). The kernel for a Pi 4 went from 4.90 to 3.87 MB.

Cycles on a Pi 4 (1.5 GHz) for 128 samples, the best of 12; "32 TGs": a buffer of another TG's each time, from the
second cache:

| Loop | CMSIS (or ours before) | 32 TGs | By hand | 32 TGs | Plain |
|---|---|---|---|---|---|
| mixing in, a steady gain | 205 | 238 | **109** | **151** | 134 |
| mixing in, a moving gain | 361 | 395 | **183** | **230** | 355 |
| the volume's ramp | 451 | | **170** | | |
| left and right interleaved | 287 | 364 | **205** | **312** | 541 |
| to 24 bits | 162 | 254 | 157 | **196** | 505 |
| add; scale | 107; 97 | 155; 123 | 109; 100 | 144; 125 | 130; 122 |
| fill | 80 | | 75 | | |
| the compressor's filter | 1881 | | 1736 | | |
| a pan's two gains (once a move) | 65 | | 51 | | |

- **Memory is the limit:** a vector is a load or two and a store, a cycle each. So one pass in place of two is the gain, not
  more arithmetic at once, and `add` and `scale` were as fast as they can be.
- **The whole chunk** with 32 TGs, 4 notes each, all sending to the reverb and the delay: 238.6 us, then 233.5 with every bit the
  same, then 231 fused; with every pan moving 248.6, 239.1, 235.5. (The mean of the longest chunk of each 20 ms.)

**The sound is the same** but for two things, each looked at by itself (the mixer, effects, compressors and output on ARM, 400
chunks, everything moving; the loops with neither gave the same bits):

- **One rounding, not two,** where a product goes into the mix (a fused multiply-add): at most 6e-8 of full scale, 144 dB below
  the sound. It saves a fifth of the loop. The compressor and the EQ, whose own arithmetic
  rounds much more coarsely, then differ by up to 70 and 90 dB below it, as they do for any change of a last bit.
- **The pan's sine** is the C library's. CMSIS's was a line between 512 points a turn, up to 0.00002 off, and slower.

A Pi 3 and 5 build it, and have not been timed: there is none here.

## Effects that can be moved (27 December 2026)

On a PC (x86, g++ -O3), us for a chunk of 128 frames, before and after. **None of it is timed on a Pi yet.**

| | before | after |
|---|---|---|
| the EQ, five bands (a state variable filter in place of the biquads, both channels in one loop) | 4.8 | 2.5 |
| the plate at 48 kHz | 10.8 | the same |
| the plate at 96, 192 kHz (it runs at 48) | 10.8 | 7.4, 5.7 |
| Dattorro; the one chunk in which its size moves | 8.0 | 8.0; 19 |
| the chorus, the compressor | 1.8, 2.8 | the same |
| 32 TGs' own part of a chunk, without their notes (`BeginChunk`, `FinishTGs`) | 9.6 | 10.1 |
| 16 notes of the sampler with its filter, 50 ms | 630 | 640 |

A filter waits for its own last sample, so two channels side by side cost little more than one.

## What made it fast

synthbench went from 2717 ns to about 1865 (at 57a51c8), then to 1197 with the quick path,
with every hash the same.

- **Newlib at `-O2`** ([`stdlib-newlib-O2.diff`](../src/patches/stdlib-newlib-O2.diff)): an `expf` was about 100 ns at `-O0`.
- **The cache matters more than instructions.** With many TGs a note's state leaves the
  cache between blocks, and its first touch took 800 ns of its 2000. So the state read each
  block sits together, on whole lines, with the cold fields apart; a note renders a chunk's
  two blocks one after the other; and the next group's notes are fetched ahead.
- **Four at a time:** the notes' operators, the feedback chains, and each core's TGs'
  compressors, whose steps each wait on the sample before.
- **TGs taken one at a time** by whichever core is free (`CSynthEngine::RenderShare`), not in
  fixed thirds.
- **Work only on a change:** a note sets its waves, amounts and frequencies again only when
  they have changed; what a block's modulation is for every note is worked out once.
- **The quick path** (below).

## The waves, the loops and the filters (30 December 2026)

What the quick path left: the waves ([`waves.md`](waves.md#8-performance-budgets-and-measurements) has their table), scripts' algorithms and their
loops, and the TG filters. The samples are the same to the bit. Pi 4, before and after in one kernel, by turns:

| Cycles a note a block of 64, 16 notes | Before | After |
|---|---|---|
| a script's algorithm without a loop | 2840 | 2860 |
| a loop of three operators; two of them | 3870, 4820 | 3500, 4070 |
| a loop of three on W4; on a table | 7030, 7140 | 4280, 3730 |
| a loop with inputs | 5090 | 3650 |
| a loop of three, oversampled 2x | 10870 | 7560 |
| mki, opl | 7770, 8510 | the same |

| Cycles a block of 64 | Before | After | Two sides: before | After |
|---|---|---|---|---|
| the classic filter | 12760 | 11620 | 25670 | 14940 |
| the SVF, no drive | 4930 | 3090 | 5310 | 3820 |
| the ladder, no drive | 7920 | 5320 | 9170 | 7110 |
| the SVF, the ladder, driven | 4940, 7900 | the same | 5330, 9180 | 5450, 9630 |

- **16 samples side by side in the waves' kernels,** by steps: the A72's queues hold about 8 operations of floating point, so it does not find
  the next vector's work by itself. An unrolled loop alone gained nothing.
- **Four notes' loops side by side,** each sample's state in registers. A multiplication of 32 bits by 32 (`mul_wide`) is asked for by name: GCC
  made some of 64 by 64, which hold up the next. The last sample is held, not read back from the output (5 cycles more to wait).
- **The filters wait for their own last sample.** The classic's `atanf` is in line, for two sides at once (`arctan.h`). With no drive the SVF's
  square root is of a square, so it is left out; the ladder's then waits for no sample.
- **GCC fuses products and sums as it likes** (`a * b + c`, and `vaddq` of a `vmulq`), otherwise in the code for two sides than in that for one,
  and otherwise once a term is a constant. `vmlaq_f32` keeps two roundings. The kernel's `atanf` has no fused sums and the toolchain's own has:
  compare with circle-stdlib's `libm.a`. 620 hashes missed both; thousands of random settings (`test filters`) did not.

**The pad** went the same way a day later: two notes side by side, and more ([`engines.md`](engines.md#pads-srccorespad)).

**The sine's own path** is all but as fast as it was: `synthbench` 1211-1217 ns, main 1205-1213 (the means 0.5% apart), twice each by turns on one Pi, both 350aa0e4. That took work: at first it was
1223-1238 with not one instruction more. The loops (55 KB) and `Dx7Note::plan` (3 KB) are more than the 48 KB of the first instruction cache, so where the linker
puts them decides which of them take each other's place. Main itself, only moved, takes 1207-1221. They have fixed places now
(`plan` at a 16 KB boundary, the 1x loops 4 KB past one). And the slow notes' buffers left `getSamples`' stack (`Dexed::playSlow`): about 6 ns. Compare a change with main moved
the same way, before you look for the fault in it. And `deploy.py try` installs what it tried: after a reboot the Pi has your kernel, not main's.

**Tried and dropped:** the phases and gains of a loop worked out before it (slower: more loads); a loop of generic operators with a `switch` for
each (all sines 15% slower: they, and tables, have a loop of their own).

**To measure:** `~/build/opt-ext/` (not in the repository), as `~/build/opt/` below: `run.sh`, `two.sh` (the filters), `pi.sh`.

## The quick path (24 December 2026)

The DX7's 32 algorithms on the msfa engine with every operator on the sine, which is nearly
every note, have a renderer of their own: [`fm_fast.h`](../src/cores/dexed/fm_fast.h), with its loops written as
assembly at build time by [`fm_fast_loops.py`](../src/cores/dexed/fm_fast_loops.py). A note with waves plays its sines with it too (30 December). Any other note (a script's algorithm,
mki, opl) plays as before (mki 1-4% quicker, the same output). A cycle is 0.67 ns at 1.5 GHz.

**What a Cortex-A72 does with a vector** (measured, cycles each when independent):

| Operation on 4 lanes | Each | Latency |
|---|---|---|
| Float add, multiply, fused multiply-add | 1 | 3, 4, 7 |
| Float to or from integer (`scvtf`, `fcvtzs`) | 2, but on one of the two pipes: another operation runs beside it | 3 |
| Integer add, logic, `cmtst` | about 0.7 | 3 |
| Shift, `ssra`, `bif` | 1 | 3-4 |
| Integer multiply | 2 | 4 |

So a sine is bound by its floating point, one operation a cycle, and the scalar units wait.
From that:

- **The feedback chains run inside the sines.** A chain waits on its last sample, 18 cycles
  each. Four of them, for the next four notes, are spread through the sines of these four:
  1-2 cycles a sample instead of 6.
- **A chain's step is 14 instructions, not 22:** the phase and the gain in one 64-bit
  register, moved on by one add, and a table word that holds the value and the slope so
  that one multiply-add interpolates exactly.
- **The sine's float is made from the phase's bits** (`bif`, `fsub`: 2 cycles), not converted
  (3).
- **Each step's 16 vectors are modulo scheduled,** a new one every 12-15 slots, with integer
  work beside each conversion. The slots were found by timing about 80 random patterns for
  each of the 16 kinds of step on the Pi: 5-10% better than stage by stage.
- **The constants stay in registers** from step to step, and the steps are read from a shape
  (which operators sound, from where to where) that most notes of a voice share.

| Cycles a note a block, 16 notes | Before | After |
|---|---|---|
| All | 2830 | 1820 |
| of which the sines (4-5 a note), with the chains inside them | not measured apart | 1430 |
| of which preparing the note | not measured apart | 290 |
| A key down | 1770 | 950 |

What is left is close to what the core can do with these operations in this order. The
polynomial's products and sums are each rounded, so fused multiply-adds, which would save
3 cycles of 15-19, would change the samples.

**To measure a change to it:** `~/build/opt/` (not in the repository). `run.sh DIR` builds an
engine with the Pi's flags and compares 313 hashes in QEMU, in 25 s. `pi.sh ARGS DIR...` puts
up to four engines in one trial kernel and times them with the cycle counter in a minute,
and leaves the card's kernel alone. `tune6.py` searches the schedules. The same engine at
another address differs by up to 2% (which cache lines clash), so compare within a boot.

**Tried and dropped:** the feedback chain without its stack traffic (88 to 75 instructions, no
faster: it waits on each sample); fetching the next TG ahead (3-5% slower); the sine's x from
a bit select (the compiler adds moves); flush-to-zero on the audio cores (it changes the
output, and nothing measured says it helps). For the quick path: a loop of 4 or 8 vectors
instead of all 16 (3% slower), fetching the next notes into the L1 cache (no faster), an
envelope step of one branch (attacks and timed holds are too common).

**Traps:** A loop's code at 64-byte steps: the branches between the quick path's steps were
guessed wrong twice as often as at 32. A member added in the middle of `Dexed` moves those
after it and slows everything (0.45% once), so new state goes last. A buffer on `getSamples`'
stack cost 0.5%. One more argument to a kernel cost 0.2%.
