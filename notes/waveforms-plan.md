# Operator waveforms and TX81Z operator features: a plan

The goal is to give each of a voice's 6 operators a waveform other than the sine:

- the TX81Z's 8 waveforms (W1–W8);
- three **harmonic blends** with an amount: even, odd and rich;
- **harmonic tables** built from a list of harmonics: all-harmonic and odd-harmonic
  series, an even series, an FS1R-style resonance, and any a script defines.

The same change adds the TX81Z's other per-operator features (§2.4), so that the voice
format is extended once:

- its frequency system: the ratio table, FINE, and the fixed-frequency ranges;
- EG shift.

W1, with every new feature off, is today's operator. A voice with every operator set
that way renders exactly as today, sample for sample. DX7 voices, banks and SysEx are
unchanged.

Steps 1–9 (§9) are done. (This plan replaces
`algorithms-plan.md`, which is shelved.)

The earlier version of this plan covered W1–W8 only. Its engine work (§4.1, §4.3) stands.
The storage and control sections (§5–§7) are new. They change three things in it:

- the 3-bit packed native API becomes one call per operator, with parameters;
- performances carry an `ops` table, with the voice table's field names, not a list of
  numbers;
- the claim that "a bank of Lua voice tables carries the waves" was wrong. No such bank
  exists: banks are .syx only. Sidecar files (§6.3) take its place.

**Decided** (after the first draft):

- **A blend's amount responds to velocity**, with a sensitivity per operator.
  Scripts modulate it further, on top of that.
- **Harmonic tables stop at 16 harmonics**, for scripts' waves too. The built-in
  waves default to 8.
- **The even series includes the fundamental.**
- **"all" uses a geometric slope**, r^(k−1), like the other series. A sawtooth-like
  1/k wave is a two-line `waves.define`, given as the docs' example.
- **The TX81Z's frequency system and EG shift are part of this extension (version 1)**,
  not a later version 2.

## 1. Recommendations in short

1. **Three tiers, with one engine interface.** Each operator has a wave id and two
   parameter bytes, `(wave, p1, p2)`, whatever the tier:

   | Tier | Waves | How they're made | Can the shape be modulated? |
   |---|---|---|---|
   | Shaped sines | W1–W8 | computed: the sine with a few cheap steps | no (no parameters) |
   | Harmonic blends | even, odd, rich | computed: from sin p and cos p | yes: the amount, per block |
   | Harmonic tables | all, odd, even series, res, script-defined | a table built on the main core from a list of harmonic amplitudes | no: a new table per change |

2. **One wave catalogue in Lua (`waves.lua`) is the single source of truth.** It lists
   each wave's id, name, parameters and ranges, and for tables, the function that gives
   its harmonics. Menus, validation, SysEx, performances, docs and tests all read it, as
   they read `voices.lua`'s field lists today.
3. **Every voice's waves and TX81Z features live in a small "operator extension"
   block next to the DX7's 156 bytes** (§5). It's never inside them. Everywhere a voice goes, the block goes with it
   or is explicitly reset.
4. **Names in text and numbers on the wire.** Lua files and performances store wave
   names (`"odd"`), which survive renumbering and read well. SysEx and the native API use
   ids. Ids are never reused or renumbered.
5. **Modulation never edits the voice.** Velocity and scripts move a blend's amount
   through an offset that's applied as it plays. The stored amount stays as saved, so
   modulating doesn't mark the voice as edited.
6. **The order is:** engine plumbing, then W1–W8, then the TX81Z frequency and EG
   shift, then storage, then blends, then tables, then SysEx. The whole storage format
   (§5) is settled before anything ships, so saved files never need converting.
   Measure the Pi load after each engine step.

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
    - It's the target `"op3.amount"` for `modmatrix.lua`, so the mod wheel,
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

**The amplitude formulas live in Lua**, in `waves.lua`. The engine only turns a list of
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
  - **How it's computed** (built in step 3, checked against the sources below):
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
  - `tests/host/tx81z` pins all of this.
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
  "reverb" (a release setting). They aren't in this plan, but the format leaves room
  (§5).

