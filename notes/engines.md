# The engines: a SID, a sampler, pads and old chips

> **Read it** before you change a core but `dexed`, or pick an engine. How they are used: [their READMEs](../src/cores/README.md).
> **State:** `sid`, `sampler` and `pad` are built, measured on a Pi 4 and heard; the synths since are built and measured, and wait for the user's ears ([`open.md`](open.md)).
> **In short:** `sid` is reSID 0.16, a whole chip for each note; `sampler` is TinySoundFont, with 16-bit samples and its files checked before use, as it believed them; `pad` is our own PADsynth; `retro` is our own too, lines with rounded steps.
> A DX7 note takes 1.2 us a block, a sampler's voice 1.1, a pad's note 3, a SID's 3 to 5. Files are read 16 KB a pass, since notes wait for the main loop.

[`core-design.md`](core-design.md#what-each-core-showed) has what each showed of the form of a core.

## The choice

| | Taken | Because | Not taken |
|---|---|---|---|
| Retro | **reSID** 0.16 (GPL 2 or later) | the 6581 and the 8580 (the TG setting `chip`); several cycles at a time, so it is cheap | floooh/chips: only a 6581, a simple filter, every cycle stepped. cSID-light: a player of tunes, to be cut up. game-music-emu: plays files, and has no SID |
| Sampler | **TinySoundFont** (MIT) | one file; stereo, a filter, envelopes, LFOs; a set number of voices; TGs share the samples; presets are banks and programs | sfzq: takes no new note when its voices are used up, no filter, only WAV, and a bad number in its file would end the kernel. sfizz: 50,000 lines |

SFZ files are played by it too: TinySoundFont descends from a player of them, by sfzq's author, and has much the same table of regions. Lua reads the SFZ and writes a soundfont's tables of it ([`sfz.lua`](../src/cores/sampler/lua/sfz.lua)).

## How their code is kept

Each a submodule, pinned, with our changes as diffs: [`upstream_patches.md`](upstream_patches.md#how-they-are-applied). Fixes are kept apart from what only suits us, so that they can be offered back.

**reSID is pinned at 0.16, in its author's repository** (daglem/reSID, 03e31bc; its history has every version). Not 1.0, which has a model of the 6581's filter much
nearer the chip: on a PC a 6581 takes 4 times as long (10.1 us a block against 2.6), from 17 MB of tables that no Pi's cache holds. An 8580 takes a quarter longer.

## What the trial decided

A trial with both engines in the DX7's kernel, 25 December 2026, on a Pi 4, one core, at 48 kHz (a block of 64 frames lasts 1,333 µs). What the cores cost as built is in the next parts.

- **reSID's own two ways of making samples:** `SAMPLE_FAST`, 9-10 µs a block, aliases; `SAMPLE_INTERPOLATE`, 76, is too dear for a chip a note. So the core uses neither, but a render of ours
  ([`resid-render.diff`](upstream_patches.md#resid-renderdiff-float-output-without-the-aliasing)).
- **The samples stay 16-bit.** TinySoundFont makes floats of them, twice the memory; as they are, a voice costs 9% more (1.6-1.7 µs against 1.5). The sound differs by its rounding only (0.0001).
- **WAV files are a soundfont made in memory** (1 January 2027), so the player, its filter, envelopes and tests are the same, and upstream's code is as it was. Lua
  ([`wavfont.lua`](../src/cores/sampler/lua/wavfont.lua)) reads the heads and writes the tables, a few hundred bytes a file; C++ reads and converts the samples in steps. Start, End and Loop
  are in a copy of the region for each note, so they take effect at the next note.
- With each voice at a place of its own in 128 MB, where no cache helps, it is 4% more. A stereo piano takes two voices a note.

## The SID as built

On a Pi 4 ([`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua)), all it does counted. A chunk is 128 frames, 2,666 us.

| | |
|---|---|
| a note (a whole chip: three oscillators, filter), a block | 2.5-3.7 us, 0.2-0.3% of a core; 4.2 and 4.8 for two of the 16 factory voices |
| with sync | 3.2 us |
| 32 TGs of 8 notes | 735 us |
| 32 TGs of 12 notes | 1,010 us |
| 32 TGs of 16 notes | 1,312 us, none late |

So the 512 notes that 32 TGs can have fit in half the time there is, at 2 to 4 times a DX7 note each, with the aliasing 25 dB lower than `SAMPLE_FAST`'s and the
cutoff right ([`upstream_patches.md`](upstream_patches.md)).

**Quicker, the same samples** (31 December 2026; [`resid-quick.diff`](upstream_patches.md#resid-quickdiff-the-same-samples-in-less-time)). It was 7.1-8.7 us a
note, 14.9 with sync, and 32 TGs of 16 notes took 3,117 us with chunks late. In cycles a note a block, 16 notes of one TG:

| | Before | Waves and envelopes by runs | And four chips side by side |
|---|---|---|---|
| a pulse | 12,922 | 7,723 | 3,878 |
| a saw, a pulse and a triangle | 13,174 | 8,983 | 5,065 |
| three waves of a triangle and a pulse at once | 15,394 | 12,330 | 8,331 |
| noise | 16,860 | 10,327 | 6,500 |
| a synchronized saw | 29,314 | 14,181 | 7,915 |
| one note alone, two pulses | 15,592 | 10,166 | 10,910 |

- **Tried and dropped:** the combined waves' means by a `double`'s product in place of a division, each sum used twice: a fifth fewer
  instructions, 4% more cycles (8,300 to 8,635), as the numbers go between the two kinds of registers.
- **Found, and left as it is:** reSID's `reset ()` does not set an oscillator's wave, and the core writes no register that is 0 already. So one that is off has the
  wave that was in the memory. It is not heard, but a noise there steps its register, and where that is heard later it goes on from another place.
- **Left:** noise steps its register for each sample; and a sample in which a synchronizing oscillator turns is still worked out in parts, as before.

## The sampler as built

On a Pi 4, with [`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua). A chunk is 128 frames, 2,666 us.

| | |
|---|---|
| a voice (one layer of a note), a block | 1.0-1.3 us, 0.08% of a core |
| a note of two layers: a stereo pair, a piano and its tines | 2.0-2.3 us |
| 32 TGs of 16 notes, the factory voices | 704 us |
| 32 TGs of 32 notes, of one and two layers | 1,210 us, none late |

So a TG has 32 notes and 64 voices.

**Quicker, the same samples** (31 December 2026; [`tsf-quick.diff`](upstream_patches.md#tsf-quickdiff-the-same-samples-in-less-time)). It was 2.2-2.5 us a note, 4.3-4.7 with
two layers, and the 32 TGs of 32 notes took 2,311 us (729 with 8 notes, now 441). In cycles a voice a block, most of a voice's time by part, with the built-in font:

| | Before | Now |
|---|---|---|
| reading its samples, at its pitch, with the cubic | 2,430 | about 800 |
| its filter (every voice has one, unless the font opens it past 23 kHz) | 890 | 480, four voices at once |
| the gain and the mix | 320 | 140 |
| powers and what else begins a block | 380 | 40 |

- **Tried and dropped:** the positions of a whole run first, and then the curves (no quicker); whole numbers made into floats by an addition and a subtraction, which either pipe of the
  processor can do (4% slower).
- **Mind** a vector that is put together in memory from two halves and read back whole: the processor waits for it. It cost the filter 9% and the reading 6%, and which code the
  compiler makes so changes with a line moved.
- **Left:** a sample next to a loop's end is read by itself, and the positions are added up one by one, as each is rounded.

**Loading:** 17 MB in 3.5 s (5 MB a second), the notes going on, no chunk late. It takes a step in each pass of the main loop, which the notes wait for. So the steps are small:

| Bytes a pass | The whole | The longest pass |
|---|---|---|
| 65,536 | 3.48 s | 15 ms |
| 32,768 | 3.50 s | 9 ms |
| **16,384** | 3.54 s | 9 ms |
| 8,192 | 3.60 s | 9 ms |

The 9 ms are the file's opening, once. (The tables are at a file's end, and FatFs goes there cluster by cluster: in steps too, of 4 MB, or it takes 31 ms.)

**The built-in font** (520 KB of the kernel, made by [`builtin.py`](../src/cores/sampler/builtin.py)) is what plays when there is no file, so there is always a sound.

**Not done:** SF3; the format's modulators but the usual three; a new font listed without a reset; a file read as it plays, for more than the memory holds.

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
| **A DX7's envelopes,** by the DX7's own tables ([`dx7notes.h`](../src/audio/dx7notes.h)), and the LFO | in place of an attack, decay, sustain and release: [why](core-design.md#what-moves-each-note). A level 0.75 dB a step, as there; a voice of velocity 100 is as loud as one was before |
| **A table goes an octave above its pitch, and no higher;** one that a jump leaves behind is gone in 4 ms | two octaves up at once, the old table folded down for 60 ms: 27 dB below the note. Now 87, as a steady note |

**A file's pitch** is the first high peak of its autocorrelation (an FFT there and back, 0.7 s of it), then moved to where the first 40 harmonics are. Of 23 samples in
TinySoundFont's example font it finds 19 as the font has them (piano, guitar, brass, bass, 33 to 103), and an octave below two single waves; a drum and an orchestra hit
have none. For such *Root* says it. The harmonics are then the power within a fifth of the pitch around each multiple.

On a Pi 4, as it was first ([`tests/hw/chunkbench.lua`](../tests/hw/chunkbench.lua); the waves with a script; [quicker since](#pads-srccorespad), below):

| | |
|---|---|
| a wave made, every step at once | 0.12 s; 1.5 ms of each pass of the main loop, 2.8 ms at the most (a file's opening 3.9 ms) |
| a note, a block of 64 frames | 4.8 us, 0.36% of a core |
| 32 TGs of 8, 16, 20 notes | 1,089, 2,006, 2,460 us of the 2,666 there are, none late |
| 32 TGs of 32 notes | 3,855 us: too many, the CPU guard takes some |
| 32 waves made while 256 notes sound | the longest chunk 1,500 us, none late |

So about 640 notes fit. The compiler turned four 16-bit samples into floats one at a time, which was a quarter of a note's time: that one step is in
NEON's own words (`Points`). On ARM a note is as on a PC within 3 millionths.

**Quicker, the same samples** (31 December 2026; [`loops.h`](../src/cores/pad/loops.h)). Pi 4, both in one kernel, by turns, cycles a note a block of 64 frames (1.5 a ns), what a TG does once with them:

| | before | after |
|---|---|---|
| 24 dB an octave, 16 notes; 32 | 8400, 8320 | 5310, 5210 |
| 12 dB, band, high | 8660 | 5640 |
| no filter | 4600 | 3530 |
| the cutoff moved by a route | 8450 | 5940 |
| one note alone | 14110 | 9510 |
| 8 TGs of 8 | 8810 | 5560 |
| 16 notes at 4x | 15900 | 10030 |

| The real kernels ([`chunkbench.lua`](../tests/hw/chunkbench.lua)), main 7348dfbc and this, one Pi, one session | before | after |
|---|---|---|
| each factory voice, a note, 8 TGs of 8 | 4.9 to 5.3 us | 2.9 to 3.1 |
| 32 TGs of 8, 16, 20 notes, the longest chunk of 2,666 us | 1,176, 2,143, 2,628 us | 812, 1,471, 1,797 |

**Measured again** on 1 January 2027, in a kernel with all eleven synths: 825, 1,474 and 1,799 us, as above. But the first line of the table is too low, as `chunkbench` did not wait for a voice's wave then, and timed the voice before it:
each voice by itself takes 3.0 (Bright Ensemble) to 3.5 us (Slow Sweep, Hollow Wind, Dark Drone).

So some 950 notes fit now, reckoned from the last (640 did). The DX7 is as it was: `synthbench` 1214 to 1227 ns, main 1216 to 1219, by turns, 350aa0e4 each time.

- **Two notes' filters side by side,** in steps: each sample waits for the last, some 27 cycles; now two notes take 27 to 32 together. What is kept of a sample is `z - 2 v`, one operation, with its sign turned: so two samples a turn.
- **The table:** the four points are added up as whole numbers, which is exact, and then made floats: 8 sums where there were 16. Eight samples of each side at a time: 111 cycles for four, now 75.
- **The filter's numbers** only when the cutoff or the resonance has changed: a power, a tangent and six divisions; then they need no step a sample either (a seventh of the filter).
- **The way down from 2x, both sides at once** ([`halfband.h`](../src/audio/halfband.h), every core's): 3200 cycles a TG, now 1450. The stages are at work on a frame each, one behind the other.
- **A read is held up by a write just made whose address has the same last 12 bits.** The buffers were 16 KB apart, so each sum waited: 512 bytes more between them is a quarter off that loop.
- **An array copied whole (`memcpy` of 64 bytes) went through the stack:** each vector by itself is quicker.

**Tried, no gain:** the next note's part of the table asked of the memory beforehand; the table's steps in another order, or a conversion less (1% slower). **Not tried:** the table's loop in assembly, its order searched for as the DX7's was
(it takes 140 cycles where the arithmetic needs 105: 7% of a note at the most); four notes' filters at once (5%, and more code for the notes left over); two samples a turn for the filters of one stage.

**Not done:** the noise between a sound's harmonics; how a sound changes along the file (one place of it is taken); an oscillator beside the wave.

## Retro: `src/cores/retro`

The user asked for a second retro machine with no chipset in particular: the common waves with a width, noise, no filter, little aliasing, envelopes for the volume and the pitch, no arpeggios. What the chips do, and what of it became a parameter:

| Chips | What they do | Here |
|---|---|---|
| AY-3-8910, YM2149 | squares, noise, both in one voice, 16 levels; the envelope as a wave, for basses | two oscillators; `bits`; a triangle of width 1 or 99, and `gate` |
| the NES's 2A03 | pulses of 12.5, 25, 50%; a triangle in 16 steps; noise, long and short; sweeps; all of it moved 60 times a second | `width`, `bits`, noise and metal, a route to `coarse`, `frames` |
| the Game Boy's | the same, and a wave of 32 steps | a saw or a triangle with `bits`, two of them |
| SN76489 | squares; a periodic noise, which is a pulse of 1/16 | a width of 6 |
| POKEY, TIA | short loops of noise as tones; one voice cut by another | buzz, metal; `ring` |
| beepers, the PC's speaker | on or off | `bits` at 1; `ring` of two pulses is their XOR |
| Namco's, Konami's wavetables | any 32 steps | not these: two waves and `bits` come near many |

**Few parameters:** 23, where the SID has 41. The chips' sweeps, volume envelopes and vibrato are the host's envelopes, LFOs and routes, the coin's jump too (`frames`). **`bits` and `frames` are two,** not one "crunch": the NES's triangle is in steps and is not moved, and a 1-bit beeper glides. Keys, the bend and glides do not wait for a frame: a player hears 20 ms.
**A saw's width** is the distance of a second saw: a pulse is the difference of two saws so far apart, this is their sum, so it moves as PWM does. A bent or a cut saw was the other choice: the one hardly moves the sound, the other is louder and softer more than anything. **Not taken:** a third oscillator (that is another TG), samples (DPCM), any chip's own table of volumes.

**How it is made.** Between two events (a step, a corner, the other oscillator's cycle, a noise's bit) the wave is a straight line, drawn as it is. Each event has its time, a fraction of a sample, and gets there what a step or a corner with nothing above the band differs by from a plain one: 16 samples from a table (4 KB for each kind, 64 places between two
samples, a line between). The square's polyBLEP is the same with 2 samples. As it is linear in phase, all comes 8 samples late (0.17 ms); minBLEP would not, but bends the wave's shape, and has no such simple corner. What is beside the harmonics up to 18 kHz, at 48 kHz, in dB:

| | key 45 | key 76 | key 100 |
|---|---|---|---|
| a pulse of 30% (at key 100 the square: -36, at 2x -59, at 4x -76, at 8x -90) | -93 | -92 | -90 |
| a pulse of 1% | -91 | -80 | -74 |
| triangle, saw, any width, any bits | -92 | -92 | -83 to -93 |
| sync, ring, gate | -92 | -92 | -88 to -93 |
| noise in sync | -92 | -87 | -75 |
| the width moved all the way, twice a second (key 88) | | | -86 to -90 |

- **Flat to 18 kHz** (-0.2 dB there, -1.4 at 20); what folds onto 18 kHz comes through 75 dB down.
- So oversampling gains nothing that is heard: at 2x it is -98 (the test voice of [`oversampling.md`](oversampling.md#every-synth-core-has-it)), and works as with every core.
- **A stair whose own steps begin above the band is drawn smooth:** what it would add is not there anyway, and it costs 32 events a cycle.
- **The width moves in a line over a block,** no faster than 0.4 of the wave's own speed, so an edge is met once a cycle. A saw's second one passes the first at 50%, where its place jumps from the cycle's end to its beginning: that is an event too. Without it there were clicks at -58 dB, which the test found.
- **Pitch** within 0.001 cent: an event's time is a `double`, and the phase is set exactly at each.

**What it costs,** on a PC (one core, a note and a block of 64 frames; no Pi answered on 29 December 2026):

| | at 1x | at 2x |
|---|---|---|
| `square` | 0.15 us | 0.29 |
| `retro`: a pulse, a saw | 0.10 | 0.15 |
| two oscillators; sync; a 4-bit triangle | 0.18 to 0.3 | 0.26 to 0.46 |
| two noises, high (Open Hat) | 1.5 | 1.7 |
| the most that a voice can ask for (two high metals, rung) | 4.5 | |
| `pad`; `sid`; `sampler` | 1.0; 3.2; 0.4 to 0.8 | 1.0; 3.2; 0.8 to 1.6 |

It goes by the events: a low note has few. A noise may have several steps a sample, so it has a loop of its own (three times as quick), and 128,000 steps a second at the most, whatever the rate: metal goes an octave down above B5. By the other cores' times on a Pi 4, a usual note should take some 0.3 to 1 us there: reckoned, not measured.

## The analogue synth: `src/cores/analog`

Made on 1 January 2027. The user: "a DX7 rooted synthesizer, even if that makes for a slightly unconventional VA". So the envelopes, the scaling and LFO 1 are the DX7's (`dx7notes.h`, as the pad has them), and the one thing that
most analogue synths have not is its own: one oscillator moves the other's phase, on the scale of an operator's output level. Its sidebands are within 0.3 dB of the Bessel functions.

**The oscillator is a third kind.** The two there were to choose from:

| | For | Against |
|---|---|---|
| `retro`'s (`chiposc`) | 90 dB clean at the plain rate | it goes by events, one note at a time: its lines cannot bend at each sample, as they must when a sine moves them |
| Plaits' variable shape oscillator | made for this | a note at a time too; no phase modulation with its shapes |
| **ours** (`voices.h`) | four notes in a vector, no branch in the loop, the same code for a saw, a pulse, a triangle, forwards and backwards, in sync | 53 to 60 dB on the top keys, at twice the rate; at 4x less |

Each wave is one or two phases that only jump (a saw) or turn (a parabola) where they wrap: a pulse is the difference of two saws, a triangle of two parabolas. So there is one place to round, polyBLEP or polyBLAMP, whatever moves the phase or the width.
**The filter** is four one-pole stages solved without a delay in the loop, linear but for what goes in: that is bent (`x - 4/27 x^3`, held at 1.5), which limits the resonance, makes it sing at a steady level, and is the drive.
A second bend of the same kind sits half way down the stages: since lua-1.8 a driven sound is thick and not only dense (a sine at Drive 50 has a third harmonic at -11 dB). A tanh in each stage would be nearer to a transistor ladder, at several times the cost. Two fours run side by side, so that one works while the other waits.

**What it costs** on a Pi 4 at 1.5 GHz ([`chunkbench.lua`](../tests/hw/chunkbench.lua), 32 notes a TG, us a note a block of 64):

| | |
|---|---|
| in mono: one or two oscillators and the filter; and a sub | 3.3 to 4.9; 5.4 |
| two sines, no filter (Two Operators) | 3.3 |
| with a width, so two filters: two saws; stacks of 3 and 1, 5 and 1 | 6.4; 8.6 to 8.9, 10.0 |
| Seven Saws: 7 and 3, a sub, wide (as it was, mono: 9.4) | 14.0 |
| 32 TGs of 32 notes, a mixture of the voices | 4,890 us of the 2,666 there are: late (3,607 before the widths) |

**Made thicker and brighter** on 1 January 2027, after the user had played it ("thin and slightly dull"). Measured first, with a phrase of each voice beside the DX7's first 32:

| The middle voice: dB of all its sound | 2 to 5 kHz | 5 to 10 kHz | the sides |
|---|---|---|---|
| analogue, as it was | -30 | -51 | mono |
| DX7; pad; retro | -14; -17; -12 | -30; -34; -17 | |
| analogue, now | -17 | -32 | up to -3 where a voice is wide |

- **It was the voices:** their filters were too low. Loudness was the DX7's already, and still is. What the rounding of the corners takes is a third of a dB at 10 kHz (twice the rate), so there is no lift after the mix.
- **Two sides:** a stack's waves go left and right in turn, two single oscillators half the way apart, the louder nearer the middle. What both sides add up to is the sound in mono, to the last bit but one. Two filters, as it is before them that it is put apart. A stack's waves go whole to a side or to the middle: each at a place of its own took a pass for each wave, and 1 µs a note more. Turned to 0, both go on for half a second, till they are alike.
- **The sub** is one more wave at a half or a quarter of Osc 1's step, drift and all.
- **The bass under resonance:** half of it is made good before the filter, which bends it, and the rest after it. All before it, and the bend would leave nothing of the resonance.

**Not taken:** each note at a place of its own (a chord would lean); an envelope of the filter's own (EG 1 by a route: one way for all). Heard by the user after this: "a lot better now".

## The electric piano: `src/cores/epiano`

Made on 1 January 2027, after Frodhes: why it, and how it was brought in, is in [`synthcores.md`](synthcores.md#the-first-an-electric-piano-after-frodhes). What it costs on a Pi 4 (32 notes a TG, us a note a block of 64):

| | |
|---|---|
| any voice; one with two LFOs and two routes | 1.5; 1.65 |
| 32 TGs of 32 notes | 1,291 us of the 2,666 there are: none late |

A note's four modes are one vector, so a mode left out saves nothing; the pickup's curve is worked out for the whole sub-block after them, four samples at a time.

## The piano: `src/cores/piano`

An experiment of [the plan](plan-1.8.md)'s, built on 1 January 2027 from the commuted piano in Faust's copy of the Synthesis ToolKit ([its README](../src/cores/piano/README.md) has how it works and what was changed).

- **What it costs:** 4.75 µs a note a block on a Pi 4 (5.1 with an LFO on the pitch): three times the electric piano, half the limit set for it. 32 TGs of 32 notes are too many (3,741 µs of 2,666); some 700 notes fit.
  Nearly all of it is a loop that goes sample by sample, two strings side by side. Four strings of two notes at once would be some 2.5 to 3, if it is wanted.
- **Measured on a computer, not heard yet:** in tune to 2 cents from 44.1 to 192 kHz; from C2 to C6 a note falls at 10 to 32 dB a second at first, and at 4 to 8 after the first second; the keys within 1 dB of where they are to be.
- **The noise makes the note.** A string takes from the knock only what is at its partials, so chance decides which are loud: with one noise for all, the fundamentals of nine keys from A0 to C5 differed by 24 dB. The best of 200 noises for each key are in `voicing.h`.
- **A moved delay feeds its string:** with the pitch thrown 200 cents up and down hundreds of times a second and hardly any loss, a note grew without end. Above 8 (18 dB over full scale) the string now loses half in each block.
- **What would make it a better piano,** in the order of what it would give: strings that sound along with the pedal down, a third string, a body of more than noise, half a pedal. If it is heard and not liked, take it out.

## The granular synth: `src/cores/grain`

Our own, made on 1 January 2027 by [the plan](plan-1.8.md) ([its README](../src/cores/grain/README.md) has what it does). C++ starts and mixes the grains, as Lua cannot be exact to the sample; the ranges that chance draws from are the voice's
parameters, so Lua, the matrix and each note's own LFOs move them; and a script may ask for single grains, as `sequence` asks for notes with a delay.

- **What it costs** on a Pi 4 (`chunkbench`, 16 notes a TG, a note a block of 64): 1.3 µs for a few grains, 4 to 5.4 for dense clouds (the limit, 8 grains a note), so about 0.6 µs a grain. 32 TGs of 16 notes, a mixture of the voices: 1,977 µs of the 2,666
  there are, none late. Limits: 128 grains a TG, by the notes it may play, so that the CPU guard, which takes notes away, takes grains too.
- **The loop** does eight samples at a time, step by step ([performance.md](performance.md)); before that it was a third dearer. Whether a place is past an end is asked once a block, not for each sample.
- **The loudness** goes by how many there are at once, n: each is (1 + n²)^-1/4, so that few are as loud as they are, and many, which have nothing in common, add up to the same. Within 3 dB from 1 to 60.
- **By chance means exponential waits.** The first version cut the long ones off where the rate had gone up, and 13 % too many came; now the wait that is left is scaled with the rate. The host test counts ten minutes of them.
- **A row at a pitch** needs each grain to begin between two frames: it is begun at the next, and so much further into the sound. Without that 440 Hz would be a mixture of 109 and 110 frames.
- **Of another TG** (stage 27): each TG that is asked for leaves its last chunk in [`tap.h`](../src/audio/tap.h), before its volume, and the granular TG writes that into a ring of its own as its chunk begins. So no TG waits for another, nobody reads what is being written, and a TG nobody asks for costs a test of a number.
  The ring is the TG's (`clips.key` has its number), as two TGs with one source have their own feedback and freeze. Places count up and are made smaller every six hours, so that they never run out of bits. Its length is a power of two: 10.9 s at 48 kHz, 1 MB.
  16 of them on a Pi 4, each playing the TG before it, take some 130 µs a chunk more than the same clouds of a computed sound (641 and 510 of the 2,667 there are).
- **A source beside the others, not one more of File's or Shape's choices,** since it is a number that Take TGs must carry along (`of_tg` in the description).
- **Left out:** grains from the live input (the kernel has none); the whole mix as a source, and another TG's sound in stereo; a filter for each note (the TG's does); lists of grains in a voice (`synth.grain` in a script). Not heard by the user yet.

## The drums: `src/cores/drums`

Our own, made on 1 January 2027 by [the plan](plan-1.8.md) ([its README](../src/cores/drums/README.md) has what a drum is made of). A whole kit on one TG, as a player expects, and not a drum to a TG, which would take eight of sixteen.

Made anew the same day, after it was heard: the kits lacked punch, and the hats and cymbals were thin.

- **What it costs** on a Pi 4 (`chunkbench`, 16 keys struck on each TG, a note a block of 64, in the quarter second after): 6.6 to 8.7 µs in most kits, 10 to 12 where the second sine is on, 3.8 for one drum over the keyboard. It was 2.4 to 3.1, and 6.5 to 7: a stroke is mostly two sounds
  now, each through a filter that moves. A beat with six drums at a time is 4 % of one core. All 16 notes of 32 TGs struck at once do not fit: 3,303 µs of the 2,666 there are (1,998 before). A plain loop, sample by sample, at twice the rate: there is room to make it quicker, if anybody plays that many kits
- **Up to sixteen of one group:** 28 values a drum, 454 in all, the most of any synth here. The description says each row once (`count = 16`, and `each` for what differs); in C++ the names are made of one list too (`GetParamName`).
- **Three decays, each `(exp(-c t) - exp(-c)) / (1 - exp(-c))`,** t from 0 to 1: a multiply and an add, every 16 frames at the doubled rate (0.17 ms), with straight lines between. Time and shape have a number each, so times are in ms (`scale = "time"` in the description), and no longer a DX7's rates, whose curve is always the same.
- **The modulator goes with the bend's decay,** and tone and noise with one volume: a layer has its own of all three.
- **A layer names its drum** (*Layer Of*). The plan's way, that every drum having the key plays, was not taken: a second sound on keys 42 to 46 or 41 to 50 would have needed the same keys as the first, and the drum made for a few keys within another's range (a closed hi-hat among the toms) would have sounded with it.
- **The hats were thin** since six squares through a high-pass at 9 kHz leave only the top. The cutoff is lower, there are twelve squares and some white noise, and a stick of band-passed noise. What was compared, old and new, was loudness as the ear weighs it (kicks and snares 5 to 8 dB more, hats 6 to 10) and the share of each band; **not by ear**.
- **No room:** of 64 sounds at once, the quietest goes.
- **No envelopes, LFOs and routes for each note:** a drum has its own decays. Written down with the other exceptions in [`common.md`](../src/cores/common.md#the-exceptions-there-are).
- **A scale does not reach a kit:** a key says which drum. With one drum over the keyboard it does.
- **Middle C plays:** keys that no drum has play the kit an octave or more away, else a keyboard of 25 or 49 keys would be silent where a player tries it first.
- **Left out:** a send and a filter for each drum of the TG's kind (the same kit on two TGs, with a range of keys each, does it); samples in the same kit (the sampler has kits of files); the curves drawn in the editor.

## Brighter, on every voice

The user heard Brighter as "subtle if present at all" on some voices. Measured on 1 January 2027, a phrase of each factory voice with it at 0 and at 99, as the middle of its spectrum in octaves: next to nothing (under 0.15, and under 3 dB more above 2 kHz) on 69 of 135, among them all 12 of the grains and 15 of 16 electric pianos.

- **A synth's own parameter reaches only some voices.** A filter that is open has no room. A pulse made narrower came out 5 to 14 dB quieter (retro's Jump, Power Up). A bandpass or highpass moved up left its sound behind: the pad's Air and Hollow Wind 15 to 17 dB quieter. So a description can say where a move stops, and in which voices it is not made (`feel`, [`api.md`](../src/cores/api.md)).
- **So the top of the TG's sound is lifted too,** in the stage that all but the DX7 and the square share ([`tgtone.h`](../src/audio/tgtone.h)): up to 15 dB above 1 kHz, 6 dB an octave, and then the whole held at the level it had. Without that bright voices were up to 9 dB louder, and louder is what one hears.
- **What holds the level must be slower than a wave.** A cap on each block of 1.3 ms bent the basses. A mean of 150 ms, begun again with each attack, does not, and has no burst at a note out of silence.
- **Now** three of 135 are, whose sound is all top (the analogue Wind, the grains' Wind, Music Box); a sine with nothing above it (Sub Bass, Analogue Kick) moves by 0.15 to 0.2. Loudness within 4 dB, most within 1.5.

On a Pi 4 with it on all 32 TGs the cost is lost in the noise: under 40 us of the 2,667 that a chunk has. The DX7 is as it was, bit for bit: its modulators do it.
