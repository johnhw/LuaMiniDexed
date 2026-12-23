# Performance

What the synth costs on a Pi 4, the rule new features keep to, and what was learnt making it
fast. The HDMI screen's costs are in `hdmi.md`, recording's in `recording.md`.

## The rule (the user's, 22 December 2026)

- **The DX7's 32 algorithms run as fast as at lua-1.4.1 and lua-1.5.** A feature a TG does
  not use should cost it nothing; 5% is the limit.
- **The tight presets still fit** at the same polyphony: 16 TGs of 32 notes at 192 kHz, 32 of
  32 at 96 kHz, 64 of 32 at 48 kHz.
- What cannot be kept that cheap goes behind a mode chosen once a block for a TG.

**Check it** with kernels from before and after, in the same session, as the Pi drifts by a
few ns from day to day.

## The tools

- **`tests/hw/synthbench.lua`:** the engine alone, 24 voices of 16 notes. It gives ns a note
  for each block of 64 frames, and a hash of the output. A change meant to leave the sound
  alone keeps every hash (the total is `350aa0e4`).
- **`tests/hw/load.sh TGS NOTES`:** everything on, against the time a chunk plays for (2666 µs
  at the default). The longest chunk varies by about 100 µs from run to run.
- `tests/hw/filterbench.lua`: the TG filters. `~/build/tgperf/`: scripts to build, load and
  compare kernels, and the profiling sources.

## The cost of a note, release by release

`synthbench`, the mean of three runs or more. Add a row at each release (`releasing.md`).

| Kernel | ns a note a block | Hash | Measured |
|---|---|---|---|
| lua-1.4.1 | 2236 (2226-2242) | 350aa0e4 | 2026-12-22, built from the tag |
| lua-1.5 | about 1861 | (350aa0e4) | not itself: its kernel does not come up as a trial boot. f1c484b, with the same Synth_Dexed patches, 1857-1864, 2026-12-22 |
| main c0369ac (no release) | 1867 (1862-1876) | 350aa0e4 | 2026-12-22, after the DX7II features and algorithms |
| main 57a51c8 (no release) | 1878-1890 | 350aa0e4 | 2026-12-23, after the code review (21cffd1 in turn: 1864-1868) |

## How much fits

The longest chunk as a share of its time, every effect on, all notes sounding:

| TGs × notes, 48 kHz | Worst chunk |
|---|---|
| 16 × 32 | 24% |
| 32 × 32 | 48% (54-55% on 2026-12-23) |
| 64 × 24 (the default for 64) | 72% |
| 64 × 32 | 90% |

| Tight presets | Worst chunk |
|---|---|
| 16 × 32 at 192 kHz | 95-99% |
| 32 × 32 at 96 kHz | 99-104%: at the edge |
| 64 × 32 at 48 kHz, chunk 256 | 86-103%: at the edge |

None of the three has room left, so a feature that costs a plain TG anything shows there
first.

- **Smaller chunks:** 64 frames (`sound.chunk_size = 128`) cost 3-10% more a frame than 128.
  Safe to 32 TGs of 24 (40%); 64 of 24 takes 94%.
- **Used features** (16 × 32 at 48 kHz, every voice; a plain voice 28%): a script's algorithm
  28%, a loop through three operators 45%, two such loops 58%, morphs on every operator 83%
  at the peak against 61% for one table. Each wave: `waves.md` §8.
- **Filters** (ns a sample for a TG): off 9, `classic` 136, `svf` 56, `ladder` 85.
- **Switching the delay on** clears its line, 0.3 ms in one chunk.

## Latency, boot and memory

- **Notes through Lua:** 23-62 µs on average and about 1 ms at most; 108,418 serial messages
  in 131 s with none lost. (`run cmd/latency.cmd` on the console.)
- **Main-loop steps** of 10-25 ms remain: a sector written, a performance parsed, a bank
  listed, a voice bank's first read. Notes wait for them; not heard as a problem.
- **Boot:** the start-up performance plays about 1.0 s after power on; the network is up at
  about 10 s.
- **Lua's memory** is steady at 2-4 MB over a night. Each of a full card's 376 performances
  loads in 120 ms or less.

## What made it fast

synthbench went from 2717 ns to about 1865 with every hash the same, and `load.sh 32 32`
from 84-86% to about 50%.

- **Newlib at `-O2`** (`stdlib-newlib-O2.diff`): an `expf` was about 100 ns at `-O0`.
- **The cache matters more than instructions.** With many TGs a note's state leaves the
  cache between blocks, and its first touch took 800 ns of its 2000. So the state read each
  block sits together, on whole lines, with the cold fields apart; a note renders a chunk's
  two blocks one after the other; and the next group's notes are fetched ahead.
- **Four at a time:** the notes' operators, the feedback chains, and each core's TGs'
  compressors, whose steps each wait on the sample before.
- **TGs taken one at a time** by whichever core is free (`CSynthEngine::RenderShare`), not in
  fixed thirds.
- **Work only on a change:** a note sets its waves and amounts again only when a count says so.

**Tried and dropped:** the feedback chain without its stack traffic (88 to 75 instructions, no
faster: it waits on each sample); fetching the next TG ahead (3-5% slower); the sine's x from
a bit select (the compiler adds moves); flush-to-zero on the audio cores (it changes the
output, and nothing measured says it helps).

**Traps:** a member added in the middle of `Dexed` moves those after it and slows
everything (0.45% once), so new state goes last. A buffer on `getSamples`' stack cost 0.5%.
One more argument to a kernel cost 0.2%.
