# Synth cores: where they live, and how new ones come in

A plan of 27 December 2026, **not built yet**: the folders are still as [`src/README.md`](../src/README.md) says. It has the layout that all cores
move to, the two ways to bring in somebody else's synth, and the first core by the second way, an electric piano.

What a core must do is settled, and is not repeated here: [`src/cores/api.md`](../src/cores/api.md) is the contract, [`guide.md`](../src/cores/guide.md) how to write one,
[`core-design.md`](core-design.md) why it is so.

## In short

- **One folder a synth,** in `synthcores/` at the top of this repository, with everything of that synth: our code, the upstream's code, and our changes to it.
- **Two ways in.** *Submodule and diff*, if the project is already a library: the SID, the sampler, the DX7. *Scavenge and wrap*, if the synth has to be cut out of an
  application: the part that makes the sound becomes a small library of its own, `engine/`, that knows nothing of MiniDexed.
- **The order:** the move first, with not a byte of the sound changed. Then the checks that keep it tidy. Then the piano.

## Why not a repository of its own

A core and the host change together: a row's new field, a new member of `CTGNotes`, and every core's test run in one commit. With two repositories each such change is
two commits and a pin, and a build of an old version has to find the pair that fits. Nobody but us could use a core without the host anyway. What others can use is an
`engine/`, and it can leave for a repository of its own the day somebody wants it: it depends on nothing here.

## The layout

```
synthcores/
  README.md  quickstart.md  guide.md  faq.md  api.md  cores.sh     (from src/cores/)

  square/                   our own code: nothing of others in it (pad/ too)
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/

  sid/                      submodule and diff (sampler/ and dexed/ too)
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/
    upstream/               the submodule, pinned, never edited in place
    patches/                resid-*.diff, from src/patches/

  epiano/                   scavenge and wrap
    README.md  core.mk  tonegenerator.h  tonegenerator.cpp  lua/
    engine/                 the scavenged part: a library, of nobody's but its own
      README.md  LICENSE  PROVENANCE.md  epiano.h  epiano.c  tables.h  tools/
```

- **Always the same names:** `upstream/`, `patches/`, `engine/`. A script, a test or a reader finds them in any core without knowing it.
- **`src/` is the host alone,** and `src/patches/` keeps what is the host's: Circle, circle-stdlib, hostap, LuaJIT. At the top only `circle-stdlib/` and `LuaJIT/` are left as submodules.
- **The diffs keep their names** (`resid-render.diff`), so the table in [`upstream_patches.md`](upstream_patches.md) stays the one list of them.
- **Tests stay in [`tests/`](../tests/)** (`tests/host/NAME`, `tests/core-NAME.sh`): what runs them finds them there. What a core costs, and why its engine was taken, stays in [`engines.md`](engines.md).
- **A core that is dropped is one folder deleted,** its tests, and its rows in the notes. That is the test of the layout.

## Which way

Ask in this order. The first that fits decides.

| The upstream | Way |
|---|---|
| is an algorithm, a paper or a page of arithmetic | our own code, as the pad |
| can be called as it is: a voice or a chip is an object, and gives samples when asked | submodule and diff |
| has the sound inside an application or a firmware: global state, its own voices, MIDI, effects, screens | scavenge and wrap |
| takes a framework along (JUCE, a plugin SDK), and the sound cannot be had without it | neither, unless the sound comes loose |

In doubt, sketch the diff. **If it would touch most functions of the files we use, it is no diff:** it breaks with every new upstream version, so we would have the work of a fork and none of its freedom.

| | Submodule and diff | Scavenge and wrap |
|---|---|---|
| Upstream's code | whole, in a submodule | only what makes the sound, copied in once |
| Our changes | diffs, one a subject | ordinary commits to `engine/` |
| A newer upstream | move the pin, see that each diff still applies | read what changed in the files we took from, and take over by hand what is worth it |
| A fix offered back | the diff | written again for their code |
| Can go wrong | the patches grow into a fork | it drifts from the original and nobody can say how: hence the reference, below |

