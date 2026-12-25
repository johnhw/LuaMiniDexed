# The synth beyond the DX7

What the engine has that a DX7 has not, how each part is built, and the design of the one
part still to build (the table modes, at the end). The user's side is in
`docs/configuring.md` and `docs/using_lua.md`; the operator waves have their own note,
`waves.md`; what it all costs is in `performance.md`.

## The rules

- **With a feature unused, the output is the DX7's, bit for bit**, and no slower:
  `performance.md` has the rule and how it is checked.
- It keeps to FM and the DX7's heritage. The filters and the CZ-styled waves are the
  exceptions.
- A new voice field goes in the operator extension (`waves.md` §5), never in the DX7's 156
  bytes, and travels with the voice everywhere: performances, SysEx, menus, the editor.
- What a mode costs is chosen once a block, not tested once a sample.

## From the DX7II and TX802

Format 2 of the extension: 13 bytes an operator, with the voice's own in OP1's block.
`tests/host/dx7ii` checks each against the DX7.

- **`random_pitch`** (0-7): each note detuned at random, up to 1.2 cents a step. The note's
  pitch offset carries it, so it costs nothing a sample.
- **`pitch_eg_range`** (8, 2, 1 or half an octave) and **`pitch_eg_velocity`**. The DX7's
  range is already 8 octaves, so there is no wider one.
- **`key_curve`** (1-16): an operator's level over the keys, in place of the two curves round
  a breakpoint. A 128-entry table applied at note-on. Scripts define the curves
  (`synth.key_curve`), and they can change while playing: the user chose scripts over a file.

## Algorithms of your own (33-128)

`algorithms.define` takes a graph; `algorithms.compile` makes a program of it: steps in any
order, up to six sums held, an operator heard and modulating at once, and feedback loops
through 1-6 operators. (`synth-dexed-extalg.diff`; `docs/using_lua.md`.)

- **One way to play them:** every script's algorithm is such a program. The DX7's 32 stay
  the engine's own table; the test is the algorithm's number.
- A bank, which has only 0-31, keeps the definition's `dx7` fallback. A number no script has
  defined plays as algorithm 1. The mki and opl engines play them with msfa's operators.
- **A loop costs more** because it is one chain of dependent steps, a sample at a time.
  Loops on the sine with no input from outside are computed ahead, four notes at once;
  others are done note by note.
- **Redefined while it plays:** there is one copy and a version count. A reader copies the
  program whole or tries again, and each note keeps its copy for the block.
- `tests/host/extalg` holds the DX7's 32, compiled this way, to the engine's samples.

## Modulation

- **`op1.gain` to `op6.gain`** are audio-rate targets, a gain offset in 0.75 dB steps: the
  second LFO the DX7 lacks, or an operator's own tremolo or envelope.
- `key_sync` restarts a matrix LFO at a note-on. All a TG's notes share a curve, as a DX7
  voice's share its LFO.
- **`examples/scripts/dx7eg.lua`** plays the DX7's envelopes from Lua through those gains. Its
  arithmetic is the engine's exactly (`tests/host/dx7eg`). As heard it is within 0.2 dB on
  average and 0.55 dB at worst after the first 30 ms, but up to 2.8 dB off inside an attack's
  first block. A note-on takes 0.7-0.9 ms on a Pi 4.
- `examples/scripts/lfos.lua` uses five LFOs at once.

## The TG filters

`filter.mode`: `classic`, `svf` (two poles: low, band, high, notch) or `ladder` (four, with
the tap at 1-4 poles), with `filter.drive`. One a TG, never one a voice.
(`synth-dexed-filters.diff`; `tests/host/filters`.)

- Both are trapezoidal filters solved in closed form, one square root a sample. They cost
  less than the classic one.
- Resonance follows the classic curve to 85% of the range, then passes self-oscillation in
  the last few steps, where a least drive holds the level.
- The new filters' state is last in `Dexed`: put in `PluginFx`, it moved every member after
  it and made the whole synth 0.45% slower.
- A mode is asked for by Lua and taken by the audio core at the start of a block.

