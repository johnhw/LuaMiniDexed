# Performance

What the synth costs on a Pi 4, the rule new features keep to, and what was learnt making it
fast. The HDMI screen's costs are in `hdmi.md`, recording's in `recording.md`.

## The rule (the user's, 22 December 2026)

- **The DX7's 32 algorithms run as fast as at lua-1.4.1 and lua-1.5.** A feature a TG does
  not use should cost it nothing; 5% is the limit.
- **The tight presets still fit** at the same polyphony: 16 TGs of 32 notes at 192 kHz, 32 of
  32 at 96 kHz, 64 of 32 at 48 kHz. (Since 24 December each has about a fifth to spare.)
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
| the quick path (no release) | 1196-1198 | 350aa0e4 | 2026-12-24 |
| the bug hunt's fixes (no release) | 1197-1199 | 350aa0e4 | 2026-12-24; the boot as before, 1.04 s |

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

| Oversampled presets (`oversampling.md`), 48 kHz out | Worst chunk |
|---|---|
| 32 × 32 at 2x | 67% |
| 16 × 32 at 4x | 57% |
| 8 × 32 at 8x | 51% |
| the same, every TG at +40 dB of overdrive and through the `classic` filter | 70% |
| 8 × 16 at 16x | 54% |

The worst chunk is the one in which every key of every TG goes down at once: with the notes
held, 32 × 32 takes 31% (43% before). At 192 kHz two single chunks are over whatever plays:
the effects switched on (1.9 ms) and the reverb's type changed (1.1 ms), of 0.67.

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
  at the peak against 61% for one table. Each wave: `waves.md` §8.
- **Filters** (ns a sample for a TG): off 9, `classic` 136, `svf` 56, `ladder` 85.
- **The overdrive:** 46 ns a sample for a TG, whatever the drive; one test a chunk when off.
  Every TG at +30 dB, the worst chunk: 16 × 32, 27% (25% without); 64 × 24, 78% (74%). It is
  about 50 instructions a sample and takes 70 cycles, so it waits more than it works: the
  level's follower, sample by sample, inside the curve's loop is the likely place.
- **Switching the delay on** clears its line, 0.3 ms in one chunk.

## Latency, boot and memory

- **Notes through Lua:** 23-62 µs on average and about 1 ms at most; 108,418 serial messages
  in 131 s with none lost. (`run cmd/latency.cmd` on the console.)
- **Main-loop steps** of 10-25 ms remain: a sector written, a performance parsed, a bank
  listed, a voice bank's first read. Notes wait for them; not heard as a problem.
- **Boot:** below.
- **Lua's memory** is steady at 2-4 MB over a night. Each of a full card's 376 performances
  loads in 120 ms or less.

## The boot

By the console's `boot`, from the system timer. On a Pi 4 (24 December 2026, the development
card, HDMI and I2S): the kernel starts at 0.57 s, the first audio buffer is at 0.70 s, the
start-up performance plays at **1.04 s**, USB is up at 2.7 s and Wi-Fi at 11 s. A release card
has been 0.07 s quicker. In December 2026 it went from 4.4 s to 0.79 s, then back up with what
was added since (the HDMI screen, the dashboard, First Light).

- **Before the kernel** the Pi takes 5.6 s from a restart, most of it before the timer starts:
  its boot ROM, EEPROM bootloader and firmware. Nothing in `config.txt` shortens it (tried:
  `boot_delay`, `initial_turbo`, no HDMI lines; an empty `device_tree=` does not boot).
- **The card is slow to read,** 0.23 ms a 512-byte sector, and every name is looked for from the
  root. `circle-fatfs-cache.diff` keeps 1024 sectors (90 ms less); Lua lists `SD:/lua/` once and
  does not look for modules that are not there (0.1 s less).
- **Circle waited:** 0.27 s for a delay loop's calibration (`NO_CALIBRATE_DELAY`), and 0.5 s
  at a time for the card to start (`circle-emmc-poll.diff`: every 10 ms).
- **Lua's modules** are bytecode: 4 ms for all, where parsing them took 73-98 ms.
- **Voice banks** are listed at boot and read at their first use (8 ms each).
- **USB and Wi-Fi** start after the start-up performance plays: 1.2 s and 1.1 s of work.
- **The start-up performance** takes 0.14 s: 32 card reads, 4.4 ms a TG parsed, 2.8 ms a TG applied.

## What made it fast

synthbench went from 2717 ns to about 1865 (at 57a51c8), then to 1197 with the quick path,
with every hash the same.

- **Newlib at `-O2`** (`stdlib-newlib-O2.diff`): an `expf` was about 100 ns at `-O0`.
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

## The quick path (24 December 2026)

The DX7's 32 algorithms on the msfa engine with every operator on the sine, which is nearly
every note, have a renderer of their own: `src/audio/fm_fast.h`, with its loops written as
assembly at build time by `fm_fast_loops.py`. Any other note (a wave, a script's algorithm,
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
