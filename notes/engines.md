# Other engines: a SID and a sampler

Four synth cores are planned (`core-spec.md`, section 10): `dexed`; `square`, kept as the least that is a whole core and the test of the seam;
a SID with **reSID**; a sampler with **TinySoundFont**. Read and timed on 25 December 2026. Neither is in the source yet: the trial is on the branch
`engines-trial`, which is not to be merged.

## The choice

| | Taken | Because | Not taken |
|---|---|---|---|
| Retro | **reSID** 0.16 (GPL 2 or later) | the 6581 and the 8580: the TG setting `chip` that the plan needs to try; several cycles at a time, so it is cheap | floooh/chips: only a 6581, a simple filter, every cycle stepped. cSID-light: a player of tunes, to be cut up. game-music-emu: plays files, and has no SID |
| Sampler | **TinySoundFont** (MIT) | one file; stereo, a filter, envelopes, LFOs; a set number of voices; TGs share the samples; presets are banks and programs | sfzq: takes no new note when its voices are used up, no filter, only WAV, and a bad number in its file would end the kernel. sfizz: 50,000 lines |

SFZ files can come later: TinySoundFont descends from a player of them, by sfzq's author, and has much the same table of regions. Lua would read the SFZ, and fill it.

## How their code is kept

As Synth_Dexed's is (`upstream_patches.md`): each a submodule, pinned, never edited in place; each change of ours a diff in `src/patches/`, one a subject, applied by the
core's build, with its row in the table there and its own section (what, why, checked by). So a newer upstream can be taken in, and a fix offered back: fixes are kept
apart from what only suits us. To come, from the trial: the 16-bit samples, and the check of a damaged file (a fix for anyone).

The trial's reSID is a copy on GitHub (Olzaq/reSID, 13152b6), not its author's own repository. Which to pin is to be settled as the SID core starts.

## What they cost

On a Pi 4, one core, alone, at 48 kHz. A block of 64 frames lasts 1,333 µs.

| | a block | of a core |
|---|---|---|
| reSID, a whole chip (3 oscillators, filter), `SAMPLE_FAST` | 9-10 µs | 0.7% |
| reSID, `SAMPLE_INTERPOLATE` | 76 µs | 5.7% |
| a voice of a soundfont, floats | 1.5 µs | 0.11% |
| the same, 16-bit samples | 1.6-1.7 µs | 0.13% |
| (a note of the DX7) | 1.2 µs | 0.09% |

- **32 SIDs fit easily** in the fast mode: 8% of the three cores that render. In the other they would take 61%, effects not counted: tight. How the two sound was not compared.
- **The samples stay 16-bit.** TinySoundFont makes floats of them, twice the memory; as they are, a voice costs 9% more. The sound differs by its rounding only (0.0001).
- With each voice at a place of its own in 128 MB, where no cache helps, it is 4% more. A stereo piano takes two voices a note.

## A damaged soundfont

As it is, TinySoundFont believes its file: with a few bytes changed it read and wrote outside its memory (25 times, when the run was stopped). On a Pi nothing
stops that from spoiling anything at all. With every allocation made to fail in turn it did no harm.

One check before the tables are used (`tsf_hydra_check`, in the trial's `tsf16.h`) stops it: each list of indexes rises and ends inside its table, each sample is
inside the samples, no more steps than 4 million; then each region is held inside the samples, and a preset has the regions that were made, not those
that were counted. **6,000 damaged files then: no error** with the address sanitiser, 3,833 of them played. A sound font plays as before.
The test (`fuzz.c`, there too) goes with the core.