### 2.5 Noise (p1: the amount, p2: the width; added after step 9)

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
  narrow, the sine wavering; wide, a plain noise. `tests/host/waves` and
  `tests/lua/waves.lua` check it (x² has no line at twice the frequency).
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
- **Engines other than msfa** (§4.2): mki and opl get W1–W8, as the plan had them.
  Blends and tables are msfa-only at first. On mki and opl they play as a sine, with
  one log line per voice load.

## 4. The engine (C++, `src/patches/synth-dexed-waves.diff`)

The steps below were first separate patches (`synth-dexed-ops`, `-waves`, `-tx81z`,
`-blends`, `-tables`, `-logwaves`, `-noise`). They are now one, `synth-dexed-waves.diff`,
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
    they need no tables of their own (as built in step 2);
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
  | `md_op_ext (tg, op, bytes)` | sets one operator's 9 extension bytes (§5); each is held to its range |
  | `md_op_ext_get (tg, op, bytes)` | reads them |
  | `md_op_ext_max (field)` | a byte's largest value (0 past them), for Lua's schema to check against |
  | `md_op_amount_offset (tg, op, x)` | the modulation offset of §2.2 (−99 to 99) |
  | `md_wave_table (slot, amps, phases, n, size)` | builds table `slot` from n harmonics; on the main core |
  | `md_wave_table_free (slot)` | lets a slot go (§4.4) |

- **A DX7 voice loaded into a TG resets its whole extension:** W1, the DX7
  frequency, no EG shift and a zero offset. That's `CMiniDexed::LoadVoice`,
  under every path: program changes, voice dumps and a performance's voice data. Lua then
  applies the extension if the source carries it (§6). This is the rule that keeps every
  existing path compatible.

### 4.4 The table cache

- **Slots:** tables live in a fixed set of slots, at first 32 × 8 KB = 256 KB.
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

A voice is now **the DX7's 156 bytes plus an extension of 55 bytes**: a format version
(1), then 9 bytes per operator, OP1 first.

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

- **Every byte is 7-bit**, so the block goes into SysEx unchanged.
- **It's in operator order, OP1 first**, unlike the DX7's OP6-first bytes, because
  that's how people number them.
- **One schema, in `voices.lua`.** The fields are a list in `voices.lua`, like its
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

- **`waves.lua`** holds the catalogue (§1): for each wave, its id, name, parameter names,
  ranges and defaults, and for tables, the harmonics function.
  - It also has `waves.define` for scripts.
  - Its entries go with their script (`hooks.on_release`), as other registrations do.