**Both, before anything else:** the licence allows a GPL-3.0 kernel; the sound is worth it, heard from the original; and a rough cost for a note.

## Submodule and diff

As it is done now ([`upstream_patches.md`](upstream_patches.md), and `core.mk` of [`sid`](../src/cores/sid/core.mk)): pinned at a commit, each change of ours a diff with its row and its reason, fixes kept apart from what
only suits us. Only the places change. The pin, and why that version, goes in the core's row in [`engines.md`](engines.md).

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
8. **All its names begin with its own** (`epiano_`).

The interface that comes of it is small, and about the same for every engine:

```c
void epiano_rate_init (epiano_rate_t *, float sample_rate);			/* once for each rate, shared by all TGs */
void epiano_strike (epiano_voice_t *, const epiano_rate_t *, const epiano_params_t *, float key, float velocity);
void epiano_pitch (epiano_voice_t *, const epiano_rate_t *, float key);	/* a bend, a glide, a tuning */
void epiano_damp (epiano_voice_t *, float amount);				/* 0: free, 1: the felt is on it */
float epiano_render (epiano_voice_t *, float *add_to, unsigned frames, float gain_from, float gain_to);	/* returns its level */
void epiano_body_render (epiano_body_t *, float *samples, unsigned frames);	/* after the voices' sum */
```

**Rules 1, 2, 3 and 8 are checked by a script, not by a reader:** a host test compiles each `engine/` alone, with only its own folder to include from, and looks at the object with `nm`. A symbol in
`.data` or `.bss` is state. An undefined one that is not on a short list (`memcpy`, `memset`, `sinf`, `expf` ...) is a dependency. A public name without the prefix is a clash to come.

### Where it came from

`PROVENANCE.md` beside the code, so that `engine/` can be lifted out with its papers: the upstream's address, author and licence; **the commit**; each file of ours with the file and functions it is from; what was
left out; what was changed in the sound, and why; how to make the tables again. Each file keeps the author's copyright and SPDX line, and says that it was changed, and when, as the GPL asks.

### The steps, and the proof

The danger of this way is a copy that sounds *nearly* right, with nobody able to say which of forty edits did it. So **cut first, bit for bit; improve after.**

