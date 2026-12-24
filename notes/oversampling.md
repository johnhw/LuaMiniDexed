# Oversampling

The TGs' sound made at 2 to 32 times the audio rate and brought back down to it, one TG at a
time, before the compressors, the mix and the effects: FM makes harmonics without end, and
at 48 kHz those above 24 kHz fold back as tones that are not in the chord.

**This is the plan** (24 December 2026), on the branch `oversample`.

## What runs at which rate

| At the audio rate (48 kHz) | At N times it |
|---|---|
| Keys, the pitch, the LFO, portamento, the curves | The operators, their FM and feedback |
| The envelopes: a level each 64 frames, the gain a line between | The overdrive, the DC filter, the volume, the filter |
| The compressor, the delay, the mix, the effects | The way down |

- **A note is prepared once for each 64 frames** (`Dx7Note::prepare`), as at 1x, then its
  operators play N runs of 64 samples. So the envelopes, the LFO and the pitches are 1x's
  exactly, and the preparing (a sixth of a note's time) costs a sample 1/N as much.
- **Each run's phase is worked out from the 1x frequency,** not summed at the high rate:
  a phase is 24 bits a cycle, and at 32x a low note's step would be 3 cents out.

## Feedback

The DX7's feedback operator hears the mean of its last two samples. How late that is shapes
the sound: at a high rate the obvious way, one *new* sample late, changes the harmonics of
every voice with much feedback. So it stays **one 48 kHz sample late**: N and 2N samples.
Measured on one operator at feedback 4 to 7, 55 Hz to 3.5 kHz: every band's harmonics within
0.1 dB of 1x's nearly everywhere, and what is not harmonics 15 to 60 dB lower.

It is quicker too: N samples in a row no longer wait for each other.

## The way down

Halvings, each an elliptic half-band filter as two chains of allpass sections (HIIR's kind).
Clean to 20 kHz: the last one lets 24-28 kHz fold onto 20-24, which is given up. All of them
together: flat to 22 kHz, -0.06 dB at 23, -3 at 24, -19 at 25, -39 at 26, -64 at 27, and
-112 from 28. The sound is 0.04 ms late at 2x and 0.06 at 32x, 0.07 more at 20 kHz (the last
halving's phase).

| Halving | Coefficients | What folds onto 0-20 kHz |
|---|---|---|
| 2x to 1x | 7 | -112 dB |
| 4x to 2x | 3 | -102 dB |
| 8x to 4x | 2 | -102 dB |
| 16x to 8x | 2 | -133 dB |
| 32x to 16x | 1 | -95 dB |

An FIR of the same strength is 39 multiplications for the last halving, against 7, and 0.39 ms
late, against 0.04. HIIR as a submodule would be a hundred files for forty lines.

## The settings

`engine.oversampling`: 1 (the default), 2, 4, 8, 16 or 32, read at boot; and a field of a TG
preset. `sound.sample_rate` stays the rate of everything outside the TGs. New presets, named
TGs x notes x oversampling x kHz: 32x32x2x48, 16x32x4x48, 8x32x8x48, 8x16x16x48.

## The steps

1. **The way down:** the filters, checked against HIIR's own and against their design.
2. **The simple version:** every kernel as it is, called N times a block, the feedback N
   samples late. Any engine, wave or algorithm. The reference for what follows.
3. **The setting,** the presets, the renderer (`tools/render`), the docs.
4. **The quick path:** the generated loops for each N (the feedback's distance is in them), the
   same samples as the simple version's. Then longer runs than 64 samples, if the Pi says
   they are quicker.
5. **The checks:** at 1x nothing changes, bit for bit, and nothing is slower; levels,
   envelopes and pitch at N as at 1; the aliasing measured at each N; the load of each
   preset on the Pi 4.
