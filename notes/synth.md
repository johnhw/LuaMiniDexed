# The synth beyond the DX7

> **Read it** before you change or add a feature of the DX7's engine, the modulation matrix, soft layers or game controllers. The operator waves have [`waves.md`](waves.md), what each costs is in [`performance.md`](performance.md).
> **State:** all built; at the end, what is not wanted. The user's side is in [`docs/configuring.md`](../docs/configuring.md) and [`docs/using_lua.md`](../docs/using_lua.md).
> **In short:** with a feature unused the output is the DX7's, bit for bit, and no slower. A new voice field goes in the operator extension, never in the DX7's 156 bytes. A mode is chosen once a block. What is set and what modulation makes of it
> are kept apart, and only the first is ever saved.

## The rules

- **With a feature unused, the output is the DX7's, bit for bit**, and no slower:
  [`performance.md`](performance.md) has the rule and how it is checked.
- It keeps to FM and the DX7's heritage. The filters and the CZ-styled waves are the
  exceptions.
- A new voice field goes in the operator extension ([`waves.md`](waves.md#5-the-operator-extension-one-format-everywhere) §5), never in the DX7's 156
  bytes, and travels with the voice everywhere: performances, SysEx, menus, the editor.
- What a mode costs is chosen once a block, not tested once a sample.

## From the DX7II and TX802

Format 2 of the extension: 13 bytes an operator, with the voice's own in OP1's block.
[`tests/host/dx7ii`](../tests/host/dx7ii/) checks each against the DX7.

- **`random_pitch`** (0-7): each note detuned at random, up to 1.2 cents a step. The note's
  pitch offset carries it, so it costs nothing a sample.
- **`pitch_eg_range`** (8, 2, 1 or half an octave) and **`pitch_eg_velocity`**. The DX7's
  range is already 8 octaves, so there is no wider one.
- **`key_curve`** (1-16): an operator's level over the keys, in place of the two curves round
  a breakpoint. A 128-entry table applied at note-on. Scripts define the curves
  (`synth.key_curve`), and they can change while playing: the user chose scripts over a file.

## Where the DX7 differs from the other synths

Left so (27 December 2026), as saved performances and players' habits rest on them; [`docs/configuring.md`](../docs/configuring.md) says each:

- **`detune`** is 2 cents a step, 1 on the others (`detune_cents` in its description, [`dexed.lua`](../src/cores/dexed/lua/dexed.lua)). RPN 0:1, which
  says cents, is halved for it ([`nrpn.lua`](../src/lua/nrpn.lua)).
- **Mono** plays the highest key held, the others the last struck; the TG's `mono_priority` has either play the last, the highest or the lowest (`Dexed::monoTakes`, `CTGNotes`'s `Takes`).
- **Hold (CC 69)** is a latch: the next key ends the notes it holds. On the others it is a second sustain pedal.

## Algorithms of your own (33-128)

`algorithms.define` takes a graph; `algorithms.compile` makes a program of it: steps in any
order, up to six sums held, an operator heard and modulating at once, and feedback loops
through 1-6 operators. ([`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`extalg`); [`docs/using_lua.md`](../docs/using_lua.md).)

- **One way to play them:** every script's algorithm is such a program. The DX7's 32 stay
  the engine's own table; the test is the algorithm's number.
- A bank, which has only 0-31, keeps the definition's `dx7` fallback. A number no script has
  defined plays as algorithm 1. The mki and opl engines play them with msfa's operators.
- **A loop costs more** because it is one chain of dependent steps, a sample at a time.
  Loops on the sine with no input from outside are computed ahead, four notes at once;
  others are done note by note.
- **Redefined while it plays:** there is one copy and a version count. A reader copies the
  program whole or tries again, and each note keeps its copy for the block.
- [`tests/host/extalg`](../tests/host/extalg/) holds the DX7's 32, compiled this way, to the engine's samples.

## Modulation

- **`op1.pitch` to `op6.pitch`** (`Dexed::setOpPitch`, semitones): a note has a pointer to the six only while one is not 0, and is told
  of each change, so that its frequencies are worked out again. The first way, a count that each note compared and a sum for each operator, cost
  1.6% with nothing moved, in voices with vibrato, as their frequencies are new in every block. This way: 1,208-1,212 ns a note, main 1,194-1,199 (`synthbench`, each
  freshly started, both 350aa0e4): about what the linker's order makes.
- **`op1.gain` to `op6.gain`** are audio-rate targets, a gain offset in 0.75 dB steps: the
  second LFO the DX7 lacks, or an operator's own tremolo or envelope.
- `key_sync` restarts a matrix LFO at a note-on. All a TG's notes share a curve, as a DX7
  voice's share its LFO.
- **What is set and what modulation makes of it are kept apart,** for every target the same way ([`targets.lua`](../src/lua/targets.lua)): `set` is the setting,
  the only one that `get`, the menus, files, undo and an editor see; `move` is heard and seen by none of them, and `move (nil)`
  gives the setting back; `targets.applied` is what is heard. A set ends a move, and what goes on moving it moves it again: the matrix compares the value it wants with the one
  applied, and needs no memory of its own. Who keeps the moved value is who applies the target: the engine (a target with a curve), [`synthcore.lua`](../src/lua/synthcore.lua)
  (a second voice, with the moved values in it: the DX7's), `synth.heard` (`note_shift` and the notes' limits), a macro itself.
  Were the setting itself moved, each of its 26 readers would have to put it back first: some forgot, and each read dipped the sound.
- **Macros** are kept in [`modmatrix.lua`](../src/lua/modmatrix.lua) and are targets of a kind of their own, moved in steps like a voice
  parameter: a route to a macro that moves others works, one update (5 ms) later. A save has the value set, not the moved one.
- **A TG's level** is `md_tg_peak`, before the TG's volume, so a route from a TG's own level to its volume does not feed back.
  Each read is one chunk's peak; the release bridges the chunks between two updates. Times 4: a loud
  DX7 note peaks near 0.13 of full scale, four together near 0.6 (measured).
- **The delay's tempo** (`tempo.steady`) is not `tempo.bpm`, which is measured over a beat and wavers by up to 1% with a clock
  whose messages are 5 ms early or late (a USB adapter's steps): 1% of 500 ms, heard as the echoes' pitch going up and down. It is
  measured over 0.75, 1.5 and then 4 s, and then stays put unless the clock is over half a percent off (or 2% at once). In the test,
  with +-5 ms, it settles in 5 s to within 0.3% and does not move again. The delay glides to a new tempo over half a second: 2% is a bend of 33 cents, dying away.
- **[`examples/scripts/dx7eg.lua`](../examples/scripts/dx7eg.lua)** plays the DX7's envelopes from Lua through those gains. Its
  arithmetic is the engine's exactly ([`tests/host/dx7eg`](../tests/host/dx7eg/)). As heard it is within 0.2 dB on
  average and 0.55 dB at worst after the first 30 ms, but up to 2.8 dB off inside an attack's
  first block. A note-on takes 0.7-0.9 ms on a Pi 4.
- [`examples/scripts/lfos.lua`](../examples/scripts/lfos.lua) uses five LFOs at once.

## Soft layers

`note_fade` and `velocity_fade`, a width and a curve each ([`lua/layers.lua`](../src/lua/layers.lua)).

- **The limit is the middle of the fade.** Two TGs split at a key then cross over with nothing but
  the width set, and the powers (or gains) add up to 1 at every key. With the fade inside or outside the limits a
  split would have needed its limits moved for every width.
- [`synth.lua`](../src/lua/synth.lua) makes a table of 128 gains for the notes and one for the velocities, or none where all are 1 (`synth.note_gains`,
  `velocity_gains`). The limits, the velocity range, the fades, the note filter and a script's own are all in them: 0 is a note not played.
  [`midi.lua`](../src/lua/midi.lua) multiplies the two and drops a note below -60 dB. The engine's own note limits are left open; the browser's engine uses them.
- **The gain goes with the key**, in `md_tg_keys` and the TG's queue of events, so the note has it from its first
  sample in every core. `md_tg_note_gain` (poly aftertouch, MPE) multiplies it.
- The patch editor has the same sums in [`js/layers.js`](../patch_editor/site/js/layers.js), checked against the Pi's ([`tests/vectors/dx7.json`](../patch_editor/tests/vectors/dx7.json), `fades`).
- `equal_power` is the default: the user's choice.

## The TG filters

`filter.mode`: `classic`, `svf` (two poles: low, band, high, notch) or `ladder` (four, with
the tap at 1-4 poles), with `filter.drive`. One a TG, never one a voice.
([`src/audio/tgfilter.h`](../src/audio/tgfilter.h); [`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`filters`); [`tests/host/filters`](../tests/host/filters/). Every other synth core has them too, and the compressor: [`core-design.md`](core-design.md#the-tgs-filter-and-compressor).)

- Both are trapezoidal filters solved in closed form, one square root a sample. They cost
  less than the classic one.
- Resonance follows the classic curve to 85% of the range, then passes self-oscillation in
  the last few steps, where a least drive holds the level.
- The new filters' state is last in `Dexed`: put in `PluginFx`, it moved every member after
  it and made the whole synth 0.45% slower.
- A mode is asked for by Lua and taken by the audio core at the start of a block.

## The TG overdrive

`overdrive`, 0-60 dB: `COverdrive` ([`overdrive.h`](../src/audio/overdrive.h), in the host's, which the drive on the whole mix has too; [`synth_dexed`](../src/cores/dexed/synth_dexed/README.md) (`overdrive`)), on the TG's notes
together, before the volume and the filter. Tests: [`tests/host/overdrive`](../tests/host/overdrive/), `test overdrive`.
The user chose the sound by ear from three (24 December 2026; the prototype and the samples
are in `~/build/overdrive`): the warm one, voiced; and then, playing it, 60 dB for 40.
**Every other synth core has it** from [`tgnotes.h`](../src/audio/tgnotes.h), on what is brought down to the audio rate, one for each side of a stereo one; off, it is one test a chunk.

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

A table wave of 2 to 8 tables, its place among them the operator's amount, gliding across
each block. Of two: `czsaw`, `czsquare`, `czpulse`, `czdouble` ([`waves.md`](waves.md#26-morph-waves-p1-the-mix-p2-the-tables-parameter) §2.6). Of eight, by phase distortion and
waveshaping: `pdsaw` and its like, `wsodd`, `wseven`, `wstilt`, `wtscan` (§2.7). A script's:
`waves.define_morph`, with `waves.pd` and `waves.shape`.

## Game controllers

Not the synth, but a controller for it. `upad1`-`upad4` are Circle's devices. The status
callback, in the USB interrupt, copies each state into a snapshot, and [`gamepad.lua`](../src/lua/gamepad.lua) polls
that. The hook `gamepad` sees every change first; then the settings' or the performance's
bindings; then the default (the D-pad and buttons work the menus, Start is panic, X a chord, the stick and the triggers what a player's left hand and foot do: [`design.md`](design.md#decisions-taken), 17). The
sticks and triggers are matrix sources (`pad1_left_x`). No Bluetooth: Circle has no HID over it. A PS5 DualSense has no driver: it comes as any HID pad, and `M.Maps` names
its buttons. The drivers were read against Linux's and SDL's ([`circle-usb-pads.diff`](../src/patches/circle-usb-pads.diff)); each pad's reports, from those documents, are played in
[`tests/host/xhci/pad-test.cpp`](../tests/host/xhci/pad-test.cpp). QEMU cannot plug one in, so the test injects states; the simulated Pi has one (console: `pad on`), through Circle's Xbox 360 driver.

## Not wanted

- **8 operators (FM-X):** another voice format, SysEx and editor, and twice the CPU a note.
- **FS1R formant operators:** a different synthesis.
