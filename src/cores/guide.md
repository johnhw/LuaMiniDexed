# Writing a synth core: the guide

How the parts of a core go together, in the order in which you meet them, and how to decide what is not obvious. Do the
[quickstart](quickstart.md) first. The exact rules are in [`api.md`](api.md); what goes wrong is in the [FAQ](faq.md).

- [The whole](#the-whole)
- [Which engine](#which-engine)
- [The voice](#the-voice)
- [The sound](#the-sound)
- [What a TG can be told](#what-a-tg-can-be-told)
- [What it may cost](#what-it-may-cost)
- [Files, and what takes long](#files-and-what-takes-long)
- [Lua of its own](#lua-of-its-own)
- [Beside other cores](#beside-other-cores)
- [Testing](#testing)
- [On the Pi](#on-the-pi)
- [Releasing](#releasing)

## The whole

```mermaid
flowchart LR
    description["The description, data only<br/>src/cores/pad/lua/pad.lua"]
    host["The host makes of it: voices and banks, files,<br/>menus, targets for CCs and routes, undo<br/>src/lua/synthcore.lua"]
    code["Lua of its own, if it needs any<br/>src/cores/pad/lua/samples.lua"]
    class["The class CToneGenerator<br/>src/cores/pad/tonegenerator.h"]
    notes["Notes, pedals, glides, tunings<br/>src/audio/tgnotes.h"]
    engine["The engine: shares out the TGs, mixes them<br/>src/core/synthengine.cpp"]

    description --> host
    code --> host
    host -->|"a voice: one number for each parameter"| class
    host -->|"notes, controls"| notes
    notes -->|"StartNote, RenderBlock"| class
    class -->|"samples"| engine
```

**There is one object of your class for each TG that plays your synth, and one voice in it.** All the TG's notes play that voice: a TG is one part of the
performance, as a channel of a multitimbral synth is. Eight TGs are eight objects that know nothing of each other.

**Lua has the voice.** It keeps every value, loads and saves them, and tells the class: first the whole voice, then each change. The class never says what it has,
and does not know where a value comes from: a file, a knob, an undo, a curve on its way.

**A parameter is written once, in the Lua:** its name, range, default, label and choices. What C++ has of it is made from that at each build, in the core's `params.h`: its number
(`filter.cutoff` is `ParamFilterCutoff`), its name, its default, and a choice's names (`FilterLow12`). The order is the Lua's; files go by the names, so it may change.

## Which engine

| You have | Do |
|---|---|
| an idea, and the DSP in your head | begin from `square`, as the quickstart does |
| a C or C++ library that renders a voice or a note | derive from `CTGNotes` all the same, with one of the library's voices for each note ([`sampler`](sampler/tonegenerator.h) does) |
| an emulated chip with a few voices of its own | one whole chip for each note ([`sid`](sid/tonegenerator.h)): each note can then have every oscillator, and the notes' rules stay the host's |
| a synth with voice allocation, pedals, bend and tunings inside it, that must stay | derive from `CTGBase`, as the DX7 does. It is far more work: [`api.md`](api.md#the-class-ctonegenerator) lists what `CTGNotes` would have done |

Of a library, look at first:

- **Does it take memory, lock or do file work as it renders?** It must not, on the audio cores. Give it its memory as it is made.
- **What does a note cost, in the worst voice a user can make?** See [What it may cost](#what-it-may-cost).
- **Its licence.** The kernel is GPL-3.0-or-later as a whole, or version 3 only with a core that is.
- **Global state.** Two TGs render at the same moment on two processor cores, so tables may be shared and state may not.

Bring it in as a git submodule, `upstream/` in the core's folder, untouched, with your changes as diffs in `patches/` beside it, their order in `patches/series`, and
`$(call upstream,NAME)` in `core.mk` ([`sid/core.mk`](sid/core.mk); [`notes/upstream_patches.md`](../../notes/upstream_patches.md#how-they-are-applied)). Include its headers by path (`"upstream/src/sid.h"`), not by an `-I`. If the sound has to be cut out of an application, there is another way: [`notes/synthcores.md`](../../notes/synthcores.md#scavenge-and-wrap).

## The voice

A parameter is a row: path, kind, default, and how it is shown.

```lua
{ "cutoff", "number", 80, min = 0, max = 127, label = "Cutoff", unit = "st", move = "audio" },
```

**Choose the units for the ear, not for the code.** The number is what people read, what a file has, and what a knob steps through. Equal steps should be heard as equal steps: semitones, not Hz;
dB, not a gain; a time on a scale of 0 to 99 that your code turns into ms. The class does the conversion when the value comes, once.

**Think hardest about paths, kinds and defaults.** They can never change once the core is released, as every saved voice has them. Labels, `step`, `init`, the order and the menus
can change at any time. A default is what a file that does not say means, so it should be the plain value (no detune, no modulation, filter open). What is nice to begin with goes in `init`.

**Group what belongs together.** `{ group = "osc", count = 3, label = "Osc", ... }` gives `osc1.width` to `osc3.width`, a menu for each, and press and turn from one to the next. A group is what Copy, undo and
Randomize see as a unit, too.

**`move` says how a parameter may be moved while it plays:**

| `move` | The class is given | Choose it if |
|---|---|---|
| `"note"` | the same, and for each note a value of its own (below) | it is what a note is: its pitch, its cutoff, its level |
| `"audio"` | a value in each chunk, on the audio core, between the steps too | a change in every chunk is cheap and does not click |
| `"step"` (if nothing is said) | whole steps, from the main loop, up to 200 a second | each change costs something, or steps are part of it |
| `"no"` | only what a person sets | a change restarts something: a file, a table |

**What stays when the voice changes is not the voice's:** the SID's chip, 6581 or 8580. That is a setting of the TG's, a row in `tg`. The class sees no difference: it
is one more number after the voice's (`ParamChip`).

**Factory voices** are written as people would save them: only what is not at its default. Twelve that show the range of the synth are better than a hundred. The first one
is what everybody hears first, on a TG that has just been turned to your synth.

## The sound

`CTGNotes` (in [`tgnotes.h`](../audio/tgnotes.h)) decides which note plays on what key, holds it by the pedals, glides it and lets it go. You are given notes numbered from 0 to `MaxVoices - 1`, and keep an array of
your own beside them.

```cpp
void CToneGenerator::StartNote (unsigned i, bool bIdle)		// a note starts
void CToneGenerator::ReleaseNote (unsigned i)			// its key and pedals have let it go
void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)	// add 64 frames (or more: oversampled) of all of them
float CToneGenerator::GetLevel (unsigned i) const		// how loud it is now
```

A render is nearly always this:

```cpp
void CToneGenerator::RenderBlock (float *pOut, unsigned nStride, unsigned nFrames)
{
	const float fShared = SharedPitch ();
	for (unsigned i = 0; i < MaxVoices; i++)
	{
		if (!IsOn (i)) continue;
		const float fHz = Hz (NotePitch (i, fShared, nFrames) + Vibrato (i));	// with glide, bend, detune, tuning; the wheel
		// ... add the note to pOut, its gain ramped to m_Note[i].fGain ...
		if (/* it has died away */) End (i);
	}
}
```

Four things decide whether it is pleasant to play:

1. **Ramp every gain over the block,** and any other value that is heard as a step (a cutoff, a pan). `m_Note[i].fGain` is where the note's gain must be at the end of the block. A note that is given up has 0
   there for one block more, so with the ramp nothing in the host can make it click.
2. **Say `End (i)` when the note is silent.** One that never ends costs time for ever, and takes a place from new notes. Compare the envelope with a level, not with 0: it may never get there.
3. **Go on from where a note is, if `bIdle` is false:** its place was taken while it sounded. Start its envelope from its present level and its phase from its present phase.
4. **Keep the level sensible.** One note at full velocity peaks at about -18 dB (0.12), so that a chord on several TGs does not clip. `hear.sh` says what yours do.

**Values come at any time, whatever they are.** `OnVoiceParam (n, value)` may be called between any two blocks, with a value that is past the range: a file may be from a newer version. Keep it to what is safe there, work out what costs
something (an `expf`, a filter's coefficients) there, and use the result in the render. A choice is an index: check it before it picks from an array.

**Stereo:** `static const unsigned Channels = 2;`, and write the right side at `pOut + nStride`. The TG's pan is then its balance.

**Aliasing:** the user's `engine.oversampling` is there without a line of yours, if you take the rate from `m_fSampleRate` ([`api.md`](api.md#oversampling)). A sound that needs twice the rate always asks for it in its constructor, as the pad does. A Pi 4 has the time for it.

## What a TG can be told

The host has a set of controls that every keyboard synth may obey: the bend, glides, mono, detune, tunings, the pedals, each note's own gain and pitch, the overdrive. With `CTGNotes` and `NotePitch` all of them work without any code, and
there is nothing to say. A synth in which one does not lists those that do in `uses`: the others have no menu, in place of a menu that does nothing.
**A new core respects all that the synths have in common, or writes down why not:** the list to work through, and the exceptions there are, are in [`common.md`](common.md).

**The TG's filter and compressor are there without a word too,** as the DX7 has them, after all your notes ([`api.md`](api.md#filter-and-compressor)). So do not write a filter for the whole TG, nor an amplifier's distortion.
What belongs in your core is what each note has by itself: a filter that follows the key, the velocity or an envelope. Call it something else than *Filter* in your labels (`label = "Note Filter"`), so that a player can tell the two apart.

The mod wheel, foot, breath and pressure each have a range and three switches. `controllers` says what the switches mean in your synth, and `Sourced ()` gives their sum, 0 to 1:

```lua
controllers = { pitch = "Vibrato", eg_bias = "Cutoff" },
```
```cpp
const float fPitch = NotePitch (i, fShared, nFrames) + Vibrato (i), fBright = Sourced (SourceEGBias);
```

**The modulation matrix, the macros, LFOs and curves are the host's** and move any row with `move`, for the whole TG.

## What moves each note

**Write no LFO, and no envelope but the amplitude's.** The host has two of each, and eight routes, for each note of a voice. Say `move = "note"` of the rows that they may move, and take a note's values from `NoteParams`:

```cpp
class CToneGenerator : public CTGNotes<CToneGenerator, 64, ParamCount, 32, true>	// true: each note is moved
```
```cpp
const float fKey = NotePitch (i, fShared, nFrames);
const float *p = NoteParams (i);		// this note's: p[ParamCutoff], not m_fParam[ParamCutoff]
const float fPitch = fKey + p[ParamCoarse] + p[ParamFine] * 0.01f;
```

The voice gets menus for them, and a factory voice has a filter envelope and a vibrato by the wheel like this:

```lua
eg1 = { attack = 20, decay = 70 }, lfo1 = { rate = 5.5 },
route1 = { source = "eg1", target = "filter.cutoff", depth = 48 },
route2 = { source = "lfo1", by = "mod_wheel", target = "fine", depth = 40 },
```

- **Choose few targets:** pitch, cutoff, level, a width. A choice of thirty is no help. A pitch needs both a coarse one in semitones (for an envelope) and a fine one in cents (for a vibrato).
- **What is worked out from a parameter** (a filter's coefficients) is worked out for each note then, in each block. That is right for a cutoff, and too dear for a table.
- **It costs nothing until a voice has a route,** or nearly: [the numbers](../../notes/performance.md#the-cost-of-a-note-release-by-release). A core that does not ask for it has next to nothing of it in its class (some 300 bytes a TG), and nothing in its menus or files.
- `square` does without, `pad` is the one to look at. The reference: [`api.md`](api.md#what-moves-each-note).

## What it may cost

A Pi 4 has three cores for the sound. A chunk of 128 frames plays for 2667 µs, and all TGs, the mix and the effects have to be done in it. As a guide, on one core, for a note and a block of 64 frames (which plays for 1333 µs):

| A note of | Costs | Of one core's time |
|---|---|---|
| the DX7, six operators | 1.2 µs | 0.09% |
| the sampler, one region | 1.1 µs | 0.08% |
| the pad, stereo, at twice the rate | 3.0 µs | 0.22% |
| the SID, a chip for each note | 3 to 5 µs | 0.3% |

That is without oversampling: at 2x the DX7 and the sampler take nearly twice as long, and the pad and the SID as long as here, being at 2x already.

So 16 TGs of 32 notes of the DX7 are half of one core, and as many of the SID about 1.5 of the three that there are ([more numbers](../../notes/engines.md)).

- **Set `MaxVoices` by it.** It is the most notes that one TG plays, 1 to 64, and what a cautious user leaves alone. The host's CPU guard asks for fewer when it gets tight.
- **Work per block, not per sample.** Pitch, envelopes and filter coefficients once in 64 frames, with ramps between.
- **Let the compiler use NEON:** plain loops over arrays of `float`, no branch inside, state kept in locals. [`audio/dsp/dsp.h`](../audio/dsp/dsp.h) has the common loops by hand.
- **`expf`, `powf` and `sinf` cost tens of ns each.** A few for each note and block are nothing. One a sample is more than a whole note of the DX7.
- **Memory that is read here and there costs more than arithmetic:** a table that does not fit into the cache is slower than working the value out.
- **What a quiet voice costs, the loudest must not exceed much.** Give every loop a bound that no voice can move.

Measure on the Pi ([below](#on-the-pi)). A PC's numbers say which of two ways is quicker, not by how much, and QEMU's say nothing.

## Files, and what takes long

Nothing may take longer than a millisecond or two in the main loop, as every note waits for it. What does is done in steps, before the voice comes to the class. The host has the machinery
([`prepare.lua`](../lua/prepare.lua)). A voice names the thing with a `string` row:

```lua
{ "file", "string", "", list = "samples", size = 100, label = "File" },
```

and the module `code` has a list of that name, with what there is to choose from and how one is got ready:

```lua
local native = require "native"        -- (inside functions only, if the module is loaded by tools too)
M.lists = { samples = {
  names = function() return { "", "choir.wav", "glass.wav" } end,     -- "" first: the one built in
  label = "Samples",
  open = function(name) ... return number end,          -- begins; or nil, why, and true if it is memory
  step = function(number) ... return done end,          -- 1 or 2 ms of it: 0 to 1
  close = function(number) ... return gone end,         -- false: a note still sounds with it
} }
```

Meanwhile the TG plays on with the voice it had. When `step` says 1 the class gets the new voice, with `open`'s number in the string's place. **0 means "there is none", and must sound:** give the class something of its own to play, as the pad has a
wave and the sampler a small font in the kernel. The memory for large things is `CArena::Large ()` ([`arena.h`](../support/arena.h); [`notes/memory.md`](../../notes/memory.md)), and it may be full.

[`pad/lua/samples.lua`](pad/lua/samples.lua) with [`pad/coreapi.cpp`](pad/coreapi.cpp) is a complete example in 200 lines.

## Lua of its own

Most cores need none. In the order in which to reach for it:

1. A field of the description does it: look through [the list](api.md#the-description-luanamelua) once more.
2. `looks`: a value that is shown in a way of its own.
3. `banks`: voices from the card. `lists`: files.
4. `menus`: an item where the description puts none.
5. `api`: functions for scripts, `synth.something (tg, ...)`.

`store`, `file` and banks as functions exist because the DX7 has forty years of files. A new core does not want them.

Write it to [`notes/coding.md`](../../notes/coding.md): LuaJIT is Lua 5.1, with no `//` and no bitwise operators. Require the host's modules inside functions, not at the top: tools load yours without a kernel.

## Its patch editor

The patch editor makes a panel for the core with nothing written for it. When it can be better, ask what the thing is that you want to say:

- **Is it true of the parameter, whoever shows it?** Then it goes into the description: a range, a unit, a step, a label, a text of help, what a new voice has. The Pi's menus,
  the live page and the editor have it at once, and nothing else may say it again.
- **Is it how this panel is laid out?** An order, two controls side by side, one that shows only with another, three switches as buttons: `editor/layout.json`. It names parameters
  and adds nothing about them. Begin without it, and look at what comes; a voice of ten parameters needs none.
- **Is it something worked out?** What a text names and how that is made, a curve: `editor/code.js`. It is Lua or C++ of yours said again, so it wants a test that holds the two together, or a native that gives
  the number ([`sid`](sid/coreapi.h)'s cutoff in Hz).
- **Would the next core want it too?** Then it is the framework's: a form of envelope is a line in [`envelopes.js`](../../patch_editor/site/js/ui/envelopes.js) and a drawing, found by its rows' names.

The fields of each: [api.md](api.md#the-patch-editors-part).

## Beside other cores

A kernel may have several cores, and each TG its own. You need not do anything for it, if you keep to this:

- **All your C++ is in the namespace of your core's name,** so another may have a class `CWave` too. Only natives are outside, and their names must be yours alone (`md_wave_open`).
- **Your Lua modules' names are for the whole kernel** (`samples`, `fonts`): choose one that no other core or host module has. The build of a kernel with both would take one for the other, and the host test `cores` says so.
- **A TG may leave your synth and come back.** Its object stays, silent, and is given everything again: parameters, tuning, controllers, then a voice. It must be ready for notes at once.
- **The first use may be in the middle of a concert.** The constructor runs on core 0 while others play: a millisecond, not a second. A table for all TGs is best made once, by the first, in little time, or got ready as a file is.
- **Shared C++ libraries are fine** as long as two cores do not bring two versions of one.

## Testing

| What | How long | What it finds |
|---|---|---|
| `tools/hear/hear.sh NAME` | 1 s | what it sounds like; silence, clipping, numbers that are none; names that do not match |
| a host test, `tests/host/run.sh NAME` | seconds | pitch, tunings, clicks, wild values, memory errors |
| `SYNTH_CORE=NAME tests/run-core.sh --host` | 10 s | what every core must do, in the kernel on this computer (`--host --san`: its memory checked) |
| `SYNTH_CORE="dexed NAME" tests/run-core.sh --host` | 10 s | the same beside another |
| both without `--host` | some minutes | the same in QEMU: the Arm code |
| the Pi | | the time it takes, and your ears |

**Write the host test early.** [`tests/host/cores/everycore.h`](../../tests/host/cores/everycore.h) checks what is the same for all: that nothing clicks when notes are given up, which are, that the pitch follows every control, and what the keys, the pedals, mono and the controllers do.
Copy [`tests/host/sid/`](../../tests/host/sid/) and take out what is the SID's: you say how to make a TG with a plain voice, and add what is special to yours. Build it with `-fsanitize=undefined,address`, and
send it wild values (NaN, infinity, 1e30, -1) for every parameter while notes play. Nothing finds more faults for less work.

`tests/core-NAME.sh`, if it is there, is run by `run-core.sh` for what only a kernel shows: files on the card, your natives ([`tests/core-pad.sh`](../../tests/core-pad.sh)).

**What finds a new core by itself:** the build, `run-core.sh`, the lint, the patch editor's tests, the release's check of all synths in one kernel; the host tests `oversample` and `races`, which compile what
its `core.mk` says; and the medium tranche, which runs its host test, `tests/host/NAME`. The lists of synths in the docs are made by `tools/generate.lua`, of the line `<!-- In the lists: ... -->` in its README.

**What you write,** once each:

| Where | What |
|---|---|
| its `README.md` | the line for the lists; then what a player wants to know |
| `tests/host/NAME/`, and its row in [`tests/README.md`](../../tests/README.md) | its host test. Beside it `steady.txt`, if a note by the plain values does not hold or is not one plain wave: then `oversample` takes those ([`drums`](../../tests/host/drums/steady.txt)) |
| [`common.md`](common.md#the-exceptions-there-are) | a row for each thing that it does not do as the others |
| [`notes/engines.md`](../../notes/engines.md) | why it is as it is, and what it costs |
| [`docs/changes.md`](../../docs/changes.md) | a line, for who has the release before |

## On the Pi

QEMU has no real time, no sound and no NEON worth measuring. On a Pi, by [`notes/build.md`](../../notes/build.md):

1. **The first start of a new kernel** by `tools/deploy.py try`, which goes back to the old one if it does not come up.
2. **[`tests/hw/chunkbench.lua`](../../tests/hw/chunkbench.lua):** what every factory voice costs with all its notes. In a kernel with several synths, say which first, as each TG
   keeps the one it plays otherwise: `lua chunkbench = { synth = "reed" }`.
3. **[`tests/hw/notelag.lua`](../../tests/hw/notelag.lua):** how long a note waits while voices and files are loaded.
4. **Ears:** a slow glide, a held chord with the filter moved by a knob, thirty quick program changes under held notes, the sustain pedal with more notes than there are.

## Releasing

A core is a `draft` as long as its paths, kinds and defaults may change. Everybody can use it, and nobody is promised that their voices will load next month. Before the mark comes off:

- every path is one you will still like in ten years, and every default is the plain value ([`notes/compatibility.md`](../../notes/compatibility.md));
- the host test and `run-core.sh` pass, alone and beside the DX7;
- its cost is measured on the Pi, and written in [`notes/engines.md`](../../notes/engines.md);
- its `README.md` says what it sounds like, what each group of parameters does, and what it cannot do;
- [`common.md`](common.md) has been worked through, and each exception is in its table with the reason;
- somebody else has played it.

Then [`api.md`](api.md#what-every-core-must-do) has the two steps.
