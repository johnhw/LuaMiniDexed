# Synth_Dexed, the DX7's engine

By Holger Wirtz (dcoredump) after Dexed by Pascal Gauthier and msfa by Google: [upstream](https://codeberg.org/dcoredump/Synth_Dexed), its licences [`LICENSE-APACHE2.txt`](LICENSE-APACHE2.txt) and [`LICENSE-GPL3.txt`](LICENSE-GPL3.txt). **It is our own copy
since 27 December 2026:** edit it as any code here. It came as a submodule with 26 diffs of ours, which had grown to some 5,300 lines in 28 of its 33 files.

- **What is ours** is below, by subject. The first commit of this folder has upstream's files at a02b5c0 (5 August 2025), unchanged, and each of the next 26 is one of the subjects, so
  `git log`, `git blame` and `git diff 3f4a1200 -- src/cores/dexed/synth_dexed` say what differs, and why.
- **A newer upstream:** in a clone of it, `git diff --relative=src a02b5c0 NEW -- src > new.diff`; here `git apply -3 --directory=src/cores/dexed/synth_dexed new.diff`, and write the new commit down here.
  Upstream's 87 methods that nothing here called are not in our copy (31 December 2026): leave out what `new.diff` has for them.
  Its three commits after a02b5c0 (to September 2025) are not taken: a make-up gain, and two things that we have in another form.
- **The rule for speed** is the project's ([`performance.md`](../../../../notes/performance.md#the-rule-the-users-22-december-2026)). New state goes at the end of `Dexed`: a field in its middle cost 0.5%.

| File | What |
|---|---|
| `dexed.*`, `synth_dexed.*`, [`synth.h`](synth.h), [`controllers.h`](controllers.h) | the synth: its voice, its notes, the controllers |
| `dx7note.*`, `env.*`, `pitchenv.*`, `lfo.*`, `porta.*` | a note: its operators' levels and pitches, block by block |
| `fm_core.*`, `fm_op_kernel.*`, [`EngineMsfa.cpp`](EngineMsfa.cpp), `EngineMsfa.h`, `EngineMkI.*`, `EngineOpl.*`, [`aligned_buf.h`](aligned_buf.h) | the operators, on each of the three engines |
| `exp2.*`, `freqlut.*`, `sin.*` | tables |
| in [`src/audio/`](../../../audio/): [`tgfilter.h`](../../../audio/tgfilter.h) (upstream's `PluginFx.*`), [`tgcompressor.h`](../../../audio/tgcompressor.h) (`compressor.h`) | the TG's filter and compressor: every other core has them too, in stereo, so they are the host's since 29 December 2026 |

## What is ours

**With a feature unused, the original code runs, sample for sample.** A DX7 voice renders exactly as before; what an unused feature costs is a pointer test or a branch
a block, not a sample. Every addition is marked `// MiniDexed:` in the code.

| Subject | What | Why |
|---|---|---|
| `tuning` | a tuning table per instance | microtuning (Scala, MIDI Tuning Standard) |
| `voices` | a better choice of voice for a new note; a fixed steal | a new note cut off a release still sounding while a silent voice was free; the steal's clock wrapped every 72 minutes |
| `notes` | a gain and a pitch offset per note | per-note expression (MPE, poly aftertouch, drift) |
| `curves` | a response table per controller | response curves for the mod wheel, foot, breath and aftertouch |
| `waves` | an extension of each operator | operator waves and the TX81Z's operator features |
| `keys` | each note keeps the key it went down as | a transpose changed while a key was down left the note hanging |
| `phase` | the phase a note's oscillators start at: random, or zero | a unison's sound changed after its voices were first used, and all notes off changed it back |
| `compressor` | the compressor's DC blocker computed for any sample rate | its table had 96 kHz's a2 mistyped (a TG's compressor gave NaN) and nothing for rates it did not list |
| `controls` | the pitch bend's steps up to its range; portamento's fingered and full-time modes, and its switch | with a step set, the bend ignored its range (always an octave, in 12 / step pieces, the top one only at the wheel's very end); "fingered" turned portamento off (upstream #916, #917) |
| `fixes` | small fixes: mono mode set at the start; mono with more keys down than voices; a key transposed below 0 silent; operator frequencies whose shift was out of range; the LFO's state set at the start | mono at random; a new key that took no voice; a thump or a high note where a low note was asked; a sound that differed from boot to boot |
| `perf` | the feedback operator done ahead; the notes summed as integers | speed, with the output the same bit for bit |
| `speed` | the same output, bit for bit, about a third less time a note at 32 notes on a Pi 4 | the amplitude modulation's `expf` called for every operator of every note each block; the sine kernel waited on its own chains ([`performance.md`](../../../../notes/performance.md#what-made-it-fast)) |
| `dx7ii` | the DX7II's and TX802's voice features, in the operators' extension: key curves, the pitch EG's range and velocity, random pitch | features of the later DX7s, off (and costing nothing) in a DX7 voice ([`tests/host/dx7ii`](../../../../tests/host/dx7ii/)) |
| `gain` | a gain for each operator of a TG, added to every note's level at each block (`setOpGain`) | an operator's level as a modulation target (`op1.gain` to `op6.gain`) |
| `pitch` | a pitch for each operator of a TG, added to every note's (`setOpPitch`). The notes have them only while one is moved, and are told of a change, so what each block does is as it was | an operator's pitch as a modulation target (`op1.pitch` to `op6.pitch`) |
| `filters` | the TG filter's nonlinear modes (`PluginFx::Mode`): an SVF and a single-saturator ladder, each in a loop of its own | more filter sounds; the classic filter as it was ([`tests/host/filters`](../../../../tests/host/filters/)) |
| `morph` | a second table for a table wave (`setOpTable2`), the two mixed by its amount, the mix moving in a line across each block | morph waves ([`notes/waves.md`](../../../../notes/waves.md#26-morph-waves-p1-the-mix-p2-the-tables-parameter) §2.6) |
| `extalg` | extended algorithms (`FmCore::set_extended`): a program of steps with up to six sums, any order, and feedback loops through several operators | any shape of algorithm; a mark in the algorithm's flags picks it, so the others pay nothing ([`tests/host/extalg`](../../../../tests/host/extalg/)) |
| `serial` | the count of changes to the operators' extensions bumped after the change is written (release), and read with acquire | a note that saw the count before the change kept the old settings until the next one |
| `quick` | the DX7's algorithms on the msfa engine handed to the quick path ([`fm_fast.h`](../fm_fast.h)); a note's block and its start prepared with less work | the same output, bit for bit, in about a third less time a note, and half the time a key down, on a Pi 4 |
| `overdrive` | the TG's overdrive (`COverdrive`: [`src/audio/overdrive.h`](../../../audio/overdrive.h), which the drive on the whole mix has too), on its notes' sum, before the volume and the filter | a warm saturation, 0-60 dB; at 0 one test a chunk, and the output as it was ([`tests/host/overdrive`](../../../../tests/host/overdrive/), `test overdrive`) |
| `oversample` | the notes, the overdrive and the filter at 2 to 32 times the audio rate, and down to it again (`Dexed::getSamplesOver`, and the host's `CDownsample`, [`halfband.h`](../../../audio/halfband.h)); a feedback operator still hears itself a 1x sample late | less aliasing; at 1x one test a chunk, and the same samples: [`oversampling.md`](../../../../notes/oversampling.md) |
| `guards` | the classic filter's cutoff held below Nyquist; `Dexed::clearSound` (the filters, drive and compressor from silence); a voice's edit during a refresh not missed; a key curve above note 127; a voice byte's address held below 156 (it could be 156, one past the voice: found by [`tools/lint.sh`](../../../../tools/lint.sh)); the compressor on a block over 2048 samples | below a 38 kHz sample rate the filter blew up, and its NaN silenced every TG for good. The same samples otherwise ([`tests/host/tgsafe`](../../../../tests/host/tgsafe/)) |
| `pedals` | a panic and all notes off end every voice, also a key held under a mono note; a pedal let go leaves a note its key or another pedal holds; a voice load keeps the pedals | after a panic in mono the next note let go fell back to the old key and hung; sostenuto up cut notes under the fingers; a program change with the pedal down lost it ([`tests/host/tgqueue`](../../../../tests/host/tgqueue/)) |
| `sequence` | an operator's tables as a list of up to 8 (`setOpTables`, in place of `setOpTable2`), a longer morph's loop, which goes from pair to pair; the sines `build_table` sums worked out once | long morphs ([`notes/waves.md`](../../../../notes/waves.md#27-long-morphs-up-to-8-tables-p1-the-place-among-them-p2-the-tables-parameter) §2.7); a morph of two plays as before |
| `layers` | a gain that a key goes down with (`keydown`'s third argument), which `setNoteGain` multiplies; in mono the gain goes from the key let go to the one that takes over in a line | soft layers ([`synth.md`](../../../../notes/synth.md)); set after the key, the gain was heard to change, and mono jumped from one key's to the next |
| `held` | a held note goes through an edit of its voice, a glide through a change of key, what ends every note at once does it without a click; the volume is there in 5 ms, and a panic starts the compressor afresh | [below](#held-held-notes-edits-and-ends) ([`tests/host/voiceedit`](../../../../tests/host/voiceedit/), [`controls`](../../../../tests/host/controls/), [`tgqueue`](../../../../tests/host/tgqueue/)) |

### `tuning`: a tuning table per instance

**What:**

- `Controllers::tuning` points to 128 logfreqs, one per MIDI note, or is NULL for equal
  temperament (the original `midinote_to_logfreq`). `Dexed::setTuning` sets it, and new
  notes use it.
- Each note keeps its own logfreq (`note_logfreq_`).
- Glissando snaps to the table's notes, as the operator plays them, not to equal
  temperament's.

**Why:** Synth_Dexed computed pitch from a fixed equal temperament. Microtuning (Scala
`.scl` and `.kbm` files, MIDI Tuning Standard dumps and single-note changes, a tune
offset in cents) needs any pitch per key. The table belongs to the caller
(`CMiniDexed` keeps one per TG) and must stay valid while it is set.

**Checked by:** `test tuning` (33 checks), and `test hunt`'s tuning section for damaged
`.kbm` files.

### `voices`: which voice a new note takes

**What:** in polyphonic mode, a new note now takes, among the voices whose key is up
(and not held by sostenuto):

1. a voice that has never played;
2. otherwise, a released one (not sustained or held);
3. otherwise, any.

Within each group it takes the quietest, judged by the loudest of its carriers as last
computed (`Dx7Note`). The carriers are the operators that write to neither bus:
`get_carrier_operators` took a modulator that adds to a bus for one too, in 15 of the 32
algorithms, so a finished note with a modulator held up looked louder than one ringing
(and went on being counted as playing). Ties go round robin from `currentNote`. When
every key is down, the oldest note is stolen, as before.

The steal itself is fixed. It recorded the key-press time on the wrong voice, and its
clock was `millis()`, which wrapped every 72 minutes; it is now a key-press counter
(`keyOrder`).

**Why:** the original took the first voice from `currentNote` on whose key was up, even
one still sounding its release while a silent voice was free, and cut that release
short. When every voice was down, the steal judged age by `millis()`, so after 72
minutes the oldest note could look the newest.

**Checked by:** the QEMU suite's voice tests, and [`tests/host/extalg`](../../../../tests/host/extalg/) (the carriers of
the 32, and the voice taken). The Pi 4 load test (32 TGs × 24 notes) was
unchanged: 1986 µs against 1962 µs.

### `notes`: a gain and a pitch offset per note

**What:** `setNoteGain` and `setNotePitch` give the voices playing a key their own gain
and pitch offset. The pitch offset is a logfreq; 1 << 24 is an octave. Both stay until
the voice takes a new note.

- The gain ramps over a 64-frame block, so a change does not click.
- At a gain of 1 the original mix loop runs.
- The pitch offset is added to the pitch modulation.

**Why:** per-note expression, which the DX7 model has no place for:

- MPE (each channel's bend and pressure on its own notes);
- poly aftertouch swelling its own note (`expression.poly_pressure`);
- scripted per-note bends and "analogue" drift.

Lua reaches these through `md_tg_note_gain` and `md_tg_note_pitch`, which honour the TG's note
limits and shift.

**Checked by:** `test expression`. On the Pi 4 the load changed by at most 1–2%, within
the noise.

### `curves`: a response table per controller

**What:** `setControllerCurve` gives the mod wheel, foot, breath or aftertouch a
128-entry table. The table is applied to the controller's value before its range and
mode, at controller refresh only, so it costs nothing per sample. NULL means the value
is used as it comes. The caller keeps the table.

**Why:** response curves per TG (soft, hard, S-curve, power, or the user's own points),
so a controller can be made to suit a player or a pedal. Velocity curves need no patch:
Lua applies them as each note starts.

**Checked by:** `test response`, and the menu walk, which covers the Response submenu.

### `waves`: the operator extension

**What:** the largest change. Each operator gains an extension beyond the DX7 voice
(`setOpExt`, `getOpExt`, `resetOpExt`; tables with `setOpTables`, modulation with
`setOpAmountOffset`). It covers:

- its **wave**: the TX81Z's W1–W8 in every engine (msfa, mki, opl). On msfa there are
  also the harmonic blends (even, odd, rich), harmonic tables (series, resonance, or a
  script's own) and band noise.
- the **TX81Z's frequency system**: its ratio table, FINE and the fixed-frequency
  ranges.
- **EG shift**: an operator's envelope kept within its top 48, 24 or 12 dB.

The render loop picks each operator's kernel once per block, so an operator on the
sine runs the original kernel.

**Why:** new timbres from the same FM engine, at little cost. [`notes/waves.md`](../../../../notes/waves.md) is the
full design; the code cites its section numbers.

The extension is kept beside the voice, not in it. DX7 voices, banks and SysEx are
unchanged, and a voice using none of the extension renders exactly as the DX7 engine
does, sample for sample.

**History:** this was seven stacked diffs (ops, waves, tx81z, blends, tables, logwaves,
noise). A fix to an early one meant regenerating every later one. They were merged into
one diff made from the same trees, and the test hashes were unchanged by the merge.

**Checked by:**

- the in-kernel wave tests (`test waves`, `test wavetables`, `test opext`, `test
  opstore`);
- the host tests `waves`, `tx81z` and `logwaves` in [`tests/host/`](../../../../tests/host/), which need the
  Synth_Dexed submodule.

### `phase`: where a note's oscillators start

**What:** `setPhaseMode` sets, per instance (a TG), the phase each new note's
oscillators start at:

- `PhaseRandom` (the default): a random phase, unless the voice has oscillator key
  sync on (then zero, as before). Only the operators already silent are moved; one
  still sounding (a voice stolen in its release) keeps its phase, since a jump would
  click. (Silent in the engine's own scale: `FmCore::op_silent`, since extalg; before,
  mki and opl clicked.) The generator is the instance's own (xorshift32, `seedPhase`): CSynthEngine
  and the render tool give each TG a different seed, so a render is repeatable.
- `PhaseSync`: zero, as with key sync, whatever the voice has.

`oscSync` (key sync, `PhaseSync`, and a panic) now also clears the feedback's last two
samples, which otherwise carried the voice's last note into the new one, so a note in
sync starts exactly the same each time.

**Why:** with key sync off, a voice that had never played started at phase zero, and a
reused one wherever its oscillators had stopped. A unison (several TGs, one voice,
detuned) started every TG at zero, all in phase, until each TG had used all its voices
once (20-30 notes); then its sound changed suddenly to a chorus, and all notes off (a
panic: every voice back to zero) changed it back. A real DX7's oscillators run freely,
so the random start is the faithful one; `PhaseSync` is for a unison meant to start in
phase. The TG setting is `phase` ("random" or "sync"). In sync, TGs playing one note
must also start it in the same chunk: `CSynthEngine::KeysTogether` (`md_tg_keys`) gives
a note's keys for all its TGs one start frame, under a lock that `BeginChunk` takes.

**Checked by:** the host test [`tests/host/phase/`](../../../../tests/host/phase/) (two TGs with different histories:
alike in sync to 4e-9, the DC blocker's remainder; 0.3 apart at random; without the
feedback cleared, 3e-5 apart; on each engine, a voice restruck in its release with no
step at the join), and `test phase` in QEMU (the setting; four TGs take each
key at the same frame).

### `compressor`: the compressor's DC blocker at any rate

**What:** `Compressor::setHPFilterCoeff` computes its 20 Hz high pass (a second-order
Butterworth, as Matlab's `butter(2, 20/(fs/2), 'high')`, by the RBJ cookbook's formula)
for the rate it is given, in place of a table of rates.

**Why:** the table's 96000 entry had a2 written `9.981505111919150e-0` (9.98, for
0.998): the filter was unstable, and a TG with its compressor on (the default) gave
NaN at `sound.sample_rate = 96000`. A rate not in the table (32000, say) left the filter
out, with a message on the console. The master compressor
([`src/audio/effect_compressor.cpp`](../../../audio/effect_compressor.cpp)) has the same filter.

**Checked:** [`tests/host/compressor`](../../../../tests/host/compressor/): a TG's compressor at 96000 and 32000 Hz blocks DC and
stays finite (without the diff: NaN, and DC through); and the master compressor compresses as
a TG's does with the same settings, within 0.01 dB. At 44100 and 48000 the formula gives the
table's coefficients to double precision (checked once, by hand), so the usual rates sound as
before.

### `controls`: the pitch bend's steps and portamento's modes

**What:** with a pitch bend step (1-12), `Dx7Note::compute` bends in steps of exactly
that many semitones, up to the bend range. The wheel's travel each way is cut into
equal parts, one per step and one for none, so a wheel that sends only 7 bits (8064 at
most) reaches the top step. Portamento has a mode, `portamento_full_time` (fingered:
in mono, a glide only from a key still held; full time: always; in poly, always), and
a switch, `portamento_switch` (`setPortamentoSwitch`: CC 65); it glides when its time
is above 0 and the switch is on. `setPortamentoMode` sets the mode only.

**Why:** upstream MiniDexed #917 and #916, reported against a TX816. The stepped bend
was `pb * (12 / step) / 8191` steps of `8191 / (12 / step)`: the range was ignored (an
octave whatever it said), steps that do not divide 12 came out wrong (step 7 gave 12
semitones), each step was 0.1% short of a semitone, and the top step came only at
16383 exactly, so a 7-bit wheel stopped at the 11th semitone. `setPortamentoMode`
turned portamento off for fingered (0) and on for full time, and setting the time
turned it on again: there was no fingered mode, and which won depended on the order.
CC 65, the portamento switch in MIDI, was mapped to the mode.

**Checked by:** the host test [`tests/host/controls/`](../../../../tests/host/controls/) (the bend's pitch measured for
ranges and steps, a 7-bit wheel's ends, the dead zone; glides measured 10-30 ms into a
note for each mode, legato and not, mono and poly, time 0 and the switch off). Not
checked against a TX816: the zones a real one gives each step are not known here.

### `speed`: the same output, faster

**What:** nothing the sound shows; the output is the same bit for bit.

- The amplitude modulation's `expf` values are remembered, a slot each by a hash (a
  chunk's few all fit): every note of a block asks for the same ones.
- The sine kernel runs a block at a time in four chains, without the input or bus it does
  not have. The envelopes' and the frequency table's lookups are inline.
- A note's state that is read every block is kept together, on whole cache lines, its
  envelopes' rates, noise and wave tables apart; a note's two blocks of a chunk run one
  after the other, and the notes a group on are fetched ahead into the L2 cache. With many
  TGs the state comes from memory.
- The operators' waves and amounts are set again only after a change to them (a count of
  the changes: `serial` orders it).
- The compressor's `expf` and `frexpf` are inline, four at a time where they can be, with
  newlib's operations; its block arrays are out of each other's cache sets; and four TGs'
  compressors run at once (`Compressor::doCompression4`, left to it by `getSamples`), the
  `exp` that is 1 (below 2^-26) not computed.

### `quick`: the DX7's algorithms, the quick way

**What:** nothing the sound shows; the output is the same bit for bit.

- `Dexed::getSamples` sorts the live notes: those with every operator on the sine and one
  of the DX7's 32 algorithms go to the quick path (`Dexed::playQuick`), the others play as
  before. The quick path itself is not in the diff: it is [`fm_fast.h`](../fm_fast.h),
  [`fm_fast.cpp`](../fm_fast.cpp) and [`fm_fast_loops.py`](../fm_fast_loops.py), which writes the assembly at build time.
  `fm_core.h` includes it where a build has it: the 64-bit kernels, not the 32-bit ones,
  the host tests or the patch editor, which play every note as before.
- What a block's modulation is for every note of a TG (the LFO's, the bend, the amplitude
  modulation's exponentials) is worked out once a block (`BlockMod`), and a note's
  frequencies only when its pitch changes.
- What a note reads every block is 348 bytes, not 508: six cache lines, not eight. An
  envelope's settings are passed to it, not pointed at.
- A key down works out the detune once a note, not once an operator, takes each fine
  tuning from a table, and seeds the noise only if a wave needs it.
- The TG's DC filter holds its state in registers through a chunk.

**Checked by:** `test quicknotes` (random voices, notes and changes, played the quick way
and the old way, sample for sample: in QEMU and on a Pi), [`tests/hw/synthbench.lua`](../../../../tests/hw/synthbench.lua)'s
hashes, and 313 random cases against the engine before it (`~/build/opt/run.sh`).

### `held`: held notes, edits and ends

- **A voice edited under a note.** `Env::update` threw every held envelope to its sustain ("for now we simply reset
  ourselves at level 3"), at any byte written, a letter of the name too: attacks and decays were cut short, and notes
  whose level 3 is 0 died. One edit by hand is one glitch; a route of the matrix that moves a voice parameter writes one
  every 5 ms. Now an envelope goes on in its stage, towards that stage's new level, and a rest between two stages goes
  on from where it was. An edit that changes nothing for a note leaves its samples as they were, bit for bit.
- **An operator's output level acts at once** on a held note (the user's decision, 26 December 2026): the envelope's
  level moves by as much as the output level does, in whatever stage. It used to go there at rate 3, which may be
  seconds; without the move, a level edited in a decay was not heard at all, and a route on a level ended a rest. The
  gains go there in a line over a block. An operator at the envelope's floor in a stage before its sustain comes up at that
  stage's rate. A note already let go keeps its release.
- **Glides.** `ProcessorVoice::porta` was read by an edit and never written: whatever the heap held was the glide's rate.
  In mono the pitch reached was not handed on: a key let go jumped back to the one still held, and a key struck in a
  glide first jumped to the last key's own pitch. An operator's frequency edited moves the glide with it, so that the
  edit is heard at once with portamento on.
- **Ends.** A panic, all notes off, mono on or off and a voice load stopped the notes from one sample to the next, a click
  as loud as the sound was. Their sum now goes from where it was to 0 over a block (1.3 ms at 48 kHz; `smoothCut`): the last
  sample kept, as the voice may be another by then. A block with nothing cut is as it was.
- **The volume** went to a new one by a 254th at each zero crossing of the sound: a pedal or a fade lagged by up to 5 s on
  a bass (key 28), and while the TG was silent it stood still, so that the first notes of a performance had the one before's.
  It goes in a line now, 5 ms from nothing to full at any rate. Only the samples while a volume moves differ.
- **The compressor.** A panic (each performance load has one) resets it: the last performance's gain reduction held the next
  notes down, by 20 dB at the worst. It is done a chunk later, once the notes' end is through it, and not under a note struck
  since. And it starts from silence: `resetStates` took full scale for the level before, so a new TG's first 0.4 s was 6 dB down.
- **Hold (CC 69)** let its notes go at the next key though sustain or sostenuto held them too.

New state is at the end of `Dexed`. The quick path and the plain one still give the same samples: 200 random runs with edits
in them on a PC, with C++ in place of the NEON loops.