## The TG overdrive

`overdrive`, 0-60 dB: `PluginFxDrive` (`synth-dexed-overdrive.diff`), on the TG's notes
together, before the volume and the filter. Tests: `tests/host/overdrive`, `test overdrive`.
The user chose the sound by ear from three (24 December 2026; the prototype and the samples
are in `~/build/overdrive`): the warm one, voiced; and then, playing it, 60 dB for 40.

In order: a DC filter (FM makes offsets, which the gain would lean on); the lows below
120 Hz eased; the gain; the curve; the highs eased (a lowpass from 16 kHz down to 6); the
make-up. Both easings are at their most at 40 dB and stay there (on to 60, the lowpass would
be at 1 kHz).

- **The curve** is `x / sqrt(1 + x²)`, soft at the knee, which is at 0 dBFS. A DX7 voice's
  note peaks at -13.5 dBFS (the median; 5% are under -23) and a chord of four at -5, so the
  knob goes from clean to fuzz on most voices.
- **The warmth** is a lean: 35% of the signal's level (3 ms up, 60 ms down) added before the
  curve and what it makes of it taken off after. That gives even harmonics at any drive. A
  fixed lean vanishes under a high gain, and gates a note as it dies.
- **Aliasing:** the curve runs at twice the rate, and on its mean between two samples, not on
  the samples (antiderivative antialiasing). For this curve the mean is
  `(u + v) / (sqrt(1 + u²) + sqrt(1 + v²))`: no small difference to divide by, so no special
  case, and four at a time. Its roots and quotients are the processor's estimates and one step
  more, 90 dB down. A sine at a note's level: 440 Hz clean at +40 dB (-68 dB), 4.2 kHz -46 dB
  at +20 and -34 at +40. Oversampled, the curve is at twice that rate again.
- **The make-up** is a table by dB: the median change of loudness (K-weighted) of 248 voices,
  a note and a chord, undone. It is fixed, not a follower, so soft voices come up (by up to
  20 dB at +40, 35 at +60) and loud chords come down. From 40 to 60 dB the median voice gains
  0.6 dB: it is all but square already.
- **From 0:** the bend and the highs' filter come in over the first 6 dB, the sound fades in
  over 256 samples, and the drive moves by 2 dB a block at most, so nothing clicks.
- The sound is 15 samples late through it. Two TGs in unison, one driven, comb a little.
- **Left out:** finer steps in the notes' sum. The operators' output is in steps of 1/32768
  already, near -79 dBFS after +40 dB and the make-up, and -60 after +60: the last of a tail
  is gritty.

## Morph waves

A table wave with a second table, mixed by the operator's amount, gliding across each
block: `czsaw`, `czsquare`, `czpulse`, `czdouble`, and `waves.define_morph`. `waves.md` §2.6.

## Game controllers

Not the synth, but a controller for it. `upad1`-`upad4` are Circle's devices. The status
callback, in the USB interrupt, copies each state into a snapshot, and `gamepad.lua` polls
that. The hook `gamepad` sees every change first; then the settings' or the performance's
bindings; then the default (the D-pad and buttons work the menus, Start is panic). The
sticks and triggers are matrix sources (`pad1.left_x`). Wired pads only: Circle has no
Bluetooth HID and no Xbox wireless. QEMU cannot plug one in, so the test injects states.

## To build: morphs of up to 8 tables

**Designed 23 December 2026, cut down on the 25th, not built.** An operator's wave as a sequence
of up to 8 tables, swept by the operator's amount. A crossfade of two tables brings every
harmonic in at once; the CZ's DCW brings the higher ones in later, and so would this. One
operator would then do a smooth brightening on a note's own envelope, which the TG's shared
filter cannot, and which FM's harmonics, waxing and waning, do not.

It changes the DX7's engine, so it waits until the DX7 is a core described by data
(`core-spec.md`, section 10).

### One kernel; the rest is how the tables are filled

