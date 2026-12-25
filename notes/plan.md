# The plan: what is to be built, in order

Agreed on 25 December 2026, from three outside reviews (what this synth might add; what upstream has that
this has not; `main` as it was after the library). A stage goes from here to its subject's note, `docs/` and `changes.md` when it is done, and this note
is deleted with the last. Each stage is usable by itself, with its own tests, docs and commits.

## In order

5. **CMSIS replaced** by a small library of our own (`src/audio/dsp/`), and its submodule gone: of all of it we
   use about a dozen loops, and it is 1.0 MB of the kernel's 4.9 (0.9 of it tables). Before the stages that add
   audio code (the delay, the pad core). From the third review.
   - The operations twice: plain C++ (the Pis with no NEON, the host's tests, the browser) and NEON by
     hand (Pi 3 to 5), chosen when it is built (`DSP_BACKEND=portable` has the plain one on any Pi). Each checked
     against the other, at every length from 0 up, and aliased where the code does so.
   - The stand-ins for `arm_math.h` (the browser's, the renderer's, a test's) go: one source. `Synth_Dexed` keeps its
     names by a thin header, for its compressor.
   - **The sound first the same to the bit** (the hashes, the released renders), as each loop is replaced;
     then the mixer's scaling and adding in one pass, without its scratch buffer. Whether a fused multiply-add,
     which rounds once and so changes the last bit, is worth it: measured, then decided.
   - Where a loop cannot be both fast and the same to the bit, a difference is allowed if it is small and a
     measured speed-up pays for it (the user's decision, 25 December 2026): each case written down, with how large the
     difference is and what it saves.
   - A NaN is silence and an infinity full scale where samples become whole numbers.
   - Timed on the Pi 4 against CMSIS, loop by loop and as a whole (32 TGs, moving pans and volumes); no loop slower.
     The Pi 3 and 5 are built, not timed: there is none here.
6. **The delay in time with the tempo.** Straight, dotted and triplet, left and right apart. A MIDI clock's
   jitter must not move the time (a move bends the pitch of the echoes).
7. **TGs from another performance,** chosen ones, into chosen TGs.
8. **RPN and NRPN.** The standard ones (pitch bend range, tuning), and a map of one's own.
9. **The patch editor:** levels matched (loudness measured, volumes suggested), a voice compared with
   what it was at the same level, the library's search, and zips.
10. **The synth core chosen from a menu:** a restart into it, tried once before it is made the
   default. On the real Pi.

11. **A pad core,** a fifth synth core on Paul Nasca's PADsynth. A voice starts from a sampled wave, as a rule: an FFT
    gives its harmonics; a table of harmonics, made by numbers, does as well. Each harmonic is spread over a
    bandwidth, and an inverse FFT with random phases makes a long wave that loops without a seam. Small
    and powerful: few parameters, a great deal of sound.
    - Mipmapped waves: one for each part of the keyboard, with only the harmonics that fit it, and
      oversampled playing, so that nothing aliases.
    - Envelopes of each note's own for amplitude, filter and pitch.
    - All else is the TGs' as with every core: layers, mono and poly, portamento, unison, the effects, the modulation.
    - To settle first: finding a sample's pitch (its harmonics are at its multiples) and which part of it to take; how long
      a wave takes to make on each Pi and where it is made (never in the way of a note), its size against a
      Pi 1's memory, and what plays while a changed one is made.

## Small, in between

- **The venue EQ:** an EQ of its own after everything else, for the room: a setting of the unit, not of a performance
  (none changes or saves it), and not in the patch editor. Out of the path when flat.
- **Controller feedback,** an example script: values sent back to a controller's LED rings and faders. No such controller here
  to try it on.
- **An instrument list for DAWs** (`.ins`: Cakewalk, REAPER) of the numbered banks and the performances.
- **SH1106 displays.** None here to try: a simulated one, then a line in `open.md`.

## Decided

- The search of the library stays at once, not in steps: 13 ms at most for 41,664 voices. It takes 250,000 at most (80 ms).
- The library is apart from the numbered banks: numbers given by the synth would move as files come and go, and a
  program change would then play another sound.
- No more effects for now (a phaser, a flanger).
- Not now: a controller's own integration (Arturia), more than eight TGs in the patch editor, patches grouped by sound.
- Later (`open.md`): USB sound cards, a performance changed with the old one's notes still sounding.
