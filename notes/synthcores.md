# Synth cores: where they live, and how new ones come in

> **Read it** before you add a synth core, move a file of one, or bring in somebody else's synth. What a core must do is in [`api.md`](../src/cores/api.md), how to write one in [`guide.md`](../src/cores/guide.md), why it is so in [`core-design.md`](core-design.md).
> **State:** the layout and its tests are built. The electric piano came in by it (1 January 2027).
> **In short:** all of a synth in one folder of [`src/cores/`](../src/cores/): our code, the upstream's, our changes to it. Two ways in: a submodule with diffs, if the project is a library already; else what makes the sound is cut out into `engine/`,
> which knows nothing of MiniDexed: first bit for bit as the original, then better. Tests keep it tidy, not good intentions.

**Parts:** [The layout](#the-layout), [Which way](#which-way), [Submodule and diff](#submodule-and-diff), [Scavenge and wrap](#scavenge-and-wrap),
[The first: an electric piano, after Frodhes](#the-first-an-electric-piano-after-frodhes), [What is shared by all in a kernel](#what-is-shared-by-all-in-a-kernel),
[Keeping it from sprawling](#keeping-it-from-sprawling).

## The layout

```
src/cores/
  README.md  quickstart.md  guide.md  faq.md  api.md  cores.sh  apply-patches.sh

  square/                   our own code: nothing of others in it (pad/ too)
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/

  sid/                      submodule and diff (sampler/ too)
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/
    upstream/               the submodule, pinned, never edited in place
    patches/                our diffs to it, resid-*.diff, and series, their order

  dexed/                    a fork that is ours: Synth_Dexed, in the tree since its diffs touched most of it
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  coreapi.*  fm_fast*  lua/
    synth_dexed/            edited as any code of ours; its README says what differs from upstream's

  epiano/                   scavenge and wrap (planned)
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/
    engine/                 the scavenged part: a library, that needs nothing of ours
      README.md (names each file here, tools/ too)  LICENSE  PROVENANCE.md  epiano.h  epiano.c  tables.h  tools/
```

- **Always the same names:** `upstream/`, `patches/`, `engine/`. A script, a test or a reader finds them in any core without knowing it.
- **[`src/patches/`](../src/patches/) has the host's diffs alone:** Circle, circle-stdlib, hostap, LuaJIT. At the top only `circle-stdlib/` and `LuaJIT/` are left as submodules.
- **The table in [`upstream_patches.md`](upstream_patches.md)** is still the one list of every diff.
- **Tests stay in [`tests/`](../tests/)** (`tests/host/NAME`, `tests/core-NAME.sh`): what runs them finds them there. What a core costs, and why its engine was taken, stays in [`engines.md`](engines.md).
- **A core that is dropped is one folder deleted,** its tests, and its rows in the notes. That is the test of the layout.

**Not a repository of its own:** a core and the host change together (a row's new field, a new member of `CTGNotes`, every core's test), in one commit. What others can use is an `engine/`, and it can leave the day somebody wants it.

**Not a folder at the top** (`synthcores/`), which was the first plan: it would have changed 134 files for a name, and [`lint.py`](../tools/lint.py) takes what is outside `src/` for other people's code.

**A clone from before 27 December 2026** needs [`tools/submod.sh`](../tools/submod.sh) once; its old `Synth_Dexed/`, `reSID/` and `TinySoundFont/` can be deleted.

## Which way

Ask in this order. The first that fits decides.

| The upstream | Way |
|---|---|
| is an algorithm, a paper or a page of arithmetic | our own code, as the pad |
| can be called as it is: a voice or a chip is an object, and gives samples when asked | submodule and diff |
| has the sound inside an application or a firmware: global state, its own voices, MIDI, effects, screens | scavenge and wrap |
| takes a framework along (JUCE, a plugin SDK), and the sound cannot be had without it | neither, unless the sound comes loose |

In doubt, sketch the diff. **If it would touch most functions of the files we use, it is no diff:** it breaks with every new upstream version, so we would have the work of a fork and none of its freedom. That is what became of Synth_Dexed: 26 diffs, 5,300 lines in 28 of 33 files, of which only two could be left out alone, and 25 stopped at upstream's next three commits. So its source is ours now.

| | Submodule and diff | Scavenge and wrap |
|---|---|---|
| Upstream's code | whole, in a submodule | only what makes the sound, copied in once |
| Our changes | diffs, one a subject | ordinary commits to `engine/` |
| A newer upstream | move the pin, see that each diff still applies | read what changed in the files we took from, and take over by hand what is worth it |
| A fix offered back | the diff | written again for their code |
| Can go wrong | the patches grow into a fork | it drifts from the original and nobody can say how: hence the reference, below |

**Both, before anything else:** the licence allows a GPL-3.0 kernel; the sound is worth it, heard from the original; and a rough cost for a note.

## Submodule and diff

As the SID has it ([`upstream_patches.md`](upstream_patches.md), and `core.mk` of [`sid`](../src/cores/sid/core.mk)): pinned at a commit, each change of ours a diff with its row and its reason, fixes kept apart from what
only suits us. The pin, and why that version, goes in the core's row in [`engines.md`](engines.md).

## Scavenge and wrap

Three layers, and each knows only the one below:

| Layer | Has | Knows of |
|---|---|---|
| the host | which note plays, pedals, glides, bend, tunings, a note's LFOs, envelopes and routes, menus, files, effects | the contract |
| the wrapper: `tonegenerator.cpp`, `lua/` | the core. Parameters in units for people, turned into the engine's; one engine voice for each note of `CTGNotes` | the contract, and `engine/`'s header |
| `engine/` | one voice, and what comes after the voices if that is part of the instrument | the C library |

### What is taken and what is left

| Take | Leave: the host has it |
|---|---|
| the model of one voice; its tables, and what makes them; what the notes share after their sum, if it is the instrument (a pickup's load, a cabinet) | voice allocation and stealing, event queues, MIDI, pedals, mono, bend smoothing, LFOs, modulation envelopes, presets, effects, resampling, screens, everything for the original's processor |

An envelope or a decay that comes out of the model is the sound, and stays. An LFO beside it goes. What the host lacks (below, a half pedal) is noted and left out: the contract is widened later, for more than one core.

### The rules for `engine/`

They make it usable in somebody else's synth, and they are what the contract asks for anyway:

1. **It includes its own files and the C library's,** no `circle/`, nothing of `src/` or of the wrapper. C99, or C++ with no exceptions, no RTTI and no STL.
2. **No state outside what it is given.** Two TGs render at the same moment on two processor cores. Only constants may be global.
3. **It takes no memory, reads no file, logs nothing.** The caller has the memory; what depends on the sample rate is worked out in an init function, not in the render.
4. **The sample rate is an argument.** Ours goes from 22.05 to 192 kHz, and is multiplied by the oversampling.
5. **Any number of frames up to a stated most,** so any host's block fits.
6. **Parameters are plain numbers with a unit,** each with its range in the header, and held to it by the engine.
7. **The same input gives the same samples.** Noise has its seed in the voice.
8. **All its names begin with its own** (`epiano_`, or in C++ a namespace `epiano`). The header of a C engine has `extern "C"` for C++, or the kernel does not link.
9. **It does not `assert`:** on a Pi that stops the synth. It limits what it is given.

The interface that comes of it is small, and about the same for every engine:

```c
void epiano_rate_init (epiano_rate_t *, float sample_rate);			/* once for each rate, shared by all TGs */
void epiano_strike (epiano_voice_t *, const epiano_rate_t *, const epiano_params_t *, float key, float velocity);
void epiano_pitch (epiano_voice_t *, const epiano_rate_t *, float key);	/* a bend, a glide, a tuning */
void epiano_damp (epiano_voice_t *, float amount);				/* 0: free, 1: the felt is on it */
float epiano_render (epiano_voice_t *, float *add_to, unsigned frames, float gain_from, float gain_to);	/* returns its level */
void epiano_body_render (epiano_body_t *, float *samples, unsigned frames);	/* after the voices' sum */
```

**Rules 1, 2, 3 and 8 are checked by a script, not by a reader:** [`tools/corecode.sh`](../tools/corecode.sh), which the host test `corecode` runs on every `engine/` there is. It compiles it alone, for this computer and for a Pi, with only its own folder to
include from, and looks at the objects with `nm`. A symbol in `.data` or `.bss` is state. An undefined one that is not on a short list (`memcpy`, `sinf`, `expf` ...) is a dependency. A public name without the prefix is a clash to come.

### Where it came from

`PROVENANCE.md` beside the code, so that `engine/` can be lifted out with its papers: the upstream's address, author and licence; **the commit**; each file of ours with the file and functions it is from; what was
left out; what was changed in the sound, and why; how to make the tables again. Each file keeps the author's copyright and SPDX line, and says that it was changed, and when, as the GPL asks.

### The steps, and the proof

The danger of this way is a copy that sounds *nearly* right, with nobody able to say which of forty edits did it. So **cut first, bit for bit; improve after.**

| Step | What | Done when |
|---|---|---|
| 1 Reference | the original, built on a PC at its commit, outside this repository. Notes over the keys, velocities and parameters written as raw samples | a script makes them again; their hashes, and a few short renders, are in `tests/host/NAME/`. What adds noise after the voices (a dither) is not in the reference: it is taken before that |
| 2 Cut | `engine/`, by the rules, still with the original's arithmetic and sample rate | **the same samples as the reference,** the test `corecode` passes |
| 3 Cost | a small loop on the real Pi: a note, a block | under 5 us a note for 64 frames, or a known way to get there. If not, stop here: little is lost |
| 4 Rate | any sample rate, and floats if they are quicker | at the original's rate within a stated error of step 2; at others the same pitch, decay and spectrum, measured |
| 5 Wrap | [`tools/new-core.sh`](../tools/new-core.sh), then the class and the description, `draft = true` | the core's host test ([`everycore.h`](../tests/host/cores/everycore.h)), `run-core.sh` alone and beside the DX7; what all synths have in common is there, or its exception written ([`common.md`](../src/cores/common.md)) |
| 6 Voices | factory voices, levels, menus, its README | heard on a Pi, and beside the original |
| 7 Release | by [`guide.md`](../src/cores/guide.md#releasing) (Releasing) | the user takes `draft` away |

Each step is a commit or a few, with the tests passing. Once step 4 has changed the samples on purpose, the test's reference is step 2's, and the stated error is what it holds the engine to.

## The first: an electric piano, after Frodhes

[Frodhes](https://github.com/leonardoMirabal/frodhes) by Leonardo Mirabal: a physical model of a tine piano, written for a small keyboard's processor. Brought in on 1 January 2027 at commit `c57960d4`, as [`src/cores/epiano`](../src/cores/epiano/README.md);
[`engine/PROVENANCE.md`](../src/cores/epiano/engine/PROVENANCE.md) has what is from where, what was changed and what was left out.

**How it sounds:** a hammer's push, from a table by velocity, sets up to four modes of a tine and its tone bar ringing. Their sum moves before a magnetic pickup, whose curve makes the bark. All notes then go through the pickup's
electrical load and the cabinet's filters. There are no samples in it: the tables come from Python scripts that solve the physics for each key.

**Why it is no submodule:** the sound is one file of 3,200 lines inside 1,400 of firmware, plugins, effects and screens, with 60 variables outside any function, every knob among them.

**How the cut went, against the steps above:** the original falls in two. **What a strike does** is a thousand lines of integer code, each number of it tuned by its author: that came over as it is, by a script that took the functions, dropped the paths not
compiled and turned the globals into an argument, and gives the same numbers to the last bit in 5,880 strikes. **What sounds** is a hundred lines: they were written anew in floats for any rate at once, with no exact cut of the integers in between, since step 2's proof was to be had
otherwise: the strike by its numbers, the sound by the difference of two renders (50 to 75 dB below the note). It works where a model's state is small and its start is where the knowledge is; an engine whose loop is the knowledge is
cut first.

| Where the contract and a piano did not quite meet | What was done |
|---|---|
| a key struck again while it sounds: a tine has one body | `Strike` looks for a note of that key that no finger is on, takes its tine, and ends it ([an exception](../src/cores/common.md#the-exceptions-there-are)). If the knobs have moved since, the old note goes on by itself |
| what a route makes of a knob is known in a block, not in `StartNote` | the strike waits for the note's first block |
| a place taken while it sounds is for another tine | the old voice is copied away and fades for 96 samples |
| a half pedal, a key's release velocity, the pedal's thud | left out: the host has none of them ([`open.md`](open.md#synth-cores)) |
| keys outside 21 to 108 | the nearest's table, tuned |

**Names and licence:**

- **`engine/` is GPL-3.0-only,** where our own code is "version 3 or later": only its author can allow more. For who uses or passes on a kernel nothing changes: it is GPL-3 now. What goes is the "or later": a kernel with this core cannot move to a
  later GPL. Leave the core out and that is back, so no other file changes its licence, the wrapper's neither.
- **The name "Frodhes" and its logo are not free,** and a changed version may not have it in its name (the project's `LICENSING.md`); "Rhodes" is a trademark. So the core is `epiano` (the user, 27 December 2026), its README says "based on Frodhes", and no voice is called by either.
- **The scripts that make the tables did not come along** (150 KB, with numpy and scipy): the tables are taken out of the original's as they are, by [`tools/tables.py`](../src/cores/epiano/engine/tools/tables.py).

## Sources to come

Read on 28 December 2026, for synths of the second way after the piano. The reports are in `notes-local/synth-sources-2026-12-28/`, not in the repository.

**DaisySP is not taken as a library.** Its best part for a VA is a port of Plaits' oscillator, which lost Plaits' smoothing of the parameters over a block, and has bugs of its own. Its ladder filter is
slow (each step waits for the last), its `Svf` an old Chamberlin with a ceiling near 16 kHz, and its LGPL modules (a separate repository) are broken at our levels or bring nothing. Take from where DaisySP took.

**Mutable Instruments' `eurorack`, with `stmlib`, is the family to take from** (read at `f4cfa76`, `stmlib` at `d18def8`). By Emilie Gillet. Each module's code is portable C++: VCV Rack builds them all for PCs.

| Module | What it would give | To know before |
|---|---|---|
| `stmlib` | shared by all: PolyBLEP, `ParameterInterpolator` (a parameter ramped over a block), a TPT `Svf`, fast approximations | taken a header at a time, with what it includes |
| Plaits (`dsp/engine`, `dsp/engine2`) | 16 engines: VA, waveshaping, 2-op FM, grain and formant, additive, wavetable, chords, speech, swarm, noise, particle, string, modal, bass drum, snare, hi-hat; then 6 more: VA with a filter, phase distortion, 6-op FM, wave terrain, string machine, chiptune | 48 kHz, blocks of 12; a cap at a quarter of the rate. The 6-op FM reads DX7 voices of 128 bytes: a check of ours, not a synth for us |
| Braids | Plaits' forerunner: many oscillators, a few with a character Plaits has not | mostly done again, better, in Plaits |
| Rings | modal and string resonators: plucked, bowed, bells | written for one voice on a 168 MHz processor; few voices on a Pi? |
| Elements | a whole modelled voice, exciter and resonator | 32 kHz; heavier than Rings |
| Clouds, Beads, Warps | granular, cross-modulation, a vocoder: effects, not voices | Clouds' and Beads' buffers |
| Tides, Stages, Marbles | slopes, envelopes, random | modulation, for the host, if at all |

**Licences** (its `README.md`): **MIT for the STM32 modules,** which are all of the above; GPL-3 for the AVR ones (Grids, Edges, Branches), and for the desktop tests in each module's `test/`, which we do not take. Each file is still
looked at as it is taken. Either goes into a kernel of ours, and an MIT `engine/` stays free outside it.

**Each is one voice** at a fixed rate, with a few macro controls (timbre, morph, harmonics) where a knob or CV went: the steps above still hold, step 3 most of all. Take from the original at a commit, not from a fork (Parasites,
Audible Instruments, DaisySP), and say so in `PROVENANCE.md`.

**The first VA,** by the DaisySP report: the oscillator of Plaits' `variable_shape_oscillator.h` (shape, pulse width, a band-limited hard sync), with `stmlib`'s `polyblep.h` and `parameter_interpolator.h`, and a TPT filter, ours or `stmlib`'s.
Its cost, worked out and not measured: 3 to 4.5 us a note for 64 frames on a Pi 4.

## What is shared by all in a kernel

| Shared | So | Checked by |
|---|---|---|
| **the size:** 8 MB with its static data (`KERNEL_MAX_SIZE`; 6 until 1 January 2027) | a Pi 4's kernel with the DX7 alone has 5.8 MB, with all eleven synths 7.8. Of it 1.8 MB is the Lua modules' text. All in one kernel is possible ([measured](plan-1.8.md#the-kernels)); how they are packaged is decided with the release. A new core is made and tried in a kernel of its own (`SYNTH_CORE=NAME`) | the build |
| **the names in C++:** the linker takes one of two classes' inline functions of the same name, without a word. reSID has a `Filter` and a `Voice` outside any namespace | our code is in the core's namespace, an `engine/`'s names have its prefix. Two upstreams that clash: one is included inside its core's namespace, as TinySoundFont is | [`corecode.sh`](../tools/corecode.sh) `clash`, in `run-core.sh` with several cores |
| **the include folders:** one list for the whole kernel | a core adds none: with two headers of one name one core gets the other's (tried: it did not compile) | review: only the DX7 adds any (its upstream needs them); the others include by path |
| **the names of the Lua modules** | another name | host test `cores` |

## Keeping it from sprawling

| Rule | Checked by |
|---|---|
| a core's folder has the names above and its own sources, and not both `upstream/` and `engine/` | `cores` |
| a submodule of a synth is `src/cores/NAME/upstream`; none new at the top; no diff of a core's in `src/patches/` | `cores` |
| each diff has its row, each core its README | `doclists` |
| `patches/series` names each diff, and no other | `cores` |
| the diffs are on, whatever a checkout did | `corepatches`, and each build |
| `engine/` stands alone, and has `PROVENANCE.md` (with a commit) and `LICENSE` | `corecode` |
| the host names nothing of a core's; no core includes, builds or requires another's files | `cores` |
| code goes to the host only when two cores need it | review |
| a core is a `draft` until heard, measured and played; one that nobody finishes is deleted, and [`history.md`](history.md) says where it was | review |
| a release has the DX7 unless decided otherwise: a core in the repository is no promise of one in the kernel | [`open.md`](open.md#synth-cores) |

**One new core at a time,** through to step 6 or deleted, before the next is begun. After the piano, look again at this note: what the second way really took, and what of the piano's wrapper a second one would copy.