- **Voice tables** (`patch.lua`): an operator gains optional fields. A missing field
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
- **Voice paths** (`synth.voice_field`): `"op3.wave"`, `"op3.amount"`,
  `"op3.eg_shift"`, `"op3.tx81z.fine"` and so on join `"op3.level"`. They're stored in the extension rather than in a byte of the 156.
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
- The sidecar is Lua, so it's readable and editable by hand. `voices.lua` scans for it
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
| Voice extension (a dump) | `F0 7D 4D 44 10 0n vv <54 bytes> cs F7` (63 bytes) |
| Operator parameter change | `F0 7D 4D 44 11 0n op ff xx F7` (op 0–5 is OP1–OP6; ff 0–8 is §5's byte; xx the value) |
| Extension request | `F0 7D 4D 44 12 0n F7` (the reply is a 10) |
| Bank extension (32 voices) | `F0 7D 4D 44 13 0n vv <32 × 54 bytes> cs F7` (1737 bytes, within the DX7 bank dump's 4104) |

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
- **Dispatch:** `midi.lua` sends F0 7D 4D 44 to `scripts.lua` today. Commands 10–13 go
  to the waves code instead, even when `lua.script_sysex` is off. They change a voice,
  not the code that runs.
- **For editors**, `docs/` describes the format. Since it's our own, it's also offered
  as a small Lua table (`synth.ExtSysEx`) that a host tool can read.

## 8. Performance: budgets and measurements

The estimates made for planning, with what the Pi 4 measured (`tests/hw/load.sh`,
16 TGs × 32 voices, effects on; the peak chunk against its budget, 47% before this
work). Step 8 has the mki and opl engines' figures.

| Operator kernel | Estimated cost against the sine's | Notes |
|---|---|---|
| W1 | 1× | today's kernel, unchanged; measured: 48% peak |
| W2–W8 | about 1.1–1.3× | a few vector instructions; measured (step 2): 60% peak on W5, 64% on W8 |
| blends | about 1.5–2× | measured (step 5): 1.3–1.4× the sine's kernel, feedback 1.4×; 78–87% peak with every operator on one |
| tables | about 2–3× | measured (step 6): 1.15× the sine's kernel, feedback 1×; 62% peak with every operator on one table, 74% with 32 different tables |

- **Only operators that use a wave pay for it**, and the operator kernels are part of a
  voice's cost, not all of it (the envelopes, LFO and mixing aren't affected).
- **The gate for each engine step:** the worst case is every operator of every voice on
  the dearest wave of that step. It must stay inside the Pi 4's budget at the default
  TG count. If it doesn't:
  - the docs state the polyphony it reaches;
  - `cpuguard.lua` stays the safety net (it halves voices when chunks run late);
  - the kernel gets optimised before the step is done. Nothing gets silently slower.
- **Code size:** each template kernel is a few hundred bytes. Ten or so of them are fine
  for the instruction cache. Avoid one kernel per (wave × feedback × add) combination
  where a runtime argument does the job.

## 9. Steps, each tested and committed

1. **Engine plumbing (done):** the whole extension in `Dexed`, `FmOpParams`, the native
   API, and the reset on a DX7 voice load. Nothing changes the sound yet.
   - Every existing QEMU hash must be unchanged.
   - **What was built:**
     - `Dexed` keeps the 6 extensions, OP1 first, and the amount offsets.
     - Each `Dx7Note` points at them. It works out its amounts from velocity at
       note-on and at a voice edit (the formula of §2.2), and at each block it puts
       the wave and amount into `FmOpParams`.
     - The adapter takes its lock for `setOpExt`, so a block never sees half an
       operator's bytes.
     - `CMiniDexed::LoadVoice` resets the extension.
     - `tests/lua/opext.lua` checks the ranges, the clamping, the reset and that notes
       still play.
2. **W1–W8 on msfa (done):** the template kernels. The feedback path needed no tables:
   it applies the steps to the sine table's lookup.
   - **What was built:**
     - `synth-dexed-waves.diff` adds `FmOpKernel::compute_wave` and
       `compute_fb_wave`, which `EngineMsfa` calls with each operator's wave.
     - W1, and waves this step doesn't cover, go to the unchanged sine kernels. That
       makes W1 identical by construction.
     - W2–W8 are a template per wave: a 4-wide NEON kernel on the Pi and in QEMU, a
       C kernel elsewhere, and a C feedback kernel everywhere.
   - **Host test** (`tests/host/waves`): the C kernels against the shapes computed
     there, as a carrier, modulated, and with feedback 1–7.
     - W1 and the waves not covered are the sine's kernels, sample for sample.
     - The kernels are within 1e-5 of the shapes, and within 1e-2 with feedback.
   - **In QEMU** (`tests/lua/waves.lua`, through the test native
     `md_test_op_kernel`): the NEON kernels are within 4.2e-5 of the shapes, the
     silent halves are exactly 0, waves past W8 play the sine, and a voice on each
     wave plays.
   - The reference is written in C++ (host) and in Lua (QEMU) rather than Python.
   - **The Pi 4 load gate** (`tests/hw/load.sh -w WAVE`, 16 TGs × 32 notes, every
     effect on, every operator of every voice on the wave): the peak chunk is 48% of
     its budget on W1, 60% on W5 and 64% on W8 (the dearest: twice the rate, absolute
     value and squared). All are within budget.
     - That's 1.25–1.34 times the whole chunk, more than §8's estimate for the kernel
       alone.
     - The new kernel is a plain 4-wide loop. Unrolling it as `neon_fm_kernel` is (12
       at a time) is the first thing to try if the margin is ever needed.
   - **Still to do by ear:** a W3/W4 carrier's release (the DC click) and aliasing on
     high notes. That needs someone listening, and step 4's menus make it easy.
   - **On the Pi:** the load gate (§8), and by ear, a W3/W4 carrier's release (for the
     DC click).