| What | A table | Made by |
|---|---|---|
| **Wavetable** | any waveform | lists of harmonics |
| **Phase distortion** (the CZ's) | `sin(2π (φ + S(φ)))` for one knee | Lua, from the bending function |
| **Waveshaping** | `S(sin 2πφ)` for one drive | Lua: a Chebyshev curve of order n has exactly n harmonics. The drive is in the curve (`T(a x) / a`), as the operator's sine is always full scale |

**Phase distortion had a kernel of its own in the first design; it is dropped** (the user asked
what it was for). φ is the phase after the FM input, so each setting is one waveform of φ, under
FM and feedback too: the same as a table of it. What was left:

- **Between two settings** the kernel would have mixed two displacements, where a table mixes two
  waveforms. Against a true sweep of the knee, in 8 steps, the first is only 2 to 5 dB nearer
  (at worst -22 dB against -20, knee 0.5 to 0.05). Knees in a geometric row gain as much (3 to 5 dB):
  the builder should space them so.
- **Harmonics past 16.** With the knee at 0.05 the 17th is 25 dB down and the 32nd 48; at 0.02 the 17th
  to the 32nd are all 26 to 29 down. Heard on low notes, if at all; on high ones they would alias.
  If they are missed, longer tables help every wave.
- **A bend before the FM input is added** is another sound, but the kernel did not do that either.
  Two operators should: one with the displacement as its table, at the same ratio and in
  sync, into a sine. Its envelope is then the DCW. Not tried.

### The sequence

- An operator has 1 to 8 slots. The amount (0-99) is the position, linear between two
  neighbours: `S(x) = T_i + (T_{i+1} - T_i) f`. Only two tables are read at a time, so the
  cost a sample does not grow with their number.
- The amount is the blends' and morph's, so velocity, `opN.amount` routes and key scaling
  move it already. Key scaling also holds aliasing down on high notes: the built-ins and
  docs should show it, not leave it optional.
- A glide that crosses from one pair to the next splits the block there.
- Today's morphs are sequences of 2, bit for bit.

### The engine

1. **A list of slots a TG operator**, last in `Dexed`. A note holds one pointer to it: 8 a
   note would be about 400 KB over 1024 notes.
2. **Once a block**, on these operators only: the pair, the fraction and the split. The loop is
   today's `Morph`.
3. One native, taking an operator's slot list, replaces `md_tg_op_table2_set`. The voice format
   does not change.
4. **Slots:** 64 of 8 KB. Eight tables on six operators take 48. Measure how full it gets,
   then 128 if needed.
5. mki and opl play them with msfa's operators.

### Lua and the editor

- `waves.define_morph` takes 2 to 8 tables: lists of harmonics, or functions of p2.
- **Builders** that return such a list: `waves.pd(f, knees)` from a bending function (the CZ's: `φ/(2d)`
  below the knee d, `½ + (φ-d)/(2(1-d))` above), `waves.shape(curve, drives)` from a curve or a
  Chebyshev sum. Both work a cycle out and take its harmonics, so a script can do the same.
- **Built in:** `wtscan`; `pdsaw`, `pdsquare`, `pdpulse`, `pddouble`, `pdsawpulse`; `wsodd`,
  `wseven`, `wstilt`. The CZ's resonance waves can be made this way too, up to 16 harmonics.
- **The editor:** the same definitions in `waves.js`, checked against the Pi's; an engine
  call for a slot list.

### Tests, and the order of work

- **Host:** at each table's position the output is that table; a glide is continuous across a
  split; a sequence of 2 is the morph bit for bit; `pdsaw`'s tables match a cycle worked out in
  double; a waveshaper at drive 0 is the sine.
- **Pi:** nothing slower unused; the tight presets with every operator on a moving 8-table wave.

1. The slot list and the split glide.
2. The builders and the built-ins: Lua only.
3. The slot pool, if needed.
4. The editor and the docs.

**To settle by ear:** whether 8 steps are enough. The CZ's exact functions were never published, so
the aim is its character.

## Not wanted

- **8 operators (FM-X):** another voice format, SysEx and editor, and twice the CPU a note.
- **FS1R formant operators:** a different synthesis.
