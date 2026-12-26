# Synth cores

A synth core is how a tone generator (TG) sounds. Everything else (MIDI, scripts, the
matrix, the mixer and effects, menus, screens, files, network, recording) is the host, and is
the same for every core. A core is a folder here, chosen when the kernel is built:

```
SYNTH_CORE=square qemu/build.sh      # or tools/build.sh, make: the default is dexed
```

| Core | What |
|---|---|
| `dexed` | the DX7's engine (Synth_Dexed), with all that was added to it ([`dexed/README.md`](dexed/README.md)). Not one to start from: it has a past to keep |
| `square` | a pulse wave with one envelope: the least that is a whole core. **Start from this one** |
| `sid` | the C64's sound chip (reSID), a whole one for each note ([`sid/README.md`](sid/README.md)) |
| `sampler` | soundfonts from the card, in stereo (TinySoundFont) ([`sampler/README.md`](sampler/README.md)) |
| `pad` | long, soft waves made from a sampled sound's harmonics, as PADsynth makes them ([`pad/README.md`](pad/README.md)) |

There is one core in a kernel, and no virtual call to it: the host uses the class
`CToneGenerator` and the module `core`, and the build finds the core's. Why it is so:
[`notes/divorce.md`](../../notes/divorce.md).

## To put in another

1. Copy [`square/`](square/) to `cores/NAME/`.
2. Say what it is in `lua/core.lua`, and write its sound in `tonegenerator.cpp`.
3. `SYNTH_CORE=NAME tests/run-core.sh` builds it, starts it in QEMU and checks what every
   core must do (below). Then try it on a Pi: `SYNTH_CORE=NAME tools/build-hw-all.sh ... 4`.
4. Look at the last section for what is not a core's to change yet.

## What a core has