3. **The TX81Z frequency and EG shift (done)**, in `Dx7Note` (all engines), as
   `synth-dexed-tx81z.diff`. It adds `tx81z_freq` and `Dx7Note::opFreq` (at note-on and
   at a voice edit), `eg_shift_level` per block, and `Env::setLevel` for the release.
   The check against the sources is in §2.4. Planned:
   - First, check ymfm's tables against the TX81Z manual.
   - **Host test:** every ratio, FINE step and fixed frequency against the reference
     table; EG shift's level curve at each setting, and a shifted carrier's release
     reaching silence.
   - In-kernel: a voice with each feature renders, and its default is bit-identical.
4. **Lua storage and control (done).** What was built:
   - `waves.lua`: the catalogue (W1–W8 so far), and the TX81Z's ratios and fixed
     frequencies in Lua, with the nearest-DX7 search.
   - `voices.ExtFields`: the extension's schema. Its rows join `voices.OpField`, so
     `"op3.wave"`, `"op3.tx81z.coarse"`, `"op3.eg_shift"` and so on are voice paths
     (`synth.voice_get/set`, targets, MIDI learn). They hold the stored byte (EG shift
     0–3).
   - `patch.lua`: an operator's `wave`, `amount_velocity`, `tx81z = { mode, coarse,
     fine, range }` and `eg_shift` (dB); `from_table` returns the voice and its
     extension, `to_table(voice, ext)` and `patch.get/set` carry it, and
     `ops_from_ext`/`ops_to_ext` give a performance's form.
   - `synth.voice_load(tg, voice, ext)`, `synth.voice_ext(tg)` and `synth.op_ext`.
     Setting a TX81Z frequency writes the nearest DX7 mode, coarse and fine into the
     voice (measured: every ratio within 0.44%, every fixed frequency the DX7 can
     reach within 1.15%, half a DX7 step).
   - Performances: the TG's `ops` setting, applied after `voice_data`; a voice table's
     extension moves to `ops` (with a warning if `ops` has one too). `perf.serialize`
     wrote any table value as a group of settings; it now marks groups.
   - Checkpoints keep it (through the performance), and unison copies it.
   - The operator menu: Wave after Output Level; Freq System, TX Coarse, TX Fine (both
     showing the ratio or Hz), TX Range and EG Shift after Osc Mode.
   - `tests/lua/opstore.lua` covers the rest of this list.
   - **Different from the plan:**
     - The TX81Z items are always on the operator page, after the DX7's, rather than
       replacing them in a TX81Z mode. The menus have no items that come and go.
     - The wave's parameters are the paths `op3.p1` and `op3.p2`; the named paths
       (`op3.amount`) come with the blends in step 5, as do `synth.set_wave` and the
       amount's modulation target.
     - The extension's fields are voice targets like the DX7's (a CC edits them, as it
       edits a coarse). Only modulation (step 5's offset) is limited to the amount.
     - Storing a voice into a bank keeps only its DX7 bytes until the sidecars (step
       6).
   Planned:
   - `waves.lua`, the extension schema in `voices.lua`, `patch.lua`, the voice paths,
     `synth.voice_load`'s extension, and the nearest-DX7 write-back (§2.4);
   - performances and the `voice_data` fix (§6.2);
   - checkpoints and the menus.
   - **In-kernel tests:** round trips of a voice table, a performance and a checkpoint;
     a .syx program change resets the extension; out-of-range values are refused; old
     performances still match their expected output; a TX81Z-frequency voice saved
     without its extension plays near its pitch.
5. **Blends on msfa (done)**, as `synth-dexed-blends.diff`:
   - **One kernel for all three.** Each blend is y = s (A + B c + C s²), with s = sin p
     and c = cos p, and A, B and C worked out per block from the amount and its scale
     (§2.2). Amount 0 runs the W1 kernel.
     - **NEON:** the sine kernel's x (the distance from the peak in a half cycle)
       gives both: |s| = cos(πx/2), its polynomial, and c = −sign(s)·sin(πx/2), an
       odd polynomial in the same x² (fitted, within 6e-7). So y = sign(s)·|s|(A +
       C s²) − B·|s|·sin(πx/2): one sign to apply, and the odd term only for even
       and rich.
     - **Feedback and the C kernels** are integer (Q24) from `Sin::lookup`, twice for
       even and rich. Feedback is a chain of dependent samples, so latency counts:
       the first version's float conversions made it 3.3 µs a block, the integer one
       2.2 µs.
   - **The scale table** (1 / the peak, 3 × 100 floats) is a constant made by
     `tools/blend-scale.py`, so nothing is computed at start-up.
   - **Velocity and the offset** were already in step 1's `initAmounts` and
     `compute`; the host test now checks them.
   - **Modulation:** six curve targets, `op1.amount` to `op6.amount` (per TG, −99 to
     99), set the TG's offset, so `modmatrix` routes, LFOs and scripts' curves move it.
     Their setting is 0, and a stopped curve puts the offset back to 0. Scripts can
     also call `synth.amount_offset(tg, op, x)`.
   - **Lua:** `waves.lua` has even, odd and rich, each with `amount` (default 99 in a
     voice table, so `wave = "odd"` alone sounds odd). `"op3.amount"` is a voice path
     (it edits the stored amount; the curve target of the same name moves the
     offset). The operator menu has Amount and Amt Vel Sens after Wave.
   - **Tests:** `tests/host/waves` checks each blend at four amounts against its shape
     (within 2e-5), as a carrier, modulated and with feedback, and its DFT: harmonics 2
     and 3 at the amount's ratios (within 2e-5), nothing above the 3rd (below 1e-6).
     Its feedback check now takes each step from the kernel's own last samples: with
     a strong feedback the loop is chaotic, and two runs drift apart.
     `tests/host/tx81z` checks that notes whose amounts come out the same (velocity,
     sensitivity, offset, the 0–99 limit) render the same, sample for sample.
     `tests/lua/waves.lua` checks the NEON kernels and the curve target.
   - **The load gate** (Pi 4, 16 TGs × 32 notes, every operator on the wave at
     amount 70, effects on; peak of the budget): W1 48%, W8 64%, odd 78%, even 86%,
     rich 87%. All pass, but the blends leave the least margin of any wave.
     `load.sh -k` times each kernel a block (with the call from Lua): W1 1.10 µs,
     W8 1.32, even and rich 1.52, odd 1.39; feedback W1 1.57, W8 1.40, blends
     2.2.
   Planned:
   - The host test checks the harmonic content with an FFT: only harmonics 1–3, at the
     expected ratios.
   - In-kernel: velocity moves a note's amount as §2.2 says; modulation leaves the
     stored voice unchanged.
   - The load gate.
6. **Harmonic tables on msfa (done)**, as `synth-dexed-tables.diff`, and the bank
   sidecars:
   - **The engine:** `FmOpKernel::build_table(slot, amps, phases, n)` makes one cycle of
     1024 points in the sine table's form (a delta, then the value; Q24), scaled to a
     peak of 1, into one of 32 static slots (256 KB). `Dexed` keeps a slot per operator
     (`setOpTable`; -1 none, and a voice load sets -1), each note puts the slot's table
     into `FmOpParams` when the wave is 16 or more, and `compute_wave`/`compute_fb_wave`
     run the table kernel, a scalar loop as `Sin::lookup` (NEON can't gather). A table
     wave without a table plays the sine, sample for sample.
   - **Freeing needs no wait:** the chunk's rendering holds the TG's lock, and
     `setOpTable` takes it, so once an operator has let a slot go no block reads it.
     `md_wave_table` refuses a slot any operator of any TG plays, so a played table is
     never rewritten.
   - **The natives:** `md_wave_table`, `md_wave_table_slots`, `md_op_table`,
     `md_op_table_get`; the test kernels take a slot.
   - **`waves.lua`:** the table waves `all`, `odds`, `evens` (16–18: slope 0–99,
     default 50; count 1–16, the highest harmonic, default 8) and `res` (19: centre
     1–16, default 4; width 1–99 in tenths of a harmonic, default 20). Parameters may
     have a `min`. `waves.assign(tg, op, ext)`, which `synth.lua` calls whenever it
     sets an extension, gives the operator the slot of its wave and parameters: one
     already built (shared), else a slot never used, else the one unused longest that
     no operator plays. With every slot played the operator plays a sine, logged once.
   - **`waves.define(name, harmonics, params, label)`** (ids 64–127): defining again
     keeps the id and rebuilds for the operators on it; the wave goes with its script
     (`hooks.on_release`), its operators then playing a sine.
   - **`synth.set_wave(tg, op, wave, params)` and `synth.wave(tg, op)`.**
   - **The menus:** the operator page's Amount item became the wave's P1 and P2 items,
     named and ranged as the wave's parameters ("Slope", "Count"; "Amount" for a
     blend), and Wave steps through the catalogue's waves rather than every id.
   - **Sidecars (§6.3):** `voices.load` finds `NNN_name.ops.lua` beside its bank (a
     sidecar of another name, or without a bank, is logged and ignored); it is read when
     first asked for (`voices.get_ext`), and an entry that is not valid is logged and
     left out. A program change loads a voice's entry; `synth.store_voice` writes the
     voice's extension into its bank's sidecar (and takes it out for a voice without
     one, removing the file with the last), saying so if it can't.
   - **Tests:** the host test builds four tables (a slope, odd harmonics with phases,
     the 3rd alone, 16 equal) and checks each as a carrier, modulated, with feedback,
     and by DFT (its harmonics at their amplitudes, no others), and the builder's
     refusals; `tests/host/tx81z` checks a note on a table wave. `tests/lua/wavetables.lua`
     checks the same on the NEON build, the catalogue's harmonics, the cache (sharing,
     a played slot never rebuilt, a voice load, every slot played, least recently used),
     `waves.define` and its release, voice tables and a note on each wave.
     `tests/lua/sidecar.lua`: a round trip through `voices.store` and a reload, entries
     taken out, sidecars without their bank, entries not valid, and through
     `synth.store_voice` and a program change.
   - **Different from the plan:** no "wait a block" before a slot is reused (the lock
     does it); the series' count is the highest harmonic, not the number of terms, so
     that no table goes past the 16th; the scripts' waves are table waves only.
   - **The load gate** (Pi 4, 16 TGs × 32 notes, effects on; peak of the budget): every
     operator on `all` (one table) 62%; every operator on `res` with 32 different
     tables, every slot in play (`load.sh -T`), 74%. Both pass; the cache's misses cost
     about 12 points, and the blends (87%) stay the dearest case. `load.sh -k`: the
     table kernel 1.41 µs a block (as W5), with feedback 1.68 µs (as the sine's).
   - **A bug the Pi found:** `md_wave_table` first checked every TG up to
     `CConfig::AllToneGenerators`, but only the active ones are ever made: with 16 of
     32 active it read pointers never set. QEMU had them zeroed. It checks the active
     TGs only.
7. **SysEx (done)** (§7): the four messages and dumps out.
   - **Built:**
     - `synth.lua` builds and applies the messages: `ext_dump`, `ext_stride` (the
       checks), `sysex_ext_load`, `sysex_ext_param` and `sysex_bank_ext`.
     - `midi.lua` gives 10–13 to the TGs on the channel in byte 5, as it does a DX7
       dump, and the rest of F0 7D 4D 44 to `scripts.lua` as before. They pass the
       `midi.in` hooks first, as a DX7 dump does, and `lua.script_sysex` off doesn't
       stop them.
     - A DX7 voice request, a voice parameter request and the dump on a program
       change (`midi.auto_voice_dump_on_pc`) send a 10 after the DX7 dump when the
       voice has an extension. A 12 is always answered, with zeros for a DX7 voice.
     - A refused message (checksum, length, format 0, an operator or byte out of
       range) changes nothing and is logged, as the DX7's are.
   - **Changed from the plan:**
     - **A 13 goes with the bank last received over SysEx** in this boot: a DX7
       bank dump is saved as a new bank, so that's the one it follows. With none, it
       is logged and dropped. It writes the bank's sidecar (`voices.set_ops`).
     - **No 13 goes out:** MiniDexed doesn't answer DX7 bank requests, so there's no
       bank dump for it to follow.
     - **A newer format is read by its length:** the bytes an operator takes are
       (length − 9) / 6 (or / 192 for a bank). The format number must be at least
       1, and format 1 must have exactly 9.
     - The table for host tools is `synth.ExtSysEx`, beside the code that uses it.
   - **Tests:** `tests/lua/extsysex.lua`: the DX7 dump then a 10, the reverse order
     (reset), the channel, 11 and its refusals, 12 and its reply, the DX7 dump
     request with and without an extension, the bad 10s, a newer format, script
     SysEx off, and a DX7 bank then a 13 (and a 13 before any bank).
8. **mki and opl (done):** W1–W8 in the log domain, including mki's 2- and 3-operator
   loops, and the sine fallback for the other waves. (The TX81Z frequency and EG shift
   already work there, from step 3.) As `synth-dexed-logwaves.diff`.
   - **Built:**
     - Each engine has a template `mkiWave<W>`/`oplWave<W>` doing the four steps on
       its own log sine (§4.2), and kernels for each wave (plain, modulated, feedback),
       picked once per operator per block.
     - mki's loops for algorithms 4 and 6 take each operator's wave through one
       function pointer per operator (`compute_fbn_wave`). When every operator in the
       loop plays the sine, the original `compute_fb2`/`compute_fb3` run unchanged.
     - W1 runs the engines' code unchanged, and so do the blends and tables, which
       play the sine there.
     - Squaring doubles the log, which can pass the exp table's range. It is clamped
       to silence (13 octaves down on mki, 12 on opl) instead of wrapping round.
     - `EngineMkI::wave` and `EngineOpl::wave` give one sample, for the test.
   - **Tests:** `tests/host/logwaves`:
     - each wave's shape against the ideal one: within 0.13% of the peak on mki
       (4096 points a cycle) and 0.5% on opl (1024);
     - halving at 6 dB down, and silence near the bottom (no wrap);
     - the sine for the other waves;
     - each kernel matches `wave` sample for sample: plain, modulated, added to a bus,
       and with feedback 1–7;
     - mki's 2- and 3-operator loops through `render`, against the loop computed in
       the test.
   - **Pi 4 load** (`tests/hw/load.sh -e ENGINE [-w W8]`, 16 TGs × 32 notes, effects
     on): mki 84% with every operator on W1 and 84% on W8; opl 91% on W1 and 89% on
     W8. The waves cost nothing: W8's silent half skips the lookup. The two engines
     were already this dear before, being scalar where msfa is NEON.
9. **Docs (done):**
   - `docs/using_lua.md`, "Operator waves": the waves and their parameters, the engines
     that play them, `synth.set_wave`, `wave` and the extension's voice fields; an
     example script that defines a 1/k "saw" wave, and one that moves an amount with
     the mod wheel (both run in QEMU as written);
   - `docs/configuring.md`: the performance's `ops` field, `engine.type`'s waves, the
     bank sidecars, and the SysEx format (the messages, the 9 bytes, the order rule).

**Estimates:**
- Step 1: half a day.
- Step 2: a day.
- Step 3: a day, including the check against the manual.
- Step 4: one to one and a half days.
- Step 5: a day.
- Step 6: one to two days.
- Step 7: half a day.
- Step 8: half a day to a day.
- Step 9: half a day.

The total is roughly 7–9 days.

**Order and dependencies.**
- Steps 1–4 deliver the TX81Z operator (waves, frequency, EG shift) end to end, with
  the final storage format. That's the natural point to stop and report.
- Steps 5 and 6 are independent of each other.
- Step 7 needs step 4's format, but not steps 5 and 6.

## 10. Still open

- **The TX81Z's EG shift at release, and its fixed mode for the 0.5 multiples:** we
  haven't found sources for either (§2.4). Ours are deliberate choices, which a real
  TX81Z could settle.
- **Whether the amount's velocity response feels right as a straight line**, or wants
  a curve. That's a one-line change in the engine's amount table, so step 5 decides it
  by playing.
- **Is 32 slots the right table cache on a Pi 3 at 8 TGs?** Step 6 measured a Pi 4
  only.

## 11. Later, not in this plan

- **More of the TX81Z's ACED**, such as its "reverb" release setting, as format
  version 2, if wanted.
- **Tables chosen per octave** (mipmaps), if aliasing turns out to matter.
- **Importing TX81Z voices** (VCED + ACED, 4 operators) into 6: possible for a few
  algorithms, as a converter in `tools/`.
- **FS1R-style formant ("frmt") operators** and their unvoiced noise: a different
  synthesis, not a wave.
