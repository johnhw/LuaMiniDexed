# Operator waves and TX81Z operator features

> **Read it** before you change an operator's waves, their tables, the TX81Z's features, or the operator extension in files, banks and SysEx. The user's side is in [`docs/using_lua.md`](../docs/using_lua.md#operator-waves) (operator waves) and [`docs/configuring.md`](../docs/configuring.md).
> **State:** all built. **The code cites the section numbers: do not renumber.**
> **In short:** each operator has a wave and two parameters, `(wave, p1, p2)`, listed once in [`waves.lua`](../src/cores/dexed/lua/waves.lua). They are in 13 bytes an operator beside the DX7's 156 (§5), which go wherever the voice goes. A DX7 voice loaded sets them all back.
> With everything off the sound is the DX7's, sample for sample. An id is never used again.

**Parts:** [2. The waves](#2-the-waves), [3. Sound, levels and compatibility](#3-sound-levels-and-compatibility),
[4. The engine (C++, `src/cores/dexed/synth_dexed, waves`)](#4-the-engine-c-srccoresdexedsynth_dexed-waves),
[5. The operator extension: one format, everywhere](#5-the-operator-extension-one-format-everywhere), [6. Storage and control (Lua)](#6-storage-and-control-lua),
[7. SysEx](#7-sysex), [8. Performance: budgets and measurements](#8-performance-budgets-and-measurements), [9. Still open, and later](#9-still-open-and-later).

## 1. In short

| Tier | Waves | How they're made | Can the shape be modulated? |
|---|---|---|---|
| Shaped sines | W1–W8 | computed: the sine with a few cheap steps | no (no parameters) |
| Harmonic blends | even, odd, rich | computed: from sin p and cos p | yes: the amount, per block, and velocity |
| Harmonic tables | all, odd, even series, res, script-defined | a table built on the main core from up to 16 harmonic amplitudes | no: a new table per change |
| Noise | noise | a band of noise in quadrature around the operator | the amount and width |
| Morphs | czsaw, czsquare, czpulse, czdouble; script-defined | two tables mixed by the amount (§2.6) | yes: the amount, as a blend's |
| Long morphs | pdsaw, pdsquare, pdpulse, pddouble, pdsawpulse, wsodd, wseven, wstilt, wtscan; script-defined | 3 to 8 tables gone through by the amount (§2.7) | yes: the amount, as a blend's |

- Each operator has a wave id and two parameter bytes, `(wave, p1, p2)`, whatever the
  tier. One catalogue in Lua ([`waves.lua`](../src/cores/dexed/lua/waves.lua)) lists each wave's id, name, parameters and
  ranges: menus, validation, SysEx, performances, docs and tests all read it.
- A voice's waves and TX81Z features live in an "operator extension" block next to the
  DX7's 156 bytes (§5), never inside them. Everywhere a voice goes, the block goes with
  it or is reset.
- Names in text (performances store `"odd"`), ids on the wire (SysEx, natives). Ids are
  never reused or renumbered.
- Modulation never edits the voice: velocity and scripts move a blend's amount through an
  offset applied as it plays.

## 2. The waves

### 2.1 Shaped sines: the TX81Z's W1–W8 (no parameters)

The TX81Z (the YM2414, "OPZ") builds every waveform from its sine. The shapes below are
those of the ymfm emulator (`ymfm_opz.cpp`, BSD), which took them from the TX81Z
manual's pictures. They haven't been checked against a real chip.

| Wave | First half of the cycle | Second half |
|---|---|---|
| W1 | sine | sine (the negative half) |
| W2 | sine squared, sign kept | the same, negative |
| W3 | sine | silent |
| W4 | sine squared | silent |
| W5 | a whole sine cycle, at twice the rate | silent |
| W6 | as W5, squared, sign kept | silent |
| W7 | two positive half-sines, at twice the rate | silent |
| W8 | as W7, squared | silent |

- **W2 is a guess.** ymfm's comment says "suspecting waveform 1 … are sin^2". Each shape
  is its own entry, so a better reading can replace one later.
- Each wave is a sine with up to four steps applied:
  - twice the phase rate (W5–W8);
  - the absolute value (W7, W8);
  - squaring with the sign kept (W2, W4, W6, W8);
  - silencing the second half (W3–W8).

### 2.2 Harmonic blends (p1: the amount, 0–99)

With phase p and a = p1 / 99:

| Wave | Shape | Harmonics |
|---|---|---|
| even | sin p + a·sin 2p | 1, 2 |
| odd | sin p + a·sin 3p | 1, 3 |
| rich | sin p + a·sin 2p + a²·sin 3p | 1, 2, 3 |

- **They're cheap to compute exactly:**
  - sin 2p = 2·sin p·cos p;
  - sin 3p = sin p·(3 − 4·sin² p), from sin p alone.

  So each needs at most one more polynomial (the cosine) and a few multiplies, and no
  table.
- **Amount 0 is the sine.** The engine then runs the W1 kernel, so the result is
  bit-identical to W1, not just close to it.
- **Each is scaled to a peak of 1** (§3), like every other wave. The scale depends on a,
  so it comes from a 100-entry table computed at start-up.
- **None of them has a DC offset.** sin 2p and sin 3p average to zero.
- **The amount follows velocity, then any modulation.** That's this tier's reason to
  exist: a timbre that moves with playing.
  - **Velocity:** each operator has an amount velocity sensitivity s, 0–7, like the
    DX7's for output level. At a note-on with velocity v (1–127), the note's own
    amount is p1 × (1 − (s/7)·(1 − v/127)).
    - At s = 0 it's p1 whatever the velocity.
    - At s = 7, playing harder moves the amount from 0 up to p1.
    - This is linear in the amount, not in dB as the DX7's level scaling is. The
      amount isn't a level.
  - **Modulation:** each TG has an offset per operator, −99 to 99, added to every
    note's amount at each block. The sum is clamped to 0–99.
    - It's the target `"op3.amount"` for [`modmatrix.lua`](../src/lua/modmatrix.lua), so the mod wheel,
      aftertouch, an LFO, a curve or a script can move it.
    - A script can also set it directly: `synth.amount_offset(tg, op, x)`.
    - It's never saved: a reset, or loading a voice, sets it back to 0.
  - **Cost:** the note holds its amount, and the block adds the offset and looks up
    the scale (§2.2). Nothing is computed per sample.

### 2.3 Harmonic tables (p1, p2: depending on the wave)

Each wave is a list of harmonic amplitudes, made into one cycle by the engine:

| Wave | Harmonics k, amplitude | p1 | p2 |
|---|---|---|---|
| all | 1, 2, 3 … N: r^(k−1) | the slope r | the count N |
| odd series | 1, 3, 5 …: r^((k−1)/2) | the slope r | the count N |
| even series | 1, then 2, 4, 6 …: r^(k/2) | the slope r | the count N |
| res | 1 … N: exp(−((k − c)/w)²) | the centre c | the width w |
| a script's | anything | its own | its own |

**These definitions are our own.** "res" is styled after the FS1R's resonant spectral
forms, but we don't have Yamaha's exact definition. These waves don't claim to match
the FS1R.

Two design choices:

- **The even series keeps the fundamental.** Even harmonics without it are just an
  all-harmonic wave an octave up, which the frequency ratio already gives.
- **N is at most 16** (`waves.MaxHarmonics`), for scripts' waves too, and the built-in
  waves default to 8. A higher count only adds aliasing on all but the lowest notes:
  the 16th harmonic of C6 (1047 Hz) is already at 16.7 kHz.
  - It's one constant, so it can come down to 12 or 8 if 16 proves too much, by ear or
    on the CPU.

**The amplitude formulas live in Lua**, in [`waves.lua`](../src/cores/dexed/lua/waves.lua). The engine only turns a list of
amplitudes (and optional phases) into a table. So a script can add a wave with
`waves.define("organ", function(p1, p2) return { 1, 0.5, 0, 0.25 } end)` and nothing in
C++ changes. This fits the project's rule of Lua-first, with generic C++ primitives.

### 2.4 The TX81Z's other operator features

These change an operator's frequency and envelope, not its wave. They're in
`Dx7Note`, which all three engines share, so they work on msfa, mki and opl alike, and
cost nothing per sample.

- **The frequency system.** An operator's frequency comes either from the DX7's bytes
  (mode, coarse, fine; the default) or from the TX81Z's:

  | TX81Z mode | Fields | What they give |
  |---|---|---|
  | ratio | coarse 0–63, FINE 0–15 | one of the TX81Z's 64 ratios, 0.50 to 25.95, including non-integers such as about 1.41 and 3.14; FINE raises it in small steps, up to 27.57 |
  | fixed | range 0–7, coarse 0–63, FINE 0–15 | a fixed frequency: 8–255 Hz from coarse and FINE, then the range's octaves above, up to 32640 Hz |

  - The DX7's detune (−7 to 7) still applies in both modes. The TX81Z's own detune is
    the same idea, so it isn't added twice.
  - **How it's computed** (checked against the sources below):
    - **Coarse c** is a multiple m (0.5, or 1–15) times one of four factors: 1, or the
      YM2151's "detune 2" of +600, +781 or +950 cents (about 1.414, 1.570 and 1.731).
      The 64 products, in ascending order, are the TX81Z's coarse 0–63.
    - **FINE** adds sixteenths of the multiple before the factor: (m + FINE/16) ×
      factor. For the 0.5 ratios only FINE 0–7 count (0.50 to 0.94), so they don't
      overlap the next coarse value.
    - **Fixed**: coarse gives its multiple m, and the frequency is m × 16 + FINE Hz
      (m = 0.5: 8 + FINE, FINE 0–7), shifted up by the range's octaves.
  - **The sources:**
    - ymfm's YM2414 emulation (`ymfm_opz.cpp`, BSD) gives the multiple-and-factor
      structure, FINE as sixteenths, and the fixed formula. Its own comments call FINE,
      fixed mode and EG shift reverse-engineered "mystery fields".
    - The TX81Z manual's list of the 64 coarse ratios (via
      [mgregory22.me/tx81z/freqratios.html](https://mgregory22.me/tx81z/freqratios.html))
      matches the model in order. Every value is within 0.031, and every displayed
      value is at or below ours, as truncation would give.
    - That page and [Jacob Vosmaer's notes](https://blog.jacobvosmaer.nl/0050-fm-pitch-ratios/)
      give FINE's steps and the 0.5 ratios' FINE limit of 7.
    - The manual gives the fixed spans (8–255 Hz up to 1024–32640 Hz) and a fine step
      that doubles with each range.
  - **Not verified:**
    - The manual's largest ratio, 27.57, is 15.9375 × 1.73. Its display seems to round
      the factors (its 25.95 is also 15 × 1.73). The chip's +950 cents gives 27.59,
      under a cent away.
    - What the TX81Z does with fixed-mode coarse values whose multiple is 0.5 (here:
      8 + FINE Hz).
    - Whether the factors are exactly √2, π/2 and √3 rather than the YM2151's cents.
      Either way they're within 2 cents.
  - [`tests/host/tx81z`](../tests/host/tx81z/) pins all of this.
  - **Why a whole frequency system, rather than FINE on top of the DX7's fine?** Two
    fine controls on one frequency would be confusing to edit, and a TX81Z voice could
    then not be imported exactly. Either system is clear by itself, and the DX7 one
    stays the default.
  - **The DX7 bytes stay close.** When an operator uses the TX81Z frequency, Lua also
    writes the nearest DX7 mode, coarse and fine into the 156 bytes. So a voice saved
    or sent without its extension (a .syx, a DX7 dump) still plays at about the right
    pitches. On the engine, the TX81Z values win.
- **EG shift** (0–3: off, which is 96 dB, then 48, 24 and 12 dB). It compresses an
  operator's envelope into the top part of its range: at 12 dB, the envelope moves the
  level by at most 12 dB below its peak.
  - **This is mostly for modulators:** the brightness breathes with the envelope rather
    than vanishing.
  - **In the engine**, each block: level = top − (top − level) >> shift, on the log level
    the envelope gives. top is the envelope's peak for the operator's output level.
    This is ymfm's attenuation >> shift. The host test measures ranges of 45, 22.5 and
    11.2 dB for the 48, 24 and 12 dB settings (the DX7's whole envelope spans about
    95 dB).
  - **At key-off** the release goes on to silence from wherever the level is. So a
    shifted carrier still ends, and without a click (the test measures 0.09 dB across
    the key-off).
    - **This differs from ymfm**, which applies the shift through the release too.
    - We haven't found what the TX81Z does. Ours is a deliberate choice, so that every
      note ends.
  - ymfm notes that the TX81Z manual fixes OP1's shift at off. Here every operator may
    use it, since our operator 1 has no such special role.
- **Left out:** the TX81Z's ACED has more per-operator settings, such as its
  "reverb" (a release setting). They aren't built, but the format leaves room
  (§5).

### 2.5 Noise (p1: the amount, p2: the width)

Wave 11, msfa only (a sine on mki and opl, as the blends): a band of noise around the
operator's frequency, `i sin p + q cos p`, where i and q are two independent noises,
mixed with the sine by the amount m: `(1 - m + m i) sin p + m q cos p` (m: 0–99 as 0 to
1; like a blend's amount it follows velocity and the `opN.amount` modulation). Each
noise is Csound's `randi`: random values drawn at a rate, joined by straight lines (its
spectrum falls 12 dB an octave above about the rate).

- **Quadrature, not the sine times one noise.** The first version was `sin p * (1 - m +
  m n)`. Narrow, that is right (the sine wavering), but wider it is noise gated by the
  sine, silent at each of its zeros: a buzz at twice the frequency, harsh and never a
  hiss (heard on the Pi). With i and q in quadrature the band's loudness is steady:
  narrow, the sine wavering; wide, a plain noise. [`tests/host/waves`](../tests/host/waves/) and
  [`tests/lua/waves.lua`](../tests/lua/waves.lua) check it (x² has no line at twice the frequency).
- **The rate** is the operator's frequency times `0.02 * 2^(width / 9)`: width 0 is 2%
  (the sine wavering slowly), 99 about 40 times, and at most a value every 2 samples (a
  hiss, down 3 dB at about 10 kHz). Relative to the frequency, so a voice keeps its
  colour across the keyboard; a TX81Z fixed frequency makes a fixed band.
- **The level:** the band's RMS is the sine's, whatever the width (each noise's
  variance between values is 2/9 of the values' on average); 6% more at the top rate.
  Its peaks are at most about 2.1 times the sine's.
- **The generator** is PCG's 32-bit member (RXS M XS), four streams per note's
  operator, run four at a time in NEON, each value split into two 16-bit halves (i and q).
  The streams are seeded through splitmix64 from a per-voice counter (deterministic: the
  tests repeat; no state shared between cores). Values are drawn only as the lines need them.
- **The cost:** below a value every 10 samples, each block fills the two noises a line at
  a time (`c + s * k`, four at a time); above it, from a table of each line's start and
  slope, four samples at once. Their places are 8.24 fixed point, and the four are on
  the first's line or the two after, so NEON's `tbl` picks each table's values from
  four consecutive entries, with no gather. The sine, the cosine and the products run in
  NEON (`noise_kernel`), with fused multiply-adds (`vmlaq_f32` is a separate multiply and
  add). With feedback, the C kernel's `Quadrature` works in integers (Q24): each sample
  waits on the last, and float conversions lengthened that wait.
  Pi 4, `load.sh -w noise` (16 TGs × 32 notes, every operator on noise at amount and
  width 70, effects on): 96% peak, 83% held, within the budget. `rich` in an earlier run:
  90% and 77%. `-k`: 1.96 µs a block (rich 1.79), feedback 2.49 µs (rich 2.50); width 0:
  1.72 µs, width 99: 2.15 µs.
- **Tried, and dearer:** white noise through two one-pole low-passes (135%); the first
  quadrature version, floats with feedback and one PCG32 (XSH-RR) value per noise value
  (117%); each high-rate sample from its own position, with no chain between samples
  (slower on the Pi: 2.43 µs against 2.18 at width 80). The one-noise version cost 94%
  but buzzed. The fused multiply-adds took the peak from 101% to 97%, and `tbl` from 97%
  to 96% (about 60 ns a block at widths 80 to 99).
- **Feedback** goes through as for any wave (the C kernel); the noise doesn't use it.

### 2.6 Morph waves (p1: the mix, p2: the tables' parameter)

A morph wave has two harmonic tables and plays them mixed:
`a + (b - a) m`, m the operator's amount (p1, 0-99, as 0 to 1).

- **The amount is the blends' amount**, so velocity (`amount_velocity`) and the
  `opN.amount` modulation (an envelope, an LFO, the mod wheel, a script) move it with
  nothing new. Changing it never rebuilds a table.
- **It glides.** Each note's operator keeps where its mix ended (`FmOpTables`, Q16), and
  each block moves it in a line to the block's amount, a step a sample. A new note starts
  at its own amount; a voice edit under a held one glides too.
- **The tables depend on p2 only** (the built-in ones: the shape's harmonic count).
  Each is an ordinary slot (§4.4), keyed by its number in the wave and p2 (the sine that the
  built-in ones begin with is one slot for all); Lua gives the operator its list with
  `md_tg_op_tables_set`. An operator with one table plays it through the table kernel.
- **The built-in ones are CZ-styled:** the sine to a saw, a square, a quarter-duty pulse
  or a double sine (ids 20-23). They're not the CZ's phase distortion: a crossfade
  adds the shape's harmonics together, in proportion, where the CZ's DCW brings the
  higher ones in later, as the long morphs do (§2.7).
- **Scripts:** `waves.define_morph(name, a, b, param2, label)`; a and b are lists of
  amplitudes or functions of p2.
- **The engine** ([`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`morph`)): a note's operator's tables are one `FmOpTables` (the
  table, the second, the mix), in `Dx7Note::tables_` at the end of the note (the bare
  table pointers were among its cold fields), and the kernels take a pointer to it in
  place of the table's: the calls keep their arguments. A first version passed the
  morph's state as one more argument and set one more pointer a note a block: synthbench
  read about 0.2% slower (1871-1877 ns against 1867-1876); this one reads the same
  (1867-1870 against 1869-1871, same session, hash unchanged). The morph kernel is the
  table kernel's loop reading both tables (`Morph`, as `Table`), taken only when an
  operator on a table wave has a second table. [`tests/host/waves`](../tests/host/waves/) pins it: without a
  second table the table's kernel exactly, at 0 the first table, at 99 the second, the
  line across a block, feedback.

### 2.7 Long morphs: up to 8 tables (p1: the place among them, p2: the tables' parameter)

A crossfade of two tables brings every harmonic in at once. With more tables on the way, each a
setting of the same shape, the higher ones come in later: a smooth brightening on one operator,
by a note's own velocity or modulation, that the TG's shared filter cannot do, and FM's harmonics,
waxing and waning, do not.

- **The place:** the amount (0-99) goes evenly over the list, 0 the first table and 99 the last, two
  neighbours mixed between. Only two are read a sample, so the cost does not grow with the list.
- **Phase distortion** (`waves.pd(bend, knees)`): a cosine read at a bent phase, one table a knee. `pdsaw`,
  `pdsquare`, `pdpulse`, `pddouble`, `pdsawpulse` (ids 24-28) are the CZ's shapes; its exact functions were never
  published, so the aim is its character. It is read a quarter of a cycle on: unbent it is the sine, in step with
  the other operators. `pddouble`'s second cycle grows in height as well as in width (ours): at full height from
  the start it was heard at once.
- **Waveshaping** (`waves.shape(curve, drives)`): the sine through a curve, one table a drive. `wsodd` (a soft
  clip: odd harmonics), `wseven` (even ones beside the fundamental), `wstilt` (an exponential: all of them, falling
  less and less) (29-31). A Chebyshev curve of order n has exactly harmonic n.
- **`wtscan`** (32): the fundamental and one harmonic, from the 2nd to the 8th.
- **How they are made:** `waves.cycle` samples a cycle at 512 points and takes its first 16 harmonics with their
  phases, when a table is first wanted. The knees and drives are in like ratios, which stays 3 to 5 dB nearer a true
  sweep than even steps. p2 is the number of harmonics kept.
- **Why tables, and not a phase distortion kernel:** the phase after the FM input decides the sample, so each
  setting is one waveform, under FM and feedback too. Between settings a kernel would mix displacements where this mixes
  waveforms: 2 to 5 dB nearer a true sweep of the knee, at most. What is lost is harmonics past the 16th: with the knee at 0.05
  the 17th is 25 dB down. Longer tables would help every wave.
- **On high notes the top of a sweep aliases,** as any bright wave: take the amount down by key (the matrix source
  `note`, the TG's last, to `opN.amount`), or lower p2.
- **The engine** ([`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`sequence`)): the list is the operator's (`Dexed::setOpTables`), last in its class; a note
  has a pointer to it. A list of two plays the morph of §2.6, which is as it was; a longer one a loop of its own
  (`SeqState`), which goes on to the next pair as the glide passes a table. A list made shorter under a held note
  holds its place to the new one.
- **Cost** ([`performance.md`](performance.md)): within a few percent of a morph of two, and nothing where it is not used.
- **When the slots run out** an operator goes through the tables it got. The built-in ones take 7 each, and one
  sine for all.
- **[`tests/host/waves`](../tests/host/waves/) checks** that a list of 2 is the morph bit for bit, that each table is itself at its place, and
  glides over several tables sample by sample; `extalg` a shortened list; `test wavetables` the tables, the slots
  and the scripts' side.

## 3. Sound, levels and compatibility

- **Output level keeps its meaning.** Every wave peaks at the same amplitude as the
  sine, so the DX7's output levels, scaling and envelopes act as they do today.
- **Loudness differs for the same level.** Because waves are scaled by their peak, most
  are quieter than the sine (they hold less energy), and a few flat-topped blends are
  louder. This is not compensated. It is the TX81Z's behaviour, and it
  keeps a modulator's index meaning "the same peak phase deviation".
- **A DC offset only comes with W3, W4, W7 and W8.**
  - As a modulator it's a constant phase offset, which is part of the sound.
  - As a carrier it shifts the voice's offset with its envelope, which can click on
    release. Measure it on the Pi (§8). If it's audible, add a DC blocker to a TG only
    while one of its carriers uses such a wave.
- **Aliasing.** W3–W8 have corners. Blends add up to the 3rd harmonic and tables up to
  the 16th (or the 32nd), all before FM's own sidebands.
  - Nothing is filtered. FM aliases anyway, and the TX81Z and FS1R did too.
  - The tests listen for it. A table could later be chosen per octave (mipmaps) if it
    turns out to matter.
- **Engines other than msfa** (§4.2): mki and opl get W1–W8, as planned.
  Blends and tables are msfa-only at first. On mki and opl they play as a sine, with
  one log line per voice load.

## 4. The engine (C++, `src/cores/dexed/synth_dexed, waves`)

The steps below were first separate patches (`synth-dexed-ops`, `-waves`, `-tx81z`,
`-blends`, `-tables`, `-logwaves`, `-noise`). They are now one, [`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`waves`),
so a fix to an early step doesn't mean regenerating every later patch.

### 4.1 msfa, the default engine

On the Pi, msfa's `compute` and `compute_pure` call `neon_fm_kernel`. It computes the
sine with an even polynomial of the distance from the peak, then flips the sign. Only
`compute_fb` uses the sine table (`Sin::lookup`, 1024 points with deltas, 8 KB).

- **Shaped sines:** a template version of the NEON kernel, with the four steps of §2.1
  as template parameters.
  - Each step is a few vector instructions on the phase or on the sine.
  - None of them branches per sample.
  - W1 keeps calling today's kernel unchanged.
- **Blends:** one more template kernel.
  - It adds an odd polynomial on the same input for cos p, and multiplies in the
    harmonics (§2.2).
  - The amount and its scale are a per-block argument, as `gain1` and `dgain` are.
- **Tables:** a third kernel that reads a table in the same format as `sintab`.
  - NEON can't gather, so each sample is two lane loads (the value and its delta).
  - This is the dearest kernel. §8 sets a budget for it.
  - 1024 points is about −58 dB of interpolation error at the 16th harmonic, the most
    any wave has.
- **The feedback path** (`compute_fb`, one sample at a time):
  - shaped sines apply their steps to the sine table's lookup (`Wave<W>::lookup`), so
    they need no tables of their own;
  - blends compute from two `Sin::lookup` calls;
  - tables use their own table.
- **The engine's interface:**
  - `FmOpParams` gains `wave` and the block's amount (or `p1`, `p2`), and for tables a
    table pointer;
  - the render loop picks the kernel once per operator per block.

### 4.2 mki and opl

Both compute in logarithms (`sinLog`, then an exp table), as the TX81Z chip did.

- **Shaped sines:**

  | Step | In the log domain |
  |---|---|
  | Twice the rate | shift the phase index by one more bit |
  | Absolute value | drop the sign bit |
  | Squared | double the log value, clamped at silence |
  | Second half silent | return silence when the phase's top bit is set |

  This is ymfm's construction, so mki becomes the closest to the chip. It costs one
  template `mkiSin`/`oplSin` per wave and no per-sample branch.
- mki's special code for algorithms 4 and 6 (`compute_fb2`, `compute_fb3`) needs each
  operator's wave.
- **Later, if wanted:** a harmonic table can also be built as a log table (log of |x|
  plus a sign bit). That would give mki the table waves too, but not the blends, whose
  sums don't stay in the log domain.

### 4.3 Per note and per voice

- `Dexed` keeps the TG's operator extension (§5), outside the DX7's 156 bytes.
  `data[]` is unchanged.
- `Dx7Note` reads it at each render, as it does the levels. A change reaches notes
  already playing at their next block.
  - The exceptions are the frequency fields and a note's velocity-scaled amount.
    These are taken at note-on, as the DX7's frequency is today.
- **The native API:**

  | Function | What it does |
  |---|---|
  | `md_tg_op_ext_set (tg, op, bytes)` | sets one operator's 9 extension bytes (§5); each is held to its range |
  | `md_tg_op_ext_get (tg, op, bytes)` | reads them |
  | `md_op_ext_max (field)` | a byte's largest value (0 past them), for Lua's schema to check against |
  | `md_tg_op_amount_offset (tg, op, x)` | the modulation offset of §2.2 (−99 to 99) |
  | `md_wave_table (slot, amps, phases, n)` | builds table `slot` (from 1) from n harmonics; on the main core |
  | `md_tg_op_tables_set (tg, op, slots, n)`, `md_tg_op_tables_get (tg, op, slots)` | the tables an operator plays, up to 8 (none: the sine; 2 or more: a morph) |

- **A DX7 voice loaded into a TG resets its whole extension:** W1, the DX7
  frequency, no EG shift and a zero offset. That's `CMiniDexed::LoadVoice`,
  under every path: program changes, voice dumps and a performance's voice data. Lua then
  applies the extension if the source carries it (§6). This is the rule that keeps every
  existing path compatible.

### 4.4 The table cache

- **Slots:** tables live in a fixed set of slots, 64 × 8 KB = 512 KB.
  - Lua keys each slot by its wave and parameters. Two operators or TGs with the same
    table share one slot.
  - When none is free, the least recently used unreferenced slot is reused.
- **Built off the audio cores.** A table is built on the main core (Lua's), at a voice
  load or an edit. It's published to the audio cores with a memory barrier: the pointer
  goes in last.
  - Building takes 1024 × N sines, well under a millisecond, but it's never done on an
    audio core.
- **Freeing waits a block.** A slot is reused only once no TG has referenced it for a
  full block. That way a note on another core can't read a table that's being rewritten.
- **Cache size is a risk.** The Pi 4's L2 is 1 MB, shared by four cores. Many different
  tables in play at once compete with the engine for it. §8 measures this.

## 5. The operator extension: one format, everywhere

A voice is now **the DX7's 156 bytes plus an extension of 79 bytes**: a format version
(2), then 13 bytes per operator, OP1 first. (Format 1, MiniDexed 1.5's, had bytes 0-8:
it is still read, the rest as 0.)

| Byte | Field | Range | Default |
|---|---|---|---|
| 0 | wave | 0–127 (§5.1) | 0 (W1) |
| 1 | p1: a blend's amount, a series' slope, res's centre | 0–99 | 0 |
| 2 | p2: a series' count, res's width | 0–99 | 0 |
| 3 | amount velocity sensitivity | 0–7 | 0 |
| 4 | frequency system | 0: DX7's bytes, 1: TX81Z ratio, 2: TX81Z fixed | 0 |
| 5 | TX81Z coarse | 0–63 | 0 |
| 6 | TX81Z FINE | 0–15 | 0 |
| 7 | TX81Z fixed range | 0–7 | 0 |
| 8 | EG shift | 0–3: off, 48, 24, 12 dB | 0 |
| 9 | key curve (the DX7II's fractional scaling) | 0: the DX7's; 1–16: curve N | 0 |
| 10 | random pitch (the voice's: OP1's block only) | 0–7: ±1.2 cents × N | 0 |
| 11 | pitch EG range (the voice's) | 0–3: 8, 2, 1, ½ octaves | 0 |
| 12 | pitch EG by velocity (the voice's) | 0–1 | 0 |

- **Every byte is 7-bit**, so the block goes into SysEx unchanged.
- **It's in operator order, OP1 first**, unlike the DX7's OP6-first bytes, because
  that's how people number them.
- **One schema, in [`voices.lua`](../src/cores/dexed/lua/voices.lua).** The fields are a list in `voices.lua`, like its
  `OpFields`, with name, offset, range, default and the Lua field name. Packing, voice
  tables, performances, sidecars, SysEx, the menus and validation all read that list.
  The conversion from OP1-first to OP6-first is also done there, in one place.
- **Room for later:** a later version adds bytes after each operator's 9, and says so
  in byte 0. A reader given a newer version reads the bytes it knows. A writer always
  writes its own version.
- **An operator with every byte at its default has no extension**, and every format
  writes nothing for it. Unedited voices stay pure DX7 everywhere.

### 5.1 Wave ids

| Ids | Waves |
|---|---|
| 0–7 | W1–W8 (0 is the sine) |
| 8–10 | even, odd, rich |
| 11 | noise (§2.5) |
| 16–19 | all, odd series, even series, res |
| 64–127 | scripts' waves |

- The gaps are left for future built-ins.
- **A script's wave is portable by name only.** In Lua files it's stored as its name.
  On the wire (SysEx), its id only means something to a unit that has defined the same
  wave. A voice that names an unknown wave plays a sine and logs it once.

## 6. Storage and control (Lua)

### 6.1 The catalogue and the voice tables

- **[`waves.lua`](../src/cores/dexed/lua/waves.lua)** holds the catalogue (§1): for each wave, its id, name, parameter names,
  ranges and defaults, and for tables, the harmonics function.
  - It also has `waves.define` for scripts.
  - Its entries go with their script (`hooks.on_release`), as other registrations do.
- **Voice tables** ([`patch.lua`](../src/cores/dexed/lua/patch.lua)): an operator gains optional fields. A missing field
  takes its default:

  ```lua
  ops = { { ..., wave = "W5", eg_shift = 24 },
          { ..., wave = "odd", amount = 40, amount_velocity = 5 },
          { ..., wave = "res", centre = 5, width = 3 },
          { ..., tx81z = { mode = "ratio", coarse = 12, fine = 3 } },
          { ..., tx81z = { mode = "fixed", range = 2, coarse = 8, fine = 0 } }, ... }
  ```

  - The wave's parameters are named for the wave (`amount`, `slope`, `count`, `centre`,
    `width`), from the catalogue, and they're stored as p1 and p2.
  - `eg_shift` is in dB (96, 48, 24 or 12), as the TX81Z shows it.

  - `to_table` writes them only when they aren't the default.
  - `from_table` checks them against the catalogue, so an unknown wave or an
    out-of-range parameter is an error, as other fields are.
- **Voice paths** (`synth.voice_field`): `"op3.wave"`, `"op3.amount"`, `"op3.eg_shift"`,
  `"op3.tx81z.fine"` and so on join `"op3.level"`. They're stored in the extension rather than
  in a byte of the 156.
  - Because they're on the same path system, the menus, MIDI learn, `show_midi_edits`
    and `modmatrix` targets reach them with little new code.
  - **The only modulation target among them is a blend's amount**, and modulation
    moves its offset (§2.2), not the stored amount. Each of the others is refused as a
    target, for its own reason:
    - a table's parameter rebuilds a table;
    - the frequency fields are taken at note-on;
    - EG shift isn't meant to move while a note plays.
- **`synth.voice_load(tg, voice, ext)`** is the one place a voice gets into a TG. With no
  `ext` it resets the extension (§4.3). `synth.voice(tg)` returns both parts. Everything that
  copies a voice from one TG to another goes through these, so nothing copies half a
  voice. That includes unison, performance copy and checkpoints.

### 6.2 Performances

- A TG's entry gains `ops`. It's written only when some operator has an extension,
  and lists only those operators. It uses the same field names as a voice table's
  operators:

  ```lua
  ops = { [3] = { wave = "odd", amount = 40, amount_velocity = 5 },
          [5] = { wave = "W5", eg_shift = 24 } },
  ```

- **Old performances load unchanged.**
- **New performances in old firmware** load with a warning ("ops (not a setting)")
  and play as DX7 voices. That's a graceful degradation, since `perf.lua` already treats an
  unknown field as a warning.
- **A bug to fix along the way:** `voice_data` given as a voice table is turned into hex
  (`perf.lua`), which would drop its extension. Its extension fields must move to the
  TG's `ops` when that happens. Extension fields in both places is an error, reported
  like any other.

### 6.3 Voice banks: sidecar files

.syx banks can't carry the extension, and they should stay plain DX7, readable by every
other tool. So:

- **A bank `000005_mybank.syx` may have a sidecar, `000005_mybank.ops.lua`.** It
  returns the extensions of the voices that have one, by voice number:

  ```lua
  return { [3] = { [1] = { wave = "W5" }, [2] = { wave = "odd", amount = 40 } },
           [17] = { ... } }
  ```

- **A program change** loads the DX7 voice, which resets the extension, and then applies
  the sidecar's entry, if there is one.
- **Saving a voice into a user bank** writes both files. If it can't write the sidecar,
  it says so, and doesn't drop the extension silently.
- **A .syx copied on its own** (FTP, or a bank sent as SysEx) plays as plain DX7. That's
  the expected result, not a fault.
- The sidecar is Lua, so it's readable and editable by hand. [`voices.lua`](../src/cores/dexed/lua/voices.lua) scans for it
  with the bank, and a sidecar without its bank is ignored, with a log line.

### 6.4 Menus, scripts, checkpoints

- **The operator page** gets "Wave" after "Level". When the wave has parameters, their
  items follow it ("Amount", "Amt Vel", "Centre", "Width"). The catalogue gives the
  names and ranges, so a script's wave gets its items too.
  - Then "Freq Sys" (DX7, TX81Z ratio, TX81Z fixed). In a TX81Z mode, its coarse, FINE
    and range replace the DX7's frequency items.
  - Then "EG Shift".
- **Scripts:**
  - `synth.set_wave(tg, op, "odd", { amount = 40 })` and `synth.wave(tg, op)`;
  - `synth.amount_offset(tg, op, x)`, for modulation (§2.2);
  - `waves.define(name, fn, params)`;
  - an action for bindings, so a button or CC can step an operator's wave.
- **Checkpoints and the full reset** keep or restore the extension with the voice.
  `reset` returns every operator to its defaults.
- **A voice "changed" check, or a compare, must include the extension.** Two voices
  with the same 156 bytes but different extensions are different voices.

## 7. SysEx

The DX7's formats can't be extended without breaking other gear, and borrowing an
unused group of Yamaha's parameter-change (F0 43 1n gg …) risks a collision with real
Yamaha units on the same chain. So the extension uses MiniDexed's own messages. They
follow the script upload's header, **F0 7D 4D 44** (non-commercial ID 7D, then "MD").
Its commands are 1–6 and 7F; these take 10–13:

| Message | Bytes |
|---|---|
| Voice extension (a dump) | `F0 7D 4D 44 10 0n vv <78 bytes> cs F7` (87 bytes; format 1: 54, 63) |
| Operator parameter change | `F0 7D 4D 44 11 0n op ff xx F7` (op 0–5 is OP1–OP6; ff 0–12 is §5's byte; xx the value) |
| Extension request | `F0 7D 4D 44 12 0n F7` (the reply is a 10) |
| Bank extension (32 voices) | `F0 7D 4D 44 13 0n vv <32 × 78 bytes> cs F7` (2505 bytes, within the DX7 bank dump's 4104; format 1: 1737) |

- **The channel:** n is the MIDI channel, and the message reaches every TG on it, as a
  DX7 voice dump does. vv is the format version and cs a DX7-style checksum.
- **The order rule.** A DX7 voice dump resets the extension, and an extension message
  applies to the voice the TG has. So the rule is: **the DX7 dump first, then the
  extension.**
  - A librarian that records the stream and plays it back in order gets the full voice.
  - A plain DX7 dump that comes later rightly makes it a DX7 voice again.
- **Dumps out:** a voice dump request is answered with the DX7 dump. When the voice has
  an extension, a 10 follows it. Bank dumps work the same way, followed by a 13. Other
  gear ignores the 7D messages.
- **Dispatch:** [`midi.lua`](../src/lua/midi.lua) sends F0 7D 4D 44 to [`scripts.lua`](../src/lua/scripts.lua) today. Commands 10–13 go
  to the waves code instead, even when `lua.script_sysex` is off. They change a voice,
  not the code that runs.
- **For editors**, [`docs/`](../docs/) describes the format. Since it's our own, it's also offered
  as a small Lua table (`synth.ExtSysEx`) that a host tool can read.

## 8. Performance: budgets and measurements

The estimates made for planning, with what the Pi 4 measured ([`tests/hw/load.sh`](../tests/hw/load.sh),
16 TGs × 32 voices, effects on; the peak chunk against its budget, 47% before this
work). The mki and opl engines: 84% with every operator on W1 or on W8 (mki), 91% and
89% (opl); the waves cost them nothing, those engines were already scalar where msfa is
NEON.

| Operator kernel | Estimated cost against the sine's | Notes |
|---|---|---|
| W1 | 1× | today's kernel, unchanged; measured: 48% peak |
| W2–W8 | about 1.1–1.3× | a few vector instructions; measured: 60% peak on W5, 64% on W8 |
| blends | about 1.5–2× | measured: 1.3–1.4× the sine's kernel, feedback 1.4×; 78–87% peak with every operator on one |
| tables | about 2–3× | measured: 1.15× the sine's kernel, feedback 1×; 62% peak with every operator on one table, 74% with 32 different tables |

- **Only operators that use a wave pay for it**, and the operator kernels are part of a
  voice's cost, not all of it (the envelopes, LFO and mixing aren't affected).
- **The gate for each engine step:** the worst case is every operator of every voice on
  the dearest wave of that step. It must stay inside the Pi 4's budget at the default
  TG count. If it doesn't:
  - the docs state the polyphony it reaches;
  - [`cpuguard.lua`](../src/lua/cpuguard.lua) stays the safety net (it halves voices when chunks run late);
  - the kernel gets optimised before the step is done. Nothing gets silently slower.
- **Code size:** each template kernel is a few hundred bytes. Ten or so of them are fine
  for the instruction cache. Avoid one kernel per (wave × feedback × add) combination
  where a runtime argument does the job.

## 9. Still open, and later

In [`open.md`](open.md); the longer morphs that follow from §2.6 are designed in [`synth.md`](synth.md).