| File | What |
|---|---|
| `lua/core.lua` | what it is and what it can do: data only (below) |
| `tonegenerator.h` | the class `CToneGenerator`, one object a TG |
| `core.mk` | its objects, include paths and defines (`$(CORE_DIR)` is its folder; the host's loops over samples, [`audio/dsp/dsp.h`](../audio/dsp/dsp.h), are there for all) |
| [`coreparams.h`](dexed/coreparams.h) | the DX7's only (`bare`, below), whose TG settings are among the host's: rows as in [`core/tgparam.h`](../core/tgparam.h). Another core has its in `tg`, and the check refuses this file |
| `coreapi.h` | if it has any: `CORE_FUNCTIONS(X)`, `CORE_TEST_FUNCTIONS(X)`, its own natives for Lua, rows as in [`lua_support/luaapi.h`](../lua_support/luaapi.h) |

### `core.lua`

One table, with no functions in it ([`square/lua/core.lua`](square/lua/core.lua)). The host reads it as the kernel
starts, and makes of it the voice's files, targets, menus, undo and CCs
([`src/lua/synthcore.lua`](../lua/synthcore.lua)). The build checks it, and stops at a mistake with its name
([`tools/corecheck.lua`](../../tools/corecheck.lua); the rules are in [`src/lua/corespec.lua`](../lua/corespec.lua)). Why it is so:
[`notes/core-design.md`](../../notes/core-design.md). What may not change once it is released, and what a file holds:
[`notes/compatibility.md`](../../notes/compatibility.md).

| Field | What |
|---|---|
| `name`, `label` | its folder's name, which files have, so it can never change; and what people read |
| `name_size` | the longest name of a voice |
| `voice` | the parameters of a voice: rows, below |
| `banks` | its voices: `{ { name = "Factory", voices = { { name = "Lead", width = 20 }, ... } } }`: what is not at its default; up to 128 in a bank. Left out if `code` has them all |
| `per_bank`, `max_bank` | with banks from `code`: a bank's voices (128) and the highest bank (1024), if not these |
| `cc` | what a CC does by default: `{ [74] = "voice.cutoff" }` |
| `uses` | the host's controls that it obeys (`pitch_bend`, `portamento`, `mono`, `detune`, `tuning`, `sustain`, `sostenuto`, `hold`, `note_gain`, `note_pitch`). The menus of the others are not shown |
| `controllers` | what the mod wheel, foot, breath and pressure may move: `{ pitch = "Vibrato", eg_bias = "Cutoff" }`, any of `pitch`, `amplitude` and `eg_bias` (the switches lua-1.6's files have) and what it is in this core. Left out: they move nothing by themselves (the modulation matrix has them for every core), and their menus are not shown |
| `tg` | settings of a TG that stay whatever its voice: rows as a voice's, `move` too, with a plain name (`chip`), no group and no `init`; no strings yet. `core = { sid = { chip = "8580" } }` in a file, `sid.chip` everywhere else, in the TG's menu. The C++ has it among `VoiceParamName` |
| `live` | what is only moved, never saved: rows as a voice's, numbers, each a curve target of that name in the C++ (`CurveTarget`): the DX7's `op3.gain`. A value set without a curve goes through `code`'s `live` |
| `code` | the name of a module in the core's `lua/`, for what is not data (below) |
| `draft` | `true`: on trial. Files of it are promised nothing |
| `bare` | `true`: its names have no `voice.` or `NAME.` before them, and its TG settings are among the host's, each a TG parameter of the C++'s ([`coreparams.h`](dexed/coreparams.h)). Only the DX7's, as lua-1.6's files have them: the check refuses another |

A row is `{ path, kind, default, ... }`. Rows may be in a group, which is a menu of its own in the voice editor:

| Group | Its parameters | In the menus |
|---|---|---|
| `{ group = "osc", count = 3, label = "Osc", row, ... }` | `osc1.width` to `osc3.width` | Osc 1 to Osc 3; press and turn goes from one to the next |
| `{ group = "filter", label = "Filter", row, ... }` | `filter.cutoff` | Filter |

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
| `move` | `"audio"`: a curve or a modulation route moves it at audio rate; `"step"` (a number's, if nothing is said): in steps; `"no"`: neither. A choice and a switch are not moved, unless this is `"step"` |
| `affects` | `true`, in a group with a count: setting it changes others of its group (the DX7's wave sets P1 and P2), so undo puts the group back |
| `made` | `true`, of one that is no string and has `move = "no"`: the engine does not have it. What a string of its group names is made with it (the pad's wave: `key`, below), again when it is set |
| `after` | a TG's setting of a `bare` core: the host's row that it and those next to it come after, in a file |
| `label`, `unit`, `step`, `doc` | how it is shown and stepped |

A user has their own way with the parameters in `minidexed.lua`, `synth.params`: `label`, `hide`,
`init`, `step`, and how far the knobs go, `min` and `max`. A copy of `core.lua` in `SD:/lua/`
is used in place of the kernel's, to try a change without a build. It may change what is shown, how far the
knobs go, `init`, the banks, the CCs, `uses` and `controllers`. What a value means is the kernel's to say: the parameters
there are, their kinds and defaults, and each choice's place in its list, which is what the C++ is given
(`corespec.unlike`). If one of those is not the kernel's, as in a copy that is older than the kernel, or if there is a mistake in it, the
kernel's own is used and Problems says why.

### `code`

A module of the core's own ([`sampler/lua/fonts.lua`](sampler/lua/fonts.lua)): a table of these, each optional. It may use the
host's modules, but only inside its functions: the host's tools load it with no kernel. What an error in one does is
[below](#when-something-fails).

| Part | What |
|---|---|
| `start()` | as Lua starts, a full reset too, before a voice is loaded, and before `synth` is there: what needs that goes in `api` |
| `banks()` | voice banks after the description's, from the card: the same form, `{ name =, voices = { [n] = voice } }`, n from 1 to 128. Numbers may be left out: the menus step over them, and a program change to one plays the nearest below |
| `lists` | `{ fonts = { names = fn, ... } }`: `names()` gives the texts that a string may be, the first the default's |
| | with `label`, `open`, `step` and `close` too, what a string names is **got ready first** ([`src/lua/prepare.lua`](../lua/prepare.lua) says what each does): read in steps in the main loop, while the TG plays on with the voice it had, and shared by the TGs. The class is given the voice when it is ready, and for the string `open`'s number, from 1; 0 if it cannot be had |
| | `key(v, get)`, if what is got ready is not the text `v` alone: the name that `open` gets, made of others of the string's group too (`get("bandwidth")`). The same name is the same thing. What follows a line's end in it is not shown. `keep`: ms that one nobody wants is kept, if not a minute |
| `looks` | `{ ["font.program"] = { format = fn (value, get) } }`: how a parameter shows and steps, as [`menu/layout.lua`](../lua/menu/layout.lua)'s `Looks` has it. `get (name)`: another of its group |
| `menus(layout)` | what the description cannot say of the menus, after they are made of it ([`menu/layout.lua`](../lua/menu/layout.lua); `layout.insert` puts an item after the one that edits a path, never by a name shown) |
| `live(tg, path, v)` | sets one of `live` |
| `sysex(midi, synth)` | SysEx of its own: sets `midi.send_voice`, and returns `{ take(data, n, device, cable), commands, entries }` ([`dexed/lua/dx7sysex.lua`](dexed/lua/dx7sysex.lua)) |
| `library()` | what [`src/lua/library.lua`](../lua/library.lua) asks of the core's files: where they are, their suffix, which voices are in one, one of them. The TG menu has Library then |
| `api(synth, host)` | what needs `synth`: functions for scripts, put in it, some perhaps in place of the host's; and hooks (one on `tick` runs in each pass). `host`: `voice(tg)`, `play(tg, voice)`, `put(tg, voice)`, `state(tg)`, `changed()`, ... Returns nil, or `{ bindings, start(settings), boot(tg, state) }` |

Three more are for a core with a past, whose voices, files or banks have a form already. A new core needs none of
them; the DX7 has all ([`dexed/lua/dx7.lua`](dexed/lua/dx7.lua)):

| Part | What |
|---|---|
| `store(params)` | what a voice is, if not the host's name and values (the DX7's: 156 bytes and 78 more). A table: `fresh()` a new one, `copy(v)`, `get(v, path)` and `set(v, path, x)` in the description's values (`set`: false if it is none), `part(to, from, "op3")` a group copied, `name(v)`, `rename(tg, v, text)`; to the engine: `send(tg, v)` whole, `send_one(tg, v, path)` what was set, `update(tg, was, v)` what differs, the notes playing on; perhaps `random()`. **Lua's is the voice**, and the engine is only told: it is never read back |
| `file` | the voice in a performance's TG, if not `voice_data = { name =, PATH = }`: `{ rows, check, read(file, where, warnings), write(list, indent, kept, hex), json(tg) }`. `rows`: the settings that are the voice, as [`perffile.lua`](../lua/perffile.lua) has rows; `read` gives the TG as those have it, and what it did not understand, which `write` is given again |
| `banks()` | may give functions in place of a list: `valid(b)`, `numbers()` (every bank there is, in order, no file read for it), `next(b, up)`, `name(b)`, `voice_name(b, n)`, `load(b, n)`, and `store(b, n, voice, kept, tg)` if voices can be stored in them (the menu has Store then), and `keep(voice, kept)`, which finds the place itself (Keep) |

### `CToneGenerator`

**Derive from `CTGNotes<CToneGenerator, BlockFrames, VoiceParams, MaxVoices>`** ([`audio/tgnotes.h`](../audio/tgnotes.h)), as all here but the
DX7's do, also if the notes share one sound (an organ's wheels: they are then what `RenderBlock` adds up). It has which
note a key takes, the pedals, mono, glides, bend, tunings, each note's gain and pitch, the controllers, the frame
of `Render`, and all that the host asks about notes. The core has these, public, called under the lock:

| Member | What it does |
|---|---|
| `OnVoiceParam (n, value)` | below |
| `RenderBlock (out, stride, frames)` | adds a block, `BlockFrames` long at the most, to `out`, which is silent; the right side of a stereo core at `out + stride`. It goes through the notes, i from 0 to `MaxVoices`, with `IsOn (i)`, and says `End (i)` once one is silent |
| `StartNote (i, idle)` | note i starts; `idle` false: it still sounds, and goes on from there |
| `GetLevel (i)` | how loud it is now, 1 the most |
| `ReleaseNote (i)`, `StopNote (i)` | if it is to know that a note is let go, or given up |

As it renders it reads what a note is, `m_Note[i]`: `uchKey`, `uchVelocity`, `State` (`NoteReleased`: let go), and `fGain`, **to which it ramps the note over
the block**: then nothing clicks, as a note given up (a panic, fewer voices) has a gain of 0 for one block more, and is ended. `NotePitch (i, SharedPitch (),
frames)` is its pitch in semitones with all that moves it, `Hz ()` that in Hz, `Sourced (SourcePitch)` what the wheel, foot, breath and pressure ask of `controllers`, 0 to 1,
`IsQuiet (blocks)` true once nothing has sounded for so long. `ForEach (fn)` goes through every TG there is, for a native: which has this file?
One that makes its sound at twice the rate has [`audio/halfband.h`](../audio/halfband.h) to come down.

**Only a synth that has all of this already** (the DX7's) derives from what is below it, `CTGBase<CToneGenerator, BlockFrames, VoiceParams>` ([`audio/tgbase.h`](../audio/tgbase.h)), which queues the
notes and controls, puts each at its place in the chunk, has the lock, `m_SpinLock`, and keeps the
voice's parameters. It also has every member that a core may leave out, doing nothing. The
compiler says what is missing. What it cannot say (`CTGNotes` has done those from `OnKeyDown` to `GetVoiceCount`):

| Member | What the host counts on |
|---|---|
| the constructor | (most notes, sample rate, oversampling, TG from 0, engine type). It must sound without any other call |
| `MaxVoices` | the most notes a TG plays, 1 to 64: said here only. The host asks for no more, whatever the polyphony is set to |
| `Channels` | 1 if it is not there; 2: the TG is stereo, and `Render`'s buffer has `frames` of the left, then `frames` of the right. The TG's pan is then the balance of the two; an output that is one TG's alone (8 channels, the Pi 1) has their mean |
| `VoiceParamName[]` | the names of the voice's parameters, as `core.lua` has them, in the class's own order. `OnVoiceParam` gives that place. Nothing else of `core.lua` is written in C++ |
| `OnVoiceParam (n, value)` | parameter `n` sounds at this value from now: a voice loaded, an edit, or a curve on its way. Under the lock. A choice is its place in the list from 0, a switch 0 or 1. The value is a number, but **keep it to what is safe**: a file's or a curve's may be past any range |
| `OnKeyDown (key, velocity, gain)`, `OnKeyUp`, `OnControl` | called under the lock, on core 0 or a rendering core, and never from both at once. The gain, 0 to 1, is the note's from its first sample (a soft layer's), and `SetNoteGain` multiplies it: a core that cannot leaves it out, and `note_gain` out of its `uses`. Panic (0) is silence, within a block, and the pedals up; notes off (0) lets every key go |
| `Render (buffer, frames)` | on any audio core. Take the lock, call `Take ()`, then `RenderEvents ()`, whose parts are whole blocks. Mono, full scale 1.0. True: something is left for `FinishChunk`, or `FinishFour`, which takes four TGs at once (the DX7's compressors gain by it) |
| `ApplyParam (n, values)` | parameter `n` of [`core/tgparam.h`](../core/tgparam.h) has changed; `values` has them all. From core 0, or from an audio core when a curve moves it. Leave out what the synth cannot do. The host keeps volume, pan, sends, delay and polyphony |
| `SetGain` | volume and expression together. Ramp it, or a fader clicks |
| `SetVoices` | fewer may come while notes play (the CPU guard) |
| `SetTuning` | a table of `log2 (Hz) * (1 << 24)` for the 128 keys, or 0: equal temperament |
| `GetVoiceCount` | the notes sounding; the keys down and pedals as the events still waiting will leave them (`ReplayWaiting`). A TG that changes channel lets its notes go by it |
| `CurveTarget`, `CurveTargets` | what a curve or a modulation route may move at audio rate that is no parameter of the voice or the TG (the DX7's `op3.gain`) |
| `ClearSound` | a sample that was no number came out: forget it (filters, delays) |

### When something fails

It plays on: the rule of the whole project, for a core.

| What fails | What happens |
|---|---|
| a value in `synth.params` | that one is left out, and Problems says so |
| a `core.lua` on the card that is wrong, or means something else than the kernel's | the kernel's own is used, and Problems says why |
| `start`, `banks` | reported; the banks of `core.lua` alone |
| `lists`, or a file that one names | the name in the voice is kept, and saved. The class gets 0 for it, and plays what it always has (the sampler: the font in the kernel) |
| `looks` | the menu shows the plain number; reported once |
| `file`'s `read` | the performance is not loaded, and the one there was plays on |
| `api`, `sysex`, `menus` as Lua starts | **nothing catches it:** Lua's start fails. They are the kernel's own code, so [`tests/run-core.sh`](../../tests/run-core.sh) finds it |
| a value that is no number, or far out of range, in the C++ | the base class drops the first; `OnVoiceParam` keeps the second to what is safe, and never uses one as an index as it came. The core's host test sends such values |
| the sound is no number, or takes too long | that TG from silence (`ClearSound`); fewer notes (the CPU guard) |

### Real time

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
there goes in `tests/core-NAME.sh`.

**What is heard** a core's host test checks (`tests/host/NAME`, by [`everycore.h`](../../tests/host/cores/everycore.h): a dozen lines to say what a plain note of it is): its
pitch, tunings, the bend, detune, a note's own pitch and glides; that nothing clicks when notes are given up; and which are.

[`cores-test.sh`](../../tests/host/cores/cores-test.sh) checks that the host names nothing of any core, and that each core has
the files above.

**To release a core**, take `draft` away, and in the same commit put it in the record of what has been released
(`luajit tools/released.lua . --write VERSION`; the host test `released` fails until then). From then on the test refuses what
would lose something of a file or change its meaning, and says what else a user would notice: another default CC, a factory voice in
another's place, choices whose places changed.

## What is not a core's yet

- **Settings:** `engine.type`, `sound.compressor`, `midi.headerless_sysex_voices` are the DX7's
  but in the host's [`configschema.lua`](../lua/configschema.lua), so that a card's `minidexed.lua` is right for every kernel: another core
  ignores them. It has no settings of its own there but `synth.params`.
- **Data in a voice** (a list of steps, say): a voice holds single values. This, and what else is not built: [`notes/open.md`](../../notes/open.md#synth-cores).
- **The card:** [`src/config/minidexed.lua`](../config/minidexed.lua) gives every default as the DX7's core has them (CCs 71
  and 74 too), and the performances have DX7 voices. With another core start from an empty
  `minidexed.lua`. A DX7's performance plays the core's first voice; the DX7's settings in it are kept,
  and saved again.
- **The controllers** are the DX7's four, each with a range and three switches (pitch,
  amplitude, EG bias).
- **The patch editor** plays and edits the DX7's ([`notes/divorce.md`](../../notes/divorce.md#the-patch-editor), The patch editor). Its live page
  ([`patch_editor/site/live.html`](../../patch_editor/site/live.html)) is made of what the kernel says it has, so it has every core's parameters.
- **Example scripts** [`dx7eg.lua`](../../examples/scripts/dx7eg.lua) and [`morph.lua`](../../examples/scripts/morph.lua), [`docs/`](../../docs/) and the release's performances are for
  the DX7.
