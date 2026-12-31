# Oversampling

> **Read it** before you change `engine.oversampling`, the filters that bring the rate down, or the quick path's loops at a high rate.
> **State:** built (24 December 2026; every other synth core, 28 December), measured; 1x against 2x and 4x is still to be judged by ear on a Pi, and what it costs the other cores there is not measured.
> **In short:** each TG's sound can be made at 2 to 32 times the audio rate, against FM's aliasing. Only the operators, the drive and the filter run fast: envelopes, LFO and pitch are 1x's exactly. Feedback stays one 48 kHz sample late, or voices would
> change. At 1x nothing changes, to the bit.

It is brought back down one TG at a time, before the compressors, the mix and the effects. The code is in `Dexed` ([`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`oversample`): `getSamplesOver`, `notesOver`)
and the quick path ([`fm_fast.h`](../src/cores/dexed/fm_fast.h)). Tests: [`tests/host/oversample`](../tests/host/oversample/), `test
quicknotes`.

## Every synth core has it

The DX7's engine does it itself, as below. The others have it from [`tgnotes.h`](../src/audio/tgnotes.h) (`RenderOver`), by the same procedure: the core makes its block at N times the rate,
its pitch, envelopes, LFOs and routes move once a block as at 1x, and the same filters bring it down ([`halfband.h`](../src/audio/halfband.h), `CDownsample`, which the DX7's engine uses too).
What a core has to know is in [`api.md`](../src/cores/api.md#oversampling). At the setting's default each sounds as it did, to the bit.

| Core | At | What is beside a high note's harmonics (key 100, to 18 kHz), dB, at 1, 2, 4 ... 32 times |
|---|---|---|
| `square` | 1 to 32 | -36, -59, -76, -93, -102, -103 |
| `retro` | 1 to 32 | -93, -98, -100, -101, -101, -101 (its steps are rounded at any rate: [`engines.md`](engines.md#retro-srccoresretro)) |
| `sampler` | 1 to 32 | -55, -69, -82, -92, -96, -96 (the built-in font's first preset) |
| `sid` | 2; 4 from 4 on | -42, -42, -54. At 48 kHz a sample is then five of the chip's cycles, and there have to be whole ones: at 8x its clock would be 17% out. At 96 kHz 2x is the most |
| `pad` | 2 to 32 | not measured: its harmonics are bands. Its tables are made for 2x, so more only moves the images of reading between their samples further up |

- **The sampler's 64 frames** between two steps of its own envelopes are TinySoundFont's, and at its rate: with N they come N times as often.
- **A preset with `oversampling`** (the release card's has 2) now costs a TG with the sampler or the square nearly twice what it did; the SID and the pad cost at 2x what they always did.
- **The stack:** the pad has 83 KB of buffers on it, of the 128 KB that a core has. Measured in the kernel (31 December 2026: 32 TGs of 32 notes of the
  factory voices, at 32x), the audio cores' stacks are used 85,216 bytes deep at the most, 45,856 left; it was 66,960 before the pad's notes went in pairs.

## What runs at which rate

| At the audio rate (48 kHz) | At N times it |
|---|---|
| Keys, the pitch, the LFO, portamento, the curves | The operators, their FM and feedback |
| The envelopes: a level each 64 frames, the gain a line between | The overdrive, the DC filter, the volume, the filter |
| The compressor, the delay, the mix, the effects | The way down |

- **A note is prepared once for each 64 frames,** as at 1x, then its operators play their
  64 x N samples in runs of 128. So the envelopes, the LFO and the pitches are 1x's exactly,
  and the preparing (a sixth of a note's time at 1x) is shared by N times the samples.
- **Each run's phase is worked out from the 1x frequency,** not summed at the high rate: a
  phase is 24 bits a cycle, and at 32x a low note's step would be up to 3 cents out.
- **What a block at 1x glides over 64 samples** (a morph's mix, a note's own gain) glides over
  all the block's runs, and the noise wave draws no more values a second than at 1x: else it
  would be quieter, most of it above 20 kHz.

## Feedback

The DX7's feedback operator hears the mean of its last two samples. How late that is shapes
the sound: at a high rate the obvious way, one *new* sample late, changes the harmonics of
every voice with much feedback. So it stays **one 48 kHz sample late**: N and 2N samples
(`FmLastOver`), in loops through several operators too.
Measured on one operator at feedback 4 to 7, 55 Hz to 3.5 kHz: every band's harmonics within
0.1 dB of 1x's nearly everywhere, and what is not harmonics 15 to 60 dB lower.

## The way down

Halvings, each an elliptic half-band filter as two chains of allpass sections (`CDownsample`;
the design and, to the bit, the output of Laurent de Soras's HIIR).

| Halving | Coefficients | What folds onto 0-20 kHz |
|---|---|---|
| 2x to 1x | 7 | -112 dB |
| 4x to 2x | 3 | -102 dB |
| 8x to 4x | 2 | -102 dB |
| 16x to 8x | 2 | -133 dB |
| 32x to 16x | 1 | -95 dB |

- **All together** (at 48 kHz): flat to 22 kHz, -0.06 dB at 23, -3 at 24, -19 at 25, -39 at
  26, -64 at 27, and -112 from 28. 24-28 kHz folds onto 20-24, which is given up.
- **Two sounds side by side** (`ProcessTwo`: left and right) take less time than one after the other. One alone takes
  the two-sided way only for the last halving: the short filters lose by it (4x to 1x of 64 frames: 3,116 cycles, 4,241 with
  every halving two-sided, 2,926 so; on a Pi 4).
- **Late** by 0.04 ms at 2x and 0.06 at 32x, and 0.07 more at 20 kHz (the last halving's phase).
- An FIR of the same strength is 39 multiplications for the last halving, against 7, and
  0.39 ms late. HIIR as a submodule would be a hundred files for forty lines.
- It costs a TG 24 cycles a 48 kHz sample at 2x and 100 at 8x: under 1% of a Pi 4 in all.

## The quick path

[`fm_fast_loops.py`](../src/cores/dexed/fm_fast_loops.py) writes the loops for each N (the feedback's distance is in them); those
without the feedback chains are shared. The runs are 128 samples long where 1x's are 64:

| A step of (samples), at 8x on a Pi 4 | Cycles a note for each 64 samples |
|---|---|
| 64 | 1725 |
| **128** | **1593** |
| 256 | 1666 (1761 with three TGs in turn): out of the 48 KB instruction cache |

At 1x it is 1824 to 1848. `renderPart` plays the same runs with the engine's own kernels, for every
other wave, algorithm and engine, and as the reference: the two give the same samples
(`test quicknotes`, each algorithm at each N; an operator's gain raised past full does not
fit a float exactly, and rounds apart). The kernels add 0.2 MB.

## What it does

The harness is [`tests/host/oversample`](../tests/host/oversample/) and `~/build/oversample` (not in the repository).

- A bright high note (G6, a 3:1 modulator at 88): what is not a harmonic is 22 dB below them
  at 1x, 82 at 2x, 85 at 4x and 87 at 8x.
- Against 32x, the 24 test voices' error to 18 kHz falls by 5-10 dB with each doubling.
- Pitch within 0.0001 cents of 1x, envelopes within 0.1 dB, the feedback's harmonics to
  11 kHz within 0.2 dB. (Levels are 0.011 dB up: at 48 kHz the DC filter takes that off.)
- The cost: [`performance.md`](performance.md).
