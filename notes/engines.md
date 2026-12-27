# Three engines: a SID, a sampler and pads

There are five synth cores ([`core-design.md`](core-design.md#what-each-core-showed) has what each showed): `dexed`; `square`, kept as the least that is a whole core and the test of the seam;
a SID with **reSID** ([`src/cores/sid`](../src/cores/sid/)); a sampler with **TinySoundFont** ([`src/cores/sampler`](../src/cores/sampler/)); and pads after **PADsynth** ([`src/cores/pad`](../src/cores/pad/)), our own code: the last section. The first two were read and timed on 25 December 2026. (The first timings were of a
trial with both engines in the DX7's kernel, the branch `engines-trial`: not the cores, and never to be merged.)

## The choice

| | Taken | Because | Not taken |
|---|---|---|---|
| Retro | **reSID** 0.16 (GPL 2 or later) | the 6581 and the 8580: the TG setting `chip` that the plan needs to try; several cycles at a time, so it is cheap | floooh/chips: only a 6581, a simple filter, every cycle stepped. cSID-light: a player of tunes, to be cut up. game-music-emu: plays files, and has no SID |
| Sampler | **TinySoundFont** (MIT) | one file; stereo, a filter, envelopes, LFOs; a set number of voices; TGs share the samples; presets are banks and programs | sfzq: takes no new note when its voices are used up, no filter, only WAV, and a bad number in its file would end the kernel. sfizz: 50,000 lines |

SFZ files can come later: TinySoundFont descends from a player of them, by sfzq's author, and has much the same table of regions. Lua would read the SFZ, and fill it.

## How their code is kept

As Synth_Dexed's is ([`upstream_patches.md`](upstream_patches.md)): each a submodule, pinned, never edited in place; each change of ours a diff in [`src/patches/`](../src/patches/), one a subject, applied by the
core's build, with its row in the table there and its own section (what, why, checked by). So a newer upstream can be taken in, and a fix offered back: fixes are kept
apart from what only suits us.

**reSID is pinned at 0.16, in its author's repository** (daglem/reSID, 03e31bc; its history has every version). Not 1.0, which has a model of the 6581's filter much
nearer the chip: on a PC a 6581 takes 4 times as long (10.1 us a block against 2.6), from 17 MB of tables that no Pi's cache holds. An 8580 takes a quarter longer.

## What they cost

On a Pi 4, one core, alone, at 48 kHz. A block of 64 frames lasts 1,333 µs.

| | a block | of a core |
|---|---|---|
| reSID, a whole chip (3 oscillators, filter), `SAMPLE_FAST` | 9-10 µs | 0.7% |
| reSID, `SAMPLE_INTERPOLATE` | 76 µs | 5.7% |
| a voice of a soundfont, floats | 1.5 µs | 0.11% |
| the same, 16-bit samples | 1.6-1.7 µs | 0.13% |
| (a note of the DX7) | 1.2 µs | 0.09% |

- **32 SIDs fit easily** in the fast mode: 8% of the three cores that render. In the other they would take 61%, effects not counted: tight. Neither is used: see below.
- **The samples stay 16-bit.** TinySoundFont makes floats of them, twice the memory; as they are, a voice costs 9% more. The sound differs by its rounding only (0.0001).
- With each voice at a place of its own in 128 MB, where no cache helps, it is 4% more. A stereo piano takes two voices a note.

## The SID as built

On a Pi 4 ([`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua)), all it does counted. A chunk is 128 frames, 2,666 us.

| | |
|---|---|
| a note (a whole chip: three oscillators, filter), a block | 7.0-9.0 us, 0.55% of a core |
| with sync | 16.6 us |
| 32 TGs of 8 notes | 1,767 us |
| 32 TGs of 16 notes | 3,500 us: too many. The CPU guard brings it to 12 a TG after 6 late chunks |

So about 380 notes fit, at 6 times a DX7 note. That is a quarter less than the trial's 9-10 us a chip, with the aliasing 25 dB lower and the cutoff right
([`upstream_patches.md`](upstream_patches.md)). Not done: a voice whose envelope does not move in a block still counts it sample by sample, and an oscillator that is off is still worked out.

## The sampler as built

On a Pi 4, with [`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua). A chunk is 128 frames, 2,666 us.

| | |
|---|---|
| a voice (one layer of a note), a block | 1.9-2.1 us, 0.15% of a core |
| a note of two layers: a stereo pair, a piano and its tines | 4.3-4.7 us |
| 32 TGs of 16 notes, of two real fonts | 1,036 us |
| 32 TGs of 32 notes, of one and two layers | 2,440 us, none late |

So a TG has 32 notes and 64 voices, and about 1,400 voices fit in all. A voice costs a fifth more than in the trial, for the cubic interpolation and the gains that ramp
([`upstream_patches.md`](upstream_patches.md)).

**Loading:** 17 MB in 3.5 s (5 MB a second), the notes going on, no chunk late. It takes a step in each pass of the main loop, which the notes wait for. So the steps are small:

| Bytes a pass | The whole | The longest pass |
|---|---|---|
| 65,536 | 3.48 s | 15 ms |
| 32,768 | 3.50 s | 9 ms |
| **16,384** | 3.54 s | 9 ms |
| 8,192 | 3.60 s | 9 ms |

The 9 ms are the file's opening, once. The first version took 31: the tables are at a file's end, and FatFs goes there cluster by cluster. That is done in steps too now, of 4 MB.

**The built-in font** (520 KB of the kernel, made by [`builtin.py`](../src/cores/sampler/builtin.py)) is what plays when there is no file, so there is always a sound.

**Not done:** SF3 and SFZ; the format's modulators but the usual three; a new font listed without a reset; a file read as it plays, for more than the memory holds.

## A damaged soundfont

As it is, TinySoundFont believes its file: with a few bytes changed it read and wrote outside its memory (25 times, when the run was stopped). On a Pi nothing
stops that from spoiling anything at all. With every allocation made to fail in turn it did no harm.

One check before the tables are used (`tsf_hydra_check`, [`tsf-check.diff`](../src/cores/sampler/patches/tsf-check.diff)) stops it: each list of indexes rises and ends inside its table, each sample is
inside the samples, no more steps than 4 million; then each region is held inside the samples, and a preset has the regions that were made, not those
that were counted. **6,000 damaged files then: no error** with the address sanitiser, 3,833 of them played. A sound font plays as before.
The core's test does it again (`DAMAGED=6000 tests/host/sampler/sampler-test.sh`).

## Pads: `src/cores/pad`

Paul Nasca's PADsynth is a page of arithmetic, in the public domain, so there is no code of others in it. What is ours, and why:

| | |
|---|---|
| **Ten tables, an octave apart,** of 2^18 samples, for twice the audio rate | a table has harmonics up to 0.26 of its rate: played half an octave up they stay under the filter that brings the rate down, half an octave down they still reach 17 kHz. 5.2 MB a wave, 16 bits |
| **Two tables from one FFT,** the one's sound in the real part, the other's in the imaginary | half the work. The FFT is done as a square, 512 by 512: its columns, then its rows, four at a time (`FFTStep`). So each step is small, stays in the cache, and needs no copy of the whole |
| **A band's power is the harmonic's,** whatever its width | in the first PADsynth its height is divided by the width, so what is wider is darker. Here the bandwidth changes only the bandwidth |
| **A wide band is laid on a coarser row of frequencies,** and the rows are added up at the end | at C0 there are 1,700 harmonics, and a wide one covers thousands of frequencies: each now costs 70 sums at most |
| **A table's pitch is a whole number of cycles** | with a bandwidth of 0 every harmonic is in tune, and the wave is one cycle over and over |
| **Between samples: a cubic B-spline,** what it takes from the top put into the table beforehand | the same four samples as Hermite's curve, with images 20 dB softer: a raw saw has nothing within 58 dB of it at the highest keys, 70 to 90 below |
| **From one table to the next, or one wave to the next:** 60 ms, as loud all the way | the two have nothing in common, so sine and cosine. A held chord follows an edit |
| **A table goes an octave above its pitch, and no higher;** one that a jump leaves behind is gone in 4 ms | two octaves up at once, the old table folded down for 60 ms: 27 dB below the note. Now 87, as a steady note |

**A file's pitch** is the first high peak of its autocorrelation (an FFT there and back, 0.7 s of it), then moved to where the first 40 harmonics are. Of 23 samples in
TinySoundFont's example font it finds 19 as the font has them (piano, guitar, brass, bass, 33 to 103), and an octave below two single waves; a drum and an orchestra hit
have none. For such *Root* says it. The harmonics are then the power within a fifth of the pitch around each multiple.

On a Pi 4 ([`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua); the waves with a script):

| | |
|---|---|
| a wave made, every step at once | 0.12 s; 1.5 ms of each pass of the main loop, 2.8 ms at the most (a file's opening 3.9 ms) |
| a note, a block of 64 frames | 4.8 us, 0.36% of a core. As first written, a sample at a time, 8.2 |
| 32 TGs of 8, 16, 20 notes | 1,089, 2,006, 2,460 us of the 2,666 there are, none late |
| 32 TGs of 32 notes | 3,855 us: too many, the CPU guard takes some |
| 32 waves made while 256 notes sound | the longest chunk 1,500 us, none late |

So about 640 notes fit. The compiler turned four 16-bit samples into floats one at a time, which was a quarter of a note's time: that one step is in
NEON's own words (`Four`). On ARM a note is as on a PC within 3 millionths.

**Not done:** the noise between a sound's harmonics; how a sound changes along the file (one place of it is taken); an oscillator beside the wave.