| Step | What | Done when |
|---|---|---|
| 1 Reference | the original, built on a PC at its commit, outside this repository. Notes over the keys, velocities and parameters written as raw samples | a script makes them again; their hashes, and a few short renders, are in `tests/host/NAME/` |
| 2 Cut | `engine/`, by the rules, still with the original's arithmetic and sample rate | **the same samples as the reference,** the `nm` test passes |
| 3 Cost | a small loop on the real Pi: a note, a block | under 5 us a note for 64 frames, or a known way to get there. If not, stop here: little is lost |
| 4 Rate | any sample rate, and floats if they are quicker | at the original's rate within a stated error of step 2; at others the same pitch, decay and spectrum, measured |
| 5 Wrap | [`tools/new-core.sh`](../tools/new-core.sh), then the class and the description, `draft = true` | the core's host test ([`everycore.h`](../tests/host/cores/everycore.h)), `run-core.sh` alone and beside the DX7 |
| 6 Voices | factory voices, levels, menus, its README | heard on a Pi, and beside the original |
| 7 Release | by [`guide.md`](../src/cores/guide.md#releasing) (Releasing) | the user takes `draft` away |

Each step is a commit or a few, with the tests passing. Once step 4 has changed the samples on purpose, the test's reference is step 2's, and the stated error is what it holds the engine to.

## The first: an electric piano, after Frodhes

[Frodhes](https://github.com/leonardoMirabal/frodhes) by Leonardo Mirabal: a physical model of a tine piano, written for a small keyboard's processor. Read and compiled on 27 December 2026 at commit `eb8d93d3`.

**How it sounds:** a hammer's push, from a table by velocity, sets up to four modes of a tine and its tone bar ringing. Their sum moves before a magnetic pickup, whose curve makes the bark. All notes then go through the pickup's
electrical load and the cabinet's filters. There are no samples in it: the tables come from Python scripts that solve the physics for each key.

**Why it cannot be a submodule:** the sound is one file of 2,900 lines (`firmware/src/rhodes.c`) inside 1,357 files of firmware, plugins, effects and screens, and it has 60 variables outside any function, among them its voices and
every knob. A diff would touch nearly every function.

**Why it is a good first one:** `rhodes.c` compiles by itself on a PC, and needs nothing but `memcpy`. Code and tables are 156 KB, its reed piano's among them; the largest kernel that we build (all five cores) has some 320 KB left. A voice is 568 bytes. On this PC a voice
takes 0.8 us for 64 frames, ten at once. That says nothing sure of a Pi, hence step 3.

| It has | The core `epiano` |
|---|---|
| 10 voices, stealing, an event ring, load shedding | left out: `CTGNotes` |
| 44.1 kHz, fixed in the tables (each mode's sine, cosine and decay for a sample) | tables with frequencies in Hz and decays in seconds, the coefficients worked out by `epiano_rate_init`. The hammer's rate, the pickup's gain (it is a difference between two samples), the filters and the ramps go by the rate too |
| `int32` and `int64`, as its processor has no floats | kept for steps 2 and 3. In floats four voices or modes at once may be quicker on a Pi; a bass mode's slow decay needs care in 32 bits |
| bend by a short series, good near the key | worked out from the pitch, once a block and only if it moved: our glides go over octaves |
| the pickup's load and the cabinet, after the sum | `epiano_body_render`, one for each TG, cleared in `OnClear` |
| a seed of noise for all voices | one in each voice. So the reference has one note at a time where there is noise |
| stereo by key (SPREAD) | mono first. `Channels` can become 2 later: no file knows of it |
| compressor, drive, tremolo, phaser, chorus, delay, reverbs | left out: the host's effects and modulation. (A tremolo is a route to the level) |
| a reed piano, vibraphone and marimba | left out now. The bars are a file of their own upstream, and may be a core of their own |

**What the voice has,** to begin with: `type` (stage, suitcase, early felt, bell), `tone`, `bark`, `bell`, `hammer`, `decay`, `release`, `noise`, `level`, `coarse`, `fine`. In the original all but the pitch are read as the
key is struck, and act on the next note. Pitch and level get `move = "note"` at once. A `tone` or `bark` that moves under a held note would be new, and is tried by ear in step 6.

**Where the contract and a piano do not quite meet:**

- **A key struck again while it sounds.** A tine has one body: the new blow adds to the old swing. `CTGNotes` gives the key a second note, which would be a second tine, too loud and beating with the first. The core can do it alone: `StartNote` looks for
  a note of its own with that key, takes over its tine and ends the other. To be tried first in step 5.
- **A place taken while it sounds** (`bIdle` false) is usually for another key, and a tine cannot go on as another one. So each note keeps the old voice for one block more, fading, as the original does over 64 samples.
- **A half pedal and a key's release velocity:** the host has neither (a pedal is up or down). The original has both. Left out, and noted in [`open.md`](open.md) if missed.
- **Keys outside 21 to 108** have no table: the nearest, tuned.

**Names and licence:**

- **It is GPL-3.0-only,** where our own code is "version 3 or later". For who uses or passes on a kernel nothing changes: it is GPL-3 now. What goes is the "or later": a kernel with this core cannot move to a
  later GPL. Leave the core out and that is back, so no other file changes its licence, the wrapper's neither.
- **`engine/` is GPL-3.0-only too,** as it is a changed copy: only the author can allow more. So a GPL-3 project may use it, a closed one not, and one under MIT only if the whole goes out under GPL-3. If it is to be freer than that: ask the
  author, whose `rhodes.c` is by the project's own account, or write the model anew from the physics, which is another project.
- **The name "Frodhes" and its logo are not free,** and a changed version may not have it in its name (the project's `LICENSING.md`); "Rhodes" is a trademark. So the core is `epiano` (the user, 27 December 2026), and its README says "based on Frodhes".
- **One function, `rh_retune`, is after another author's** (genkigenki). The upstream has its own version of it as well (`FR_OWN`). We need neither.
- **The tables' scripts come along** in `engine/tools/` (some 150 KB with their numbers): they are the tables' source, and step 4 has to change what they write. They need numpy and scipy, so the tables are committed and the build does not run them.

## The move, first of all

So that it can be checked, nothing else changes in these commits: **the compiled code of a DX7 kernel and of one with all five cores is the same before and after** (the objects compared, but for file names in them).

| Step | What |
|---|---|
| 1 | **The patches' stamp, a fault that is there now.** [`apply-patches.sh`](../src/patches/apply-patches.sh) notes in the submodule's git directory which diffs it put on, and believes that note. `git submodule update -f`, which [`tools/submod.sh`](../tools/submod.sh) runs, takes the diffs off and leaves the note: tried in a small repository, the script says "yes" over an unpatched tree. Moving a submodule in a clone that has it does the same. So it has to look at the tree as well |
| 2 | `src/cores/` to `synthcores/`: the folder, and every path to it. 134 files name it, nearly all of them tests, notes and headers; the ones that work with it are [`src/Makefile`](../src/Makefile), [`src/LuaJIT.mk`](../src/LuaJIT.mk), [`embed.py`](../src/lua/embed.py), [`cores.sh`](../src/cores/cores.sh), `new-core.sh`, `corecheck.lua`, `lint.sh` and the host tests' `lib.sh` |
| 3 | reSID and TinySoundFont to their cores' `upstream/`, their nine diffs to `patches/` |
| 4 | Synth_Dexed and its 26 diffs the same. Apart, as it reaches furthest: the patch editor's build and its list of sources (`built-from`), the render tools, a dozen host tests |
| 5 | the checks below, and this note's layout taken into `synthcores/README.md` |

To know before starting:

- **Every clone needs `git submodule sync` and `tools/submod.sh` after steps 3 and 4,** the build clones too, and is left with the old folders (`reSID/` ...), which git does not remove. `submod.sh` should say so; deleting them is for whoever owns the clone.
- **[`sync-to-build-clone.sh`](../tools/sync-to-build-clone.sh)** knows submodules by the first part of their path, and clears old `.d` files in `src/` only. Both have to learn of `synthcores/`.
- **Keep the submodules' names** in `.gitmodules` and change only the path: a clone then uses what it has fetched.
- **Finish or merge open branches that touch a core first.** Git follows a renamed file, not a new one in an old folder.
- It reaches every build, so this is one of the times for the full QEMU suite, a build for every Pi, and the Pi with `deploy.py try`.

## Keeping it from sprawling

What is only written down is forgotten, so most of it is the host tests' (`cores`, `doclists`, and one for `engine/`):

| Rule | Checked by |
|---|---|
| a core's folder has the names above and its own sources, and not both `upstream/` and `engine/` | `cores` |
| a submodule of a synth is `synthcores/NAME/upstream`; none new at the top | `cores` |
| each diff has its row, each core its row in the README | `doclists` |
| `engine/` stands alone, and has `PROVENANCE.md` (with a commit) and `LICENSE` | the new test |
| the host names nothing of a core's, and no core another's | `cores` (the first half is there now) |
| code goes to the host only when two cores need it | review |
| a core is a `draft` until heard, measured and played; one that nobody finishes is deleted, and [`history.md`](history.md) says where it was | review |
| a release has the DX7 unless decided otherwise: a core in the repository is no promise of one in the kernel | [`open.md`](open.md#synth-cores) |

**One new core at a time,** through to step 6 or deleted, before the next is begun. After the piano, look again at this note: what the second way really took, and what of the piano's wrapper a second one would copy.
