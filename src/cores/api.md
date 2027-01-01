# The API of a synth core

Everything the host asks of a core, and gives it: the reference. To write one, begin with the [quickstart](quickstart.md); the [guide](guide.md) says how the parts
go together, the [FAQ](faq.md) what goes wrong. Where a note in `notes/` differs, this is right.

## Files

In `src/cores/NAME/`. The name is small letters and digits, a letter first.

| File | What |
|---|---|
| `lua/NAME.lua` | the [description](#the-description-luanamelua): what the core is and what it can do, data only |
| `tonegenerator.h`, `tonegenerator.cpp` | the [class](#the-class-ctonegenerator) `CToneGenerator` |
| `params.h` | made of the description at each build ([`generate.lua`](../../tools/generate.lua)), and committed: the numbers of its parameters, `ParamFilterCutoff` for `filter.cutoff`, and their names, `ParamName`; its defaults, `ParamDefault`; and its choices: `FilterOff`, `FilterLow12` and so on, and `Filters`, how many, for `filter.type`. Of a group with a count: `ParamOsc2 + OscWave`, and `OscParams`, `OscCount`. Its settings in `tg` come after the voice's |
| `core.mk` | adds its objects to `OBJS` (`.c`, `.cpp`, `.cc` and `.S` compile), and what they need to `DEFINE`; `$(call upstream,NAME)` puts our diffs on its submodule. No `INCLUDE`: that is the whole kernel's, and two cores may each have a `filter.h`. Include by path (`"upstream/src/sid.h"`, `"engine/epiano.h"`); included by [`src/Makefile`](../Makefile), so paths are from `src/`. The host's loops over samples ([`audio/dsp/dsp.h`](../audio/dsp/dsp.h)) are there for all |
| more modules in `lua/` | [`code`](#code-what-is-not-data), and what it needs |
| `coreapi.h`, `coreapi.cpp` | [natives](#natives) of its own for Lua, if it has any |
| `editor/` | [the patch editor's part](#the-patch-editors-part): two files, each optional |
| [`coreparams.h`](dexed/coreparams.h) | the DX7's only (`bare`, below), whose TG settings are among the host's: the check refuses another |

Outside: `tests/host/NAME/` and `tests/core-NAME.sh` ([below](#what-every-core-must-do)).

## The description, `lua/NAME.lua`

A module that returns one table, with no functions in it ([`square/lua/square.lua`](square/lua/square.lua)). The host reads it as the kernel
starts, and makes of it the voice's files, targets, menus, undo and CCs
([`src/lua/synthcore.lua`](../lua/synthcore.lua)). The build checks it, and stops at a mistake with its name
([`tools/corecheck.lua`](../../tools/corecheck.lua); the rules are in [`src/lua/corespec.lua`](../lua/corespec.lua)). Why it is so:
[`notes/core-design.md`](../../notes/core-design.md). What may not change once it is released, and what a file holds:
[`notes/compatibility.md`](../../notes/compatibility.md).

| Field | What |
|---|---|
| `name`, `label` | its folder's name, which files have, so it can never change; and what people read, in the menus: short |
| `name_size` | the longest name of a voice |
| `voice` | the parameters of a voice: rows, below |
| `banks` | its voices: `{ { name = "Factory", voices = { { name = "Lead", width = 20 }, ... } } }`: what is not at its default; up to 128 in a bank, which has room for so many whatever it holds. Bank 128 is every synth's, for the user's own voices: Store and Keep write it to `SD:/voices/NAME.lua` ([`ownvoices.lua`](../lua/ownvoices.lua)), in this same form. The first of the first bank is what a TG has that has just been given this synth. Left out if `code` has them all |
| `detune_cents` | the cents that a step of the TG setting `detune` is, if not 1 (the DX7: 2). RPN 0:1 (fine tuning) allows for it |
| `per_bank`, `max_bank` | with banks from `code`: a bank's voices (128) and the highest bank (1024), if not these |
| `cc` | what a CC does on a TG that plays this synth, unless the user maps it in `midi.cc`: `{ [74] = "voice.cutoff" }`; `"-voice.env.rate4"`: the other way round |
| `envelopes` | `"dx7"`: the voice's envelopes and first LFO are [a DX7's](#what-moves-each-note). Left out, they are the host's plain ones |
| `uses` | the host's controls that it obeys, if not all of them (`pitch_bend`, `portamento`, `mono`, `detune`, `tuning`, `sustain`, `sostenuto`, `hold`, `note_gain`, `note_pitch`, `overdrive`). The menus of the others are not shown. A core on `CTGNotes` obeys all, and leaves it out. One that does not writes down why: [`common.md`](common.md#how-an-exception-is-written) |
| `feel` | what the macros *Brighter* and *Longer* move, and how far at their most: `{ brighter = { ["filter.cutoff"] = 40 }, longer = { ["env.rate4"] = -35 } }`. `{ -25, 12 }`: by -25, but no further than to 12; `{ 40, unless = { ["filter.type"] = { "band", "high" } } }`: not in such a voice, whose sound it would take away. Brighter lifts the top of the TG's sound too, at the same level, for every synth with the host's [tone](#filter-and-compressor), so it is heard on a voice whose filter is open already |
| `controllers` | what the mod wheel, foot, breath and pressure may move: `{ pitch = "Vibrato", eg_bias = "Cutoff" }`, any of `pitch`, `amplitude` and `eg_bias` (the switches lua-1.6's files have) and what it is in this core. Left out: they move nothing by themselves (the modulation matrix has them for every core), and their menus are not shown |
| `tg` | settings of a TG that stay whatever its voice: rows as a voice's, `move` too, with a plain name (`chip`), no group and no `init`; no strings yet. `core = { sid = { chip = "8580" } }` in a file, `sid.chip` everywhere else, in the TG's menu. Its number in the C++ comes after the voice's |
| `live` | what is only moved, never saved: rows as a voice's, numbers, each a curve target of that name in the C++ (`CurveTarget`): the DX7's `op3.gain`. A value set without a curve goes through `code`'s `live` |
| `code` | the name of a module in the core's `lua/`, for what is not data (below) |
| `draft` | `true`: on trial. Files of it are promised nothing |
| `struck` | `true`: its notes die away by themselves, however long the key is held, and may end in less than a tenth of a second (a drum, a pluck). The shared tests then look at a note as it begins, and hold it to no pedal that it may not live to see. Nothing else asks |
| `tone` | `false`: a TG that plays it has no filter and compressor. Left out, it has those that every TG has, [below](#filter-and-compressor). `{ ["compressor.enabled"] = true }`: it has them, and these settings begin otherwise; `GetTGDefault` in the class says the same (the kernel compares them as it starts) |
| `editor` | `false`: the patch editor's page does not offer this synth, and keeps its TGs as a file has them. Left out, it does, with nothing more written ([`notes/editor-cores.md`](../../notes/editor-cores.md)) |
| `bare` | `true`: its names have no `voice.` or `NAME.` before them, and its TG settings are among the host's, each a TG parameter of the C++'s ([`coreparams.h`](dexed/coreparams.h)). Only the DX7's, as lua-1.6's files have them: the check refuses another |

A row is `{ path, kind, default, ... }`. Rows may be in a group, which is a menu of its own in the voice editor:

| Group | Its parameters | In the menus |
|---|---|---|
| `{ group = "osc", count = 3, label = "Osc", row, ... }` | `osc1.width` to `osc3.width` | Osc 1 to Osc 3; press and turn goes from one to the next |
| `{ group = "filter", label = "Filter", row, ... }` | `filter.cutoff` | Filter |
| `{ group = "pitch_eg", titled = true, ... }` | the same | the same, and its pages have its label for a title, beside the TG: for groups whose rows have the same names |
| `{ group = "route", count = 8, together = "Routes", ... }` | the same | one item, *Routes*, with a menu of the eight: for many that are seldom wanted |
| `{ group = "drum", count = 16, by = 4, ... }` | the same | so many to a menu: *Drums 1-4*, *Drums 5-8* and so on. Press and turn goes through them all. In the patch editor they are an array, so many side by side |
| `called = { from, to, layer, sounds, names }` in such a group | nothing | what each is called by its values now: `names[key]`, the name that most of the keys from the row `from` to the row `to` have; *Layer of 3*, by the row `layer`; *Free*, with all the rows `sounds` at 0 |

`short`, one to three letters, is for line 1 where there is no room for the label beside the TG: `short = "D"` makes `TG3 D8` of `TG3 Drum 8`.
A label may say where the number goes (`"OP%d"`: OP1), and `menu` gives the menu another name in
`layout.Menus` than `voice.GROUP`. A row outside a group may have dots (`lfo.speed`): it is in the voice's own menu.

A path is small letters, with dots for groups. `name`, `v`, `core`, `bank`, `voice` and `voice_data` are reserved. Outside the core a voice's parameter is
`voice.PATH`, and a setting of `tg` is `NAME.PATH` (`sid.chip`), so nothing the host gains later can clash.

| Field | What |
|---|---|
| kind | `number` (whole), `real`, `bool`, `choice`, and in a voice `string`: the name of something, a file say |
| default | what a file that does not say means. **Once released it never changes**, nor does the path or the kind |
| `each` | in a group: a default for each of it |
| `init` | what a new voice has, if not the default; may change |
| `min`, `max` | a number has both; may widen |
| `choices` | the names, which files have; more may be added |
| `list`, `size` | a string's: which of `code`'s lists has what it may be; its longest |
| `move` | `"note"`, of a voice's number: as `"audio"`, and the voice's own [envelopes, LFOs and routes](#what-moves-each-note) move it for each note by itself; `"audio"`: a curve or a modulation route moves it at audio rate; `"step"` (a number's, if nothing is said): in steps; `"no"`: neither. A choice and a switch are not moved, unless this is `"step"` |
| `when` | `{ "fixed", true }`, in a group: shown only while the row of that name beside it has that value, as it does nothing else |
| `log` | `true`, of a `real` above 0: its steps are in proportion, a hundredth or so |
| `affects` | `true`, in a group with a count: setting it changes others of its group (the DX7's wave sets P1 and P2), so undo puts the group back |
| `made` | `true`, of one that is no string and has `move = "no"`: the engine does not have it. What a string of its group names is made with it (the pad's wave: `key`, below), again when it is set |
| `after` | a TG's setting of a `bare` core: the host's row that it and those next to it come after, in a file |
| `label`, `unit`, `step`, `doc` | how it is shown and stepped |
| `keyed` | `true`: a string's `key` (below) hangs on it, so a change of it is a change of what the voice names. The C++ has it as well |
| `of_tg` | `true`, of a number: a TG's (0: none). Taken from another performance with that TG, it is the TG's number here |
| `scale` | what a number stands for, shown in its place; the engine and the files have the number. `"time"`, of 0 to 99: 1 ms at 0 to 10 s at 99 (ten times as long every 24.75). Of a key's number: `"pitch"` (`147 Hz`) or `"note"` (`C3`, `C3 +50`); `"breakpoint"`, a note as the DX7 counts them (39 is C3). `"pan"`: `L25`, `C`, `R25` |
| `least`, `most` | a word for the lowest and the highest value, where it means none or all: `least = "Off"` of a level, `most = "Open"` of a cutoff |
| `texts` | a choice's names as people read them, one for each, if a capital is not enough: `"Lowpass 24"` for `low24` |
| `page` | in a group with a count: the menu in the group's menu that has it (`"Filter"`). Press and turn goes to the same item of the next one there too. Names in files do not have it |

A user has their own way with the parameters in `minidexed.lua`, `synth.params`: `label`, `hide`,
`init`, `step`, and how far the knobs go, `min` and `max`. A copy of the description in `SD:/lua/` (`SD:/lua/pad.lua`)
is used in place of the kernel's, to try a change without a build. It may change what is shown, how far the
knobs go, `init`, the banks, the CCs, `uses` and `controllers`. What a value means is the kernel's to say: the parameters
there are, their kinds and defaults, and each choice's place in its list, which is what the C++ is given
(`corespec.unlike`). If one of those is not the kernel's, as in a copy that is older than the kernel, or if there is a mistake in it, the
kernel's own is used and Problems says why.

## `code`: what is not data

A module of the core's own ([`sampler/lua/fonts.lua`](sampler/lua/fonts.lua)): a table of these, each optional. It may use the
host's modules, but only inside its functions: the host's tools load it with no kernel. What an error in one does is
[below](#when-something-fails). Its modules' names, like the description's, are for the whole kernel: no other core and no module of the host may have the same.

| Part | What |
|---|---|
| `start()` | as Lua starts, a full reset too, before a voice is loaded, and before `synth` is there: what needs that goes in `api` |
| `banks()` | voice banks after the description's, from the card: the same form, `{ name =, voices = { [n] = voice } }`, n from 1 to 128. Numbers may be left out: the menus step over them, and a program change to one plays the nearest below |
| `lists` | `{ fonts = { names = fn, ... } }`: `names()` gives the texts that a string may be, the first the default's |
| | with `label`, `open`, `step` and `close` too, what a string names is **got ready first** ([`src/lua/prepare.lua`](../lua/prepare.lua) says what each does, and `prepare.result` makes it of what a native gave): read in steps in the main loop, while the TG plays on with the voice it had, and shared by the TGs. The class is given the voice when it is ready, and for the string `open`'s number, from 1; 0 if it cannot be had |
| | `key(v, get, tg)`, if what is got ready is not the text `v` alone: the name that `open` gets, made of others of the string's group too (`get("bandwidth")`). The same name is the same thing. What follows a line's end in it is not shown. `keep`: ms that one nobody wants is kept, if not a minute |
| `looks` | `{ ["font.program"] = { format = fn (value, get) } }`: how a parameter shows and steps, as [`menu/layout.lua`](../lua/menu/layout.lua)'s `Looks` has it. `get (name)`: another of its group |
| `menus(layout)` | what the description cannot say of the menus, after they are made of it ([`menu/layout.lua`](../lua/menu/layout.lua); `layout.insert` puts an item after the one that edits a path, never by a name shown) |
| `live(tg, path, v)` | sets one of `live` |
| `sysex(midi, synth)` | SysEx of its own: sets `midi.send_voice`, and returns `{ take(data, n, device, cable), commands, entries }` ([`dexed/lua/dx7sysex.lua`](dexed/lua/dx7sysex.lua)) |
| `library()` | what [`src/lua/library.lua`](../lua/library.lua) asks of the core's files: where they are, their suffix, which voices are in one, one of them. The TG menu has Library then |
| `api(synth, host)` | what needs `synth`: functions for scripts, put in it, some perhaps in place of the host's; and hooks (one on `tick` runs in each pass). `host`: `voice(tg)`, `play(tg, voice)`, `put(tg, voice)`, `state(tg)` (nil for a TG that plays another synth), `no_tg(tg)` (nil and why), `changed()`, `whole(v)` (the nearest whole number). Returns nil, or `{ settings, start(cfg), boot(tg, state) }`: `settings[path] = { set = fn(tg, value), get = fn(tg) }`, what one of the TG's settings does if the host does not know it (no `get`: it is in `synth.tgs[tg]`). A function takes the TG first. One that another core has too is that of the TG's synth |

Three more are for a core with a past, whose voices, files or banks have a form already. A new core needs none of
them; the DX7 has all ([`dexed/lua/dx7.lua`](dexed/lua/dx7.lua)):

| Part | What |
|---|---|
| `store(params)` | what a voice is, if not the host's name and values (the DX7's: 156 bytes and 78 more). A table: `fresh()` a new one, `copy(v)`, `get(v, path)` and `set(v, path, x)` in the description's values (`set`: false if it is none), `part(to, from, "op3")` a group copied, `name(v)`, `rename(tg, v, text)`; to the engine: `send(tg, v)` whole, `send_one(tg, v, path)` what was set, `update(tg, was, v)` what differs, the notes playing on; perhaps `random()`. **Lua's is the voice**, and the engine is only told: it is never read back |
| `file` | the voice in a performance's TG, if not `voice_data = { name =, PATH = }`: `{ rows, check, read(file, where, warnings), write(out, tg, kept, form), json(tg) }`. `rows`: the settings that are the voice, as [`perffile.lua`](../lua/perffile.lua) has rows; `read` gives the TG as those have it, and what it did not understand, which `write` is given again: that puts the voice in `out`, the TG as a file is to have it, in the form asked for ([`perffile.lua`](../lua/perffile.lua), `tg_table`); `json` gives the voice as a table |
| `banks()` | may give functions in place of a list: `valid(b)`, `numbers()` (every bank there is, in order, no file read for it), `next(b, up)`, `name(b)`, `voice_name(b, n)`, `load(b, n)`, and `store(b, n, voice, kept, tg)` if voices can be stored in them (the menu has Store then), and `keep(voice, kept)`, which finds the place itself (Keep) |

## The class `CToneGenerator`

In `tonegenerator.h` and `.cpp`, in the namespace of the core's name, as all its C++ is. There is an object for each TG that has played this synth, made the
first time and never freed. At the end of `tonegenerator.cpp`, still in the namespace:

```cpp
SYNTH_CORE (pad)
```

which tells the host of the class ([`audio/tg.h`](../audio/tg.h): `TCoreInfo`). The host calls it as a `CTG`, that header's interface.

**Derive from `CTGNotes<CToneGenerator, BlockFrames, VoiceParams, MaxVoices>`** ([`audio/tgnotes.h`](../audio/tgnotes.h)), as all here but the
DX7's do, also if the notes share one sound (an organ's wheels: they are then what `RenderBlock` adds up). It has which
note a key takes, the pedals, mono, glides, bend, tunings, each note's gain and pitch, the controllers, the TG's overdrive, filter and compressor, the frame
of `Render`, and all that the host asks about notes. The core has these, public, called under the lock:

| Member | What it does |
|---|---|
| `OnVoiceParam (n, value)` | below |
| `RenderBlock (out, stride, frames)` | adds a block, `BlockFrames` long at the most (times the [oversampling](#oversampling)), to `out`, which is silent; the right side of a stereo core at `out + stride`. It goes through the notes, i from 0 to `MaxVoices`, with `IsOn (i)`, and says `End (i)` once one is silent |
| `StartNote (i, idle)` | note i starts; `idle` false: it still sounds, and goes on from there |
| `GetLevel (i)` | how loud it is now, 1 the most |
| `LegatoNote (i)` | if more than its pitch is to change as it goes on at another key (mono) |
| `ReleaseNote (i)`, `StopNote (i)` | if it is to know that a note is let go, or given up |
| `OnClear ()` | if it has more to forget than its notes, which have all ended: a filter after them |
| `OnPanic ()` | if it sounds with no note: that is to end as well, without a click |
| `HasFile (file, played)` | if it plays files: whether it has this one, or, while the TG is `played`, a note that still sounds has. `IsFileUsed (file)` and `ClearFiles (parameter)` are then there for its natives |
| `IsSounding ()` | if it may sound with no note there (the sampler's voices that fade): that it does |

As it renders it reads what a note is, `m_Note[i]`: `uchKey`, `uchVelocity`, `State` (`NoteReleased`: let go), and `fGain`, **to which it ramps the note over
the block**: then nothing clicks, as a note given up (a panic, fewer voices) has a gain of 0 for one block more, and is ended. `NotePitch (i, SharedPitch (),
frames)` is its pitch in semitones with all that moves it, `Hz ()` that in Hz, `Sourced (SourcePitch)` what the wheel, foot, breath and pressure ask of `controllers`, 0 to 1, `Vibrato (i)` the vibrato that comes of it, in semitones, to be added to the pitch,
`IsQuiet (blocks)` true once nothing has sounded for so long. `ForEach (fn)` goes through every TG there is, for a native: which has this file?

### Oversampling

`engine.oversampling` is `CTGNotes`' work, and is every core's by itself: the constructor hands on the sample rate and the oversampling that it is given, and
`m_fSampleRate` is then the rate that `RenderBlock` makes its sound at, 1 to 32 times the audio's. So:

- **Use `m_fSampleRate` for whatever goes by the sample,** and never the constructor's number. `frames` is at that rate too, and `NotePitch` takes it.
- **What moves once a block** (an envelope, a filter's coefficients) goes on doing so, as often as with none: `GetBlockRate ()` is how many blocks there are a second.
- **A work buffer has room for `MaxFrames`** (2048), not `BlockFrames`. They are on the stack, 128 KB in all: a few, and clear only the `frames` that are used.
- **A core that is no good at the audio rate** gives `CTGNotes` a higher number than it was given (the pad: 2 at least); one that cannot go so far, a lower one (the SID).

### What moves each note

The host has two envelopes, two LFOs and eight routes for each note of a voice, so that a core needs none of its own. A core has them if

- a row of its `voice` says `move = "note"`: those rows are what a route's `target` may be; and
- its class derives from `CTGNotes<CToneGenerator, BlockFrames, VoiceParams, MaxVoices, true>`, and `RenderBlock` takes a note's parameters from `NoteParams (i)`.

One without the other stops the core's host test, by the names (`corecheck`).

| In the class | What |
|---|---|
| `NoteParams (i)` | a `const float *`: the core's own parameters by number, as note i has them for this block. Once a block for each note that sounds, after `NotePitch`; good until the next call. With no route it is `m_fParam` itself |
| `m_fParam[n]` | what parameter n sounds at for the whole TG, as `OnVoiceParam` was told: for what is not a note's. (Every core has this) |
| `VoiceParams`, `OwnParams` | all the parameters, the host's among them; and the core's own. An array given to `LoadVoiceParams` has `VoiceParams` |
| `TEnvelope`, `TEnvelopeTimes` | the envelope itself ([`audio/notemod.h`](../audio/notemod.h)), for a core's own amplitude |

**The values in `NoteParams` may be past any range,** as a route adds to what is set: limit each where it is used (`Limit (f, min, max)`; `Param (n, min, max)` does it for one of `m_fParam`), and ramp what is heard as a step. A route adds
source × by × depth, in the target's own units, once a block (1.3 ms).

The voice then has these after the core's rows, in its files, menus, undo and CCs as any other ([`src/lua/notemod.lua`](../lua/notemod.lua)). Such a core cannot have groups `eg`, `lfo` or `route` of its own.

| Group | Its parameters |
|---|---|
| `eg1`, `eg2` | `attack`, `decay`, `sustain`, `release`, 0 to 99: 1 ms to 30 s. A new note begins it again; a note that takes the place of one still sounding, from where it is |
| `lfo1`, `lfo2` | `shape` (`sine`, `triangle`, `saw`, `square`, `random`, `smooth`), `rate` in Hz, `fade` (0 to 99: how long it takes to come in), `start` (`free`: each note at a place of its own; `key`: from its beginning; `together`: all as one), `sync` (`off`, or a cycle in time with the tempo, in place of the rate: `1/32` to `8/1`, `d` dotted, `t` a triplet's; with `together` it is on the beat) |
| `route1` to `route8` | `source`, `by` (a second source that scales the depth), `target`, `depth` |

**A DX7's envelopes** ([`audio/dx7notes.h`](../audio/dx7notes.h)) are there for a core that says `envelopes = "dx7"` in its description and has `CDX7Notes` as `CTGNotes`' last argument, as [the pad](pad/tonegenerator.h) does. One without the other stops the
host test. The amplitude's envelope is then the host's: `EnvelopeLevel (i)` is the gain for this block, velocity and scaling in it, and `if (IsNoteOver (i)) End (i)` ends a note that is silent for good. The groups:

| Group | Its parameters |
|---|---|
| `env` | an operator's, by its names: `rate1` to `rate4`, `level1` to `level4`, `output_level`, `breakpoint`, `left_depth`, `right_depth`, `left_curve`, `right_curve`, `rate_scaling`, `amp_mod_sens`, `velocity_sens` |
| `pitch_eg` | `rate1` to `rate4`, `level1` to `level4`, `range` (8, 2, 1, 0.5 octaves); in the note's pitch already |
| `eg1`, `eg2` | `rate1` to `rate4`, `level1` to `level4`: straight lines, 0 to 1 |
| `lfo1` | the DX7's, one a TG: `wave`, `speed`, `delay`, `sync`, `pitch_depth`, `amp_depth`, `pitch_mod_sens` |
| `lfo2`, `route1` to `route8` | as above |

Sources: `eg1`, `eg2`, `velocity`, `mod_wheel`, `foot_control`, `breath_control`, `aftertouch` (the channel's or that key's own, whichever is more), 0 to 1; `lfo1`, `lfo2`, `random` (another for each note), `key` (middle C 0, five octaves up 1: a depth of 60 follows the key), -1 to 1.

### Filter and compressor

All the notes of a TG together go through the overdrive, the TG's volume, one of three filters and a compressor: the DX7's, with its sound, in mono or stereo ([`audio/tgtone.h`](../audio/tgtone.h)). **Every core has them, with nothing written,** as `CTGNotes` does it.

- The settings are `cutoff`, `resonance`, `filter.mode`, `compressor.ratio` and the rest ([`src/lua/tone.lua`](../lua/tone.lua)), under these names whichever synth plays, with their menus, CCs, routes, OSC addresses and cards in the patch editor.
  A TG that changes from one synth to another keeps them. In a file they are in the core's own table (`core = { pad = { cutoff = 60 } }`), only what is not at its default, and both are off by default. (The overdrive is one of the host's controls, `uses` above, and beside `volume` in a file.)
- **A filter of the core's own** (each note's, a chip's) is a group of its voice, `voice.filter.cutoff`. Give the group a label that tells the two apart: `Note Filter`, `Chip Filter`.
- Off, they are one test each a chunk. What they cost on is in [`notes/performance.md`](../../notes/performance.md).
- **A core that is not to have them** says so twice: `tone = false` in the description, and `false` as `CTGNotes`' last argument. If the two differ, Problems says it as the kernel starts. The `square` does. Decide it before the first release, as files have the settings.

**Only a synth that has all of this already** (the DX7's) derives from what is below it, `CTGBase<CToneGenerator, BlockFrames, VoiceParams>` ([`audio/tgbase.h`](../audio/tgbase.h)), which queues the
notes and controls, puts each at its place in the chunk, has the lock, `m_SpinLock`, and keeps the
voice's parameters. It also has every member that a core may leave out, doing nothing. The
compiler says what is missing. What it cannot say (`CTGNotes` has done those from `OnKeyDown` to `GetVoiceCount`):

| Member | What the host counts on |
|---|---|
| the constructor | `const TTGSetup &` ([`tg.h`](../audio/tg.h)): the most notes, the sample rate, the oversampling, the TG from 0, the engine type; take what you need. It must sound without any other call. It may come while the others play: a TG is given this synth |
| `MaxVoices` | the most notes a TG plays, 1 to 64: said here only. The host asks for no more, whatever the polyphony is set to |
| `Channels` | 1 if it is not there; 2: the TG is stereo, and `Render`'s buffer has `frames` of the left, then `frames` of the right. The TG's pan is then the balance of the two; an output that is one TG's alone (8 channels, the Pi 1) has their mean |
| `VoiceParamName` | `= ParamName`, of `params.h`: the names of the voice's parameters and of the TG's own settings, in the description's order. `OnVoiceParam` gives that place. Nothing of the description is written in C++ |
| `VoiceParamDefault` | `= ParamDefault`, the same: what `LoadDefaults ()` in the constructor gives the TG until Lua has a voice for it |
| `OnVoiceParam (n, value)` | parameter `n` sounds at this value from now: a voice loaded, an edit, or a curve on its way. Under the lock. A choice is its place in the list from 0, a switch 0 or 1. The value is a number, but **keep it to what is safe**: a file's or a curve's may be past any range |
| `OnKeyDown (key, velocity, gain)`, `OnKeyUp`, `OnControl` | called under the lock, on core 0 or a rendering core, and never from both at once. The gain, 0 to 1, is the note's from its first sample (a soft layer's), and its own (`OnNoteOwn`) multiplies it: a core that cannot leaves it out, and `note_gain` out of its `uses`. Panic (0) is silence, within a block, and the pedals up; notes off (0) lets every key go, and every note that a pedal holds: the pedals stay as they are |
| `OnNoteOwn (what, key, value)` | the same: the notes of this key have a gain (`OwnGain`), a pitch in semitones (`OwnPitch`) or a pressure (`OwnPressure`) of their own from now. For a key that was still waiting it comes right after `OnKeyDown` |
| `Render (buffer, frames)` | on any audio core. Take the lock, call `Take ()`, then `RenderEvents ()`, whose parts are whole blocks. Mono, full scale 1.0. True: something is left for `FinishChunk`, or `FinishFour`, which takes four TGs at once (the DX7's compressors gain by it) |
| `ApplyParam (n, values)` | parameter `n` of [`core/tgparam.h`](../core/tgparam.h) has changed; `values` has them all. From core 0, or from an audio core when a curve moves it. Leave out what the synth cannot do. The host keeps volume, pan, sends, delay and polyphony |
| `SetGain` | volume and expression together. Ramp it, or a fader clicks |
| `SetVoices` | fewer may come while notes play (the CPU guard) |
| `SetTuning` | a table of `log2 (Hz) * (1 << 24)` for the 128 keys, or 0: equal temperament |
| `GetVoiceCount` | the notes sounding; the keys down and pedals as the events still waiting will leave them (`ReplayWaiting`). A TG that changes channel lets its notes go by it |
| `CurveTarget`, `CurveTargets` | what a curve or a modulation route may move at audio rate that is no parameter of the voice or the TG (the DX7's `op3.gain`) |
| `Dump (buffer, size)` | for the tests: its state as a line of text, the synth's name first; returns its length, as `snprintf` does |
| `ClearSound` | silence, now: a sample that was no number came out, so forget it (filters, delays), or the TG comes back to this synth |

## The patch editor's part

The patch editor makes a panel for the core, its files and its sound, from the description and the C++ ([`notes/editor-cores.md`](../../notes/editor-cores.md)). By shape, a group of
`attack`, `decay`, `sustain` and `release` is an envelope to drag, one of a `shape` and a `rate` an LFO, drawn, and numbered groups of `source`, `target` and `depth` a list of routes. `rate1` to `level4` is a DX7's envelope, and `output_level` to `right_curve` its level by the key. So a
core needs none of this. It may have two files in `editor/`; after a change to one, or to the description, `luajit tools/generate.lua` and [`patch_editor/tests/make-vectors.sh`](../../patch_editor/tests/make-vectors.sh), and [`patch_editor/wasm/build.sh`](../../patch_editor/wasm/build.sh) after one to the C++, that one
before the vectors. What the three write is committed.

**`layout.json`: the order** ([`pad/editor/layout.json`](pad/editor/layout.json)). What it leaves out comes after, so a new parameter is always there.

| Field | What |
|---|---|
| `groups` | the cards, in order. `group`: the group's name and number (`"eg1"`; `"osc"`, of a group with a count: one for each, `{n}` in it being which; `""`: the rows in none; `"route"`: all the routes). `title`, if not the group's label. `part`: where the Phone layout has it. `rows`: how many rows of cards it is high. `header`: a switch in its title (`"osc{n}.on"`) |
| `items`, of a group | what is in it, if not all its rows as they come: paths (`"filter.cutoff"`), `{ "row": [...] }` side by side, `{ "path": ..., "when": { "path": ..., "is": ... } }` (or `not`) shown only then; `{ "path": ..., "toggle": true, "label": ... }` a switch as a button; `{ "envelope": "osc1" }` that group's, drawn; `{ "scaling": "env" }` the same of a level by the key; `{ "setting": "chip" }` one of the TG's own (`tg`); `{ "drawing": "filter" }` one of `code.js`'s; `{ "path": ..., "bits": ["Tri", "Saw", "Pulse"], "alone": ["Noise"] }` a choice whose place among its choices is a sum of bits, a button for each |
| `parts` | the Phone layout's buttons, `[["sound", "Sound"], ...]` |

**`code.js`: what is not data:** what a text with a `list` names, a file or something to be made ([`pad/editor/code.js`](pad/editor/code.js)); a drawing of the core's own ([`sid/editor/code.js`](sid/editor/code.js)). It is to
`code`'s `lists` and `looks` what JavaScript is to Lua: written again, and held to them by the golden vectors. It can reach neither the page nor the engine.

| Export | What |
|---|---|
| `lists.NAME` | `dropped(file)`: a file dropped on the page, by its name: the text a voice has for it and where it belongs on the card, `{ value, to }`, or null. `names()`: the texts that can be had without a card. `without`: what plays in place of one that cannot, as the page says it (the C++ is given 0) |
| | with `open`, `step`, `close`, `error`: it is got ready first, in steps, beside the sound. `key(v, get, tg)`: as `code`'s. `open(key, place)`: the native to call and its arguments (`place(name, v)`: a choice's place in its list); the others are natives' names: `step` and `close` take what `open` gave, `step` a time as well, of which 0 is one step. `keep`: ms. `file`: a file of the page's own that all of them open, fetched when a TG first has the synth ([`files.txt`](sampler/editor/files.txt): a line for each, and what prints it) |
| `drawings.NAME` | how loud each frequency comes through a filter: `reads`, the paths that it hangs on, and `curve(get, native)`, which gives `{ db, text }`: `db(Hz)`, a function, and what is said under it. `native(name, ...)` calls one of the core's natives, numbers only. Draw what the engine does, and hold it to that by a test ([`sid.test.mjs`](../../patch_editor/tests/sid.test.mjs)) |
| `looks` | `{ "wave.root": (v, how) => text }`: how a value reads. `how.note(n)`: a key's name |

The natives are the core's own (`coreapi.h`), compiled for the browser with a stand-in for what they use of the host ([`patch_editor/wasm/shim/`](../../patch_editor/wasm/shim/)): the large memory is the heap, no file opens, and there is no clock.

## Natives

A core's Lua can call its own C++. The rows are in `coreapi.h`, in a macro with the core's name in capitals, as [`lua_support/luaapi.h`](../lua_support/luaapi.h) has the host's:

```cpp
#define PAD_FUNCTIONS(X)						\
	X (int, md_wave_open, (const char *pPath, const float *pSpec, unsigned nSpec))
#define PAD_TEST_FUNCTIONS(X)						\
	X (double, md_test_wave_memory, (void))
```

Lua has them as `native.md_wave_open` and `native.test.md_test_wave_memory`. The names are for the whole kernel (`md_` and the thing), and the functions are outside the namespace, with
`using namespace pad;` above them. They run on core 0, in the main loop, and check all that they are given: a nil or a bad number from a script must not stop the Pi
([`notes/coding.md`](../../notes/coding.md#the-natives-lua_support), The natives). One that is for a TG gets its class so, and 0 if the TG is not there or plays another synth:

```cpp
CSynthEngine *pEngine = CLuaAPI::GetSynthesizer ()->GetEngine ();
CToneGenerator *pTG = static_cast<CToneGenerator *> (pEngine->GetTG (nTG - 1, Info));	// (Lua counts from 1)
```

## When something fails

It plays on: the rule of the whole project, for a core.

| What fails | What happens |
|---|---|
| a value in `synth.params` | that one is left out, and Problems says so |
| a description on the card that is wrong, fails as it runs, or means something else than the kernel's | the kernel's own is used, and Problems says why |
| `start`, `banks` | reported; the description's banks alone |
| `lists`, or a file that one names | the name in the voice is kept, and saved. The class gets 0 for it, and plays what it always has (the sampler: the font in the kernel) |
| `looks` | the menu shows the plain number; reported once |
| `file`'s `read` | the performance is not loaded, and the one there was plays on |
| `code` itself, or `api`, `sysex`, `menus` as Lua starts | reported; the core goes on without what it was to give |
| memory for a TG's first use of the synth | the TG keeps the synth it had, and the menu or script is told why |
| a value that is no number, or far out of range, in the C++ | the base class drops the first; `OnVoiceParam` keeps the second to what is safe, and never uses one as an index as it came. The core's host test sends such values |
| the sound is no number, or takes too long | that TG from silence (`ClearSound`); fewer notes (the CPU guard) |

## Real time

Two things can come late, and are measured apart: the **audio**, which has a chunk's time for every TG together
(2.7 ms for 128 frames at 48 kHz, on three cores), and the **notes**, which wait for the main loop's pass on core 0.

| Where | What a core keeps to |
|---|---|
| `Render`, and all that is called under the lock (`OnKeyDown`, `OnVoiceParam`, `StartNote` ...) | no memory taken or given back, no file, no log, no waiting. Work that has a bound, whatever the values: a voice from a file may have any. What costs more than a few µs is worked out once, not in each note or block |
| the lock, `m_SpinLock` | held by `Render` for its own TG and by core 0 for one change. Core 0 waits while the TG renders, so nothing slow is done with it held, on either side |
| the main loop (`code`, `coreapi.cpp`) | a step of 1 or 2 ms, then the next pass: notes wait for it. A file is read by `lists`' `open`, `step` and `close` ([`src/lua/prepare.lua`](../lua/prepare.lua)), 16 KB a pass |
| what a note sounds with (a file's memory, a table) | stays until neither a TG nor a note has it: `close` says false until then. It is never freed in `Render` |
| no memory, no file, a value that is wrong | the TG goes on with what it had, or with what is in the kernel. It is said once, and the name is kept |
| too many notes | `SetVoices` gives fewer, and takes them away without a click. The CPU guard asks for it |

On a Pi: [`tests/hw/chunkbench.lua`](../../tests/hw/chunkbench.lua) (what the notes cost) and [`tests/hw/notelag.lua`](../../tests/hw/notelag.lua) (how long a note waits while voices,
performances and files are loaded).

## What every core must do

[`tests/run-core.sh`](../../tests/run-core.sh) checks it in a kernel ([`tests/lua/core.lua`](../../tests/lua/core.lua), [`remote.lua`](../../tests/lua/remote.lua); the patch editor's live page asks it too): it starts with no error; a note sounds and ends;
the pedals hold it; a panic silences it; a program change, a voice parameter, a curve and the
menus work; a performance saved and loaded gives the same voice; no fault is logged. It plays no
more notes than the core has, and holds it only to the controls that its `uses` lists. What is a core's own to check
there goes in `tests/core-NAME.sh`. With several cores (`SYNTH_CORE="dexed pad"`) it has them together, a synth for each TG ([`tests/lua/synths.lua`](../../tests/lua/synths.lua)).

**What is heard** a core's host test checks (`tests/host/NAME`, by [`everycore.h`](../../tests/host/cores/everycore.h): a dozen lines to say what a plain note of it is): its
pitch, tunings, the bend, detune, a note's own pitch and glides; that nothing clicks when notes are given up; and which are.

[`cores-test.sh`](../../tests/host/cores/cores-test.sh) checks that the host names nothing of any core, and that each core has
the files above.

**To release a core**, take `draft` away, and in the same commit put it in the record of what has been released
(`luajit tools/released.lua . --cores`; the host test `released` fails until then). From then on the test refuses what
would lose something of a file or change its meaning, and says what else a user would notice: another default CC, a factory voice in
another's place, choices whose places changed.

## What is not a core's yet

- **Settings of its own in `minidexed.lua`:** there are none but `synth.params`. `engine.type`, `sound.compressor` and `midi.headerless_sysex_voices` are the DX7's, in the host's
  [`configschema.lua`](../lua/configschema.lua), so that a card's `minidexed.lua` is right for every kernel: another core ignores them.
- **Data in a voice** (a list of steps, say): a voice holds single values. This, the beat and what else is not built: [`notes/open.md`](../../notes/open.md#synth-cores).
- **The controllers** are the DX7's four, each with a range and three switches (pitch, amplitude, EG bias).
- **A kernel without the DX7:** [`src/config/minidexed.lua`](../config/minidexed.lua) gives every default as the DX7 has them (CCs 71 and 74 too), so start such a kernel from an empty
  `minidexed.lua`. The example scripts [`dx7eg.lua`](../../examples/scripts/dx7eg.lua) and [`morph.lua`](../../examples/scripts/morph.lua) and the release's performances are the DX7's.
