# Synth cores

A synth core is how a tone generator (TG) sounds. Everything else (MIDI, scripts, the
matrix, the mixer and effects, menus, screens, files, network, recording) is the host, and is
the same for every core. A core is a folder here, chosen when the kernel is built:

```
SYNTH_CORE=square qemu/build.sh      # or build.sh, make: the default is dexed
```

| Core | What |
|---|---|
| `dexed` | the DX7's engine (Synth_Dexed), with all that was added to it |
| `square` | a pulse wave with one envelope: the least that is a whole core. **Start from this one** |
| `sid` | the C64's sound chip (reSID), a whole one for each note (`sid/README.md`) |
| `sampler` | soundfonts from the card, in stereo (TinySoundFont) (`sampler/README.md`) |

There is one core in a kernel, and no virtual call to it: the host uses the class
`CToneGenerator` and the module `core`, and the build finds the core's. Why it is so:
`notes/divorce.md`.

## To put in another

1. Copy `square/` to `cores/NAME/`.
2. Say what it is in `lua/core.lua`, and write its sound in `tonegenerator.cpp`.
3. `SYNTH_CORE=NAME tests/run-core.sh` builds it, starts it in QEMU and checks what every
   core must do (below). Then try it on a Pi: `SYNTH_CORE=NAME tools/build-hw-all.sh ... 4`.
4. Look at the last section for what is not a core's to change yet.

## What a core has

| File | What |
|---|---|
| `lua/core.lua` | what it is and what it can do: data only (below) |
| `tonegenerator.h` | the class `CToneGenerator`, one object a TG |
| `core.mk` | its objects, include paths and defines (`$(CORE_DIR)` is its folder; `CMSIS.mk`'s `arm_math.h` is there for all) |
| `coreparams.h` | if it has any: `CORE_TG_PARAMETERS(X)`, its own TG parameters, rows as in `core/tgparam.h` |
| `coreapi.h` | if it has any: `CORE_FUNCTIONS(X)`, `CORE_TEST_FUNCTIONS(X)`, its own natives for Lua, rows as in `lua_support/luaapi.h` |

### `core.lua`

One table, with no functions in it (`square/lua/core.lua`). The host reads it as the kernel
starts, and makes of it the voice's files, targets, menus, undo and CCs
(`src/lua/synthcore.lua`). The build checks it, and stops at a mistake with its name
(`tools/corecheck.lua`; the rules are in `src/lua/corespec.lua`). Why it is so, and what is planned:
`notes/core-spec.md`.

| Field | What |
|---|---|
| `name`, `label` | its folder's name, which files have, so it can never change; and what people read |
| `name_size` | the longest name of a voice |
| `voice` | the parameters of a voice: rows, below |
| `banks` | its voices: `{ { name = "Factory", voices = { { name = "Lead", width = 20 }, ... } } }`: what is not at its default; up to 128 in a bank |
| `cc` | what a CC does by default: `{ [74] = "voice.cutoff" }` |
| `uses` | the host's controls that it obeys (`pitch_bend`, `portamento`, `mono`, `detune`, `tuning`, `sustain`, `sostenuto`, `hold`, `note_gain`, `note_pitch`). The menus of the others are not shown |
| `controllers` | what the mod wheel, foot, breath and pressure may move: `{ pitch = "Vibrato", eg_bias = "Cutoff" }`, any of `pitch`, `amplitude` and `eg_bias` (the switches lua-1.6's files have) and what it is in this core. Left out: they move nothing by themselves (the modulation matrix has them for every core), and their menus are not shown |
| `tg` | settings of a TG that stay whatever its voice: rows as a voice's, with a plain name (`chip`) and no group. `core = { sid = { chip = "8580" } }` in a file, `sid.chip` everywhere else, in the TG's menu. The C++ has it among `VoiceParamName` |
| `code` | the name of a module in the core's `lua/`, for what is not data (below) |
| `draft` | `true`: on trial. Files of it are promised nothing |

A row is `{ path, kind, default, ... }`. Rows may be in a group, which is a menu of its own in the voice editor:

| Group | Its parameters | In the menus |
|---|---|---|
| `{ group = "osc", count = 3, label = "Osc", row, ... }` | `osc1.width` to `osc3.width` | Osc 1 to Osc 3; press and turn goes from one to the next |
| `{ group = "filter", label = "Filter", row, ... }` | `filter.cutoff` | Filter |

| Field | What |
|---|---|
| kind | `number` (whole), `real`, `bool`, `choice`, and in a voice `string`: the name of something, a file say |
| default | what a file that does not say means. **Once released it never changes**, nor does the path or the kind |
| `each` | in a group: a default for each of it |
| `init` | what a new voice has, if not the default; may change |
| `min`, `max` | a number has both; may widen |
| `choices` | the names, which files have; more may be added |
| `list`, `size` | a string's: which of `code`'s lists has what it may be; its longest |
| `move` | `"audio"`: a curve or a modulation route moves it at audio rate; `"step"` (a number's, if nothing is said): in steps; `"no"`: neither |
| `label`, `unit`, `step`, `doc` | how it is shown and stepped |

A user has their own way with the parameters in `minidexed.lua`, `synth.params`: `label`, `hide`,
`init`, `step`, and how far the knobs go, `min` and `max`. A copy of `core.lua` in `SD:/lua/`
is used in place of the kernel's, to try a change without a build; if there is a mistake in it,
the kernel's own is used and Problems says why.

### `code`

A module of the core's own (`sampler/lua/fonts.lua`): a table of these, each optional. It may use the
host's modules, but only inside its functions: the host's tools load it with no kernel. An error in one is
reported, and the host goes on without it.

| Part | What |
|---|---|
| `start()` | as Lua starts, a full reset too, before a voice is loaded |
| `banks()` | voice banks after the description's, from the card: the same form, `{ name =, voices = { [n] = voice } }`, n from 1 to 128. Numbers may be left out: the menus step over them, and a program change to one plays the nearest below |
| `lists` | `{ fonts = { names = fn, ... } }`: `names()` gives the texts that a string may be, the first the default's |
| | with `label`, `open`, `step` and `close` too, what a string names is **got ready first** (`src/lua/prepare.lua` says what each does): read in steps in the main loop, while the TG plays on with the voice it had, and shared by the TGs. The class is given the voice when it is ready, and for the string `open`'s number, from 1; 0 if it cannot be had |
| `looks` | `{ ["font.program"] = { format = fn (value, get) } }`: how a parameter shows and steps, as `menu/layout.lua`'s `Looks` has it. `get (name)`: another of its group |

### `CToneGenerator`

**A synth whose notes sound each by itself** derives from
`CTGNotes<CToneGenerator, BlockFrames, VoiceParams, MaxVoices>` (`audio/tgnotes.h`), as `square` and `sid`
do. It has which note a key takes, the pedals, mono, glides, bend, tunings, each note's gain and pitch, the
controllers, and all that the host asks about notes. The core writes `Render`, `OnVoiceParam`, and
`StartNote`, `ReleaseNote`, `StopNote` and `GetLevel`. One that makes its sound at twice the rate has
`audio/halfband.h` to come down.

**Any other** derives from what that has below it, `CTGBase<CToneGenerator, BlockFrames, VoiceParams>` (`audio/tgbase.h`), which queues the
notes and controls, puts each at its place in the chunk, has the lock, `m_SpinLock`, and keeps the
voice's parameters. It also has every member that a core may leave out, doing nothing. The
compiler says what is missing; `square/tonegenerator.h` has all of it. What it cannot say:

| Member | What the host counts on |
|---|---|
| the constructor | (most notes, sample rate, oversampling, TG from 0, engine type). It must sound without any other call |
| `MaxVoices` | the most notes a TG plays, 1 to 64: said here only. The host asks for no more, whatever the polyphony is set to |
| `Channels` | 1 if it is not there; 2: the TG is stereo, and `Render`'s buffer has `frames` of the left, then `frames` of the right. The TG's pan is then the balance of the two; an output that is one TG's alone (8 channels, the Pi 1) has their mean |
| `VoiceParamName[]` | the names of the voice's parameters, as `core.lua` has them, in the class's own order. `OnVoiceParam` gives that place. Nothing else of `core.lua` is written in C++ |
| `OnVoiceParam (n, value)` | parameter `n` sounds at this value from now: a voice loaded, an edit, or a curve on its way. Under the lock. A choice is its place in the list from 0, a switch 0 or 1. The value is a number, but **keep it to what is safe**: a file's or a curve's may be past any range |
| `OnKeyDown`, `OnKeyUp`, `OnControl` | called under the lock, on core 0 or a rendering core, and never from both at once. Panic (0) is silence at once, and the pedals up; notes off (0) lets every key go |
| `Render (buffer, frames)` | on any audio core. Take the lock, call `Take ()`, then `RenderEvents ()`, whose parts are whole blocks. Mono, full scale 1.0. True: something is left for `FinishChunk`, or `FinishFour`, which takes four TGs at once (the DX7's compressors gain by it) |
| `ApplyParam (n, values)` | parameter `n` of `core/tgparam.h` has changed; `values` has them all. From core 0, or from an audio core when a curve moves it. Leave out what the synth cannot do. The host keeps volume, pan, sends, delay and polyphony |
| `SetGain` | volume and expression together. Ramp it, or a fader clicks |
| `SetVoices` | fewer may come while notes play (the CPU guard) |
| `SetTuning` | a table of `log2 (Hz) * (1 << 24)` for the 128 keys, or 0: equal temperament |
| `GetVoiceCount` | the notes sounding; the keys down and pedals as the events still waiting will leave them (`ReplayWaiting`). A TG that changes channel lets its notes go by it |
| `CurveTarget`, `CurveTargets` | what a curve or a modulation route may move at audio rate that is no parameter of the voice or the TG (the DX7's `op3.gain`) |
| `ClearSound` | a sample that was no number came out: forget it (filters, delays) |

**Real time:** `Render` runs on three cores with a chunk of 64 frames in under 1.3 ms for every
TG. No memory, no log, no waiting. What a note-on needs may be worked out in `OnKeyDown`,
which mostly runs on core 0.

## What every core must do

`tests/run-core.sh` checks it (`tests/lua/core.lua`): a note sounds, at its pitch, and ends;
the pedals hold it; a panic silences it; a program change, a voice parameter, a curve and the
menus work; a performance saved and loaded gives the same voice; no fault is logged. It plays no
more notes than the core has, and holds it only to the controls that its `uses` lists.

`tests/host/cores.sh` checks that the host names nothing of any core, and that each core has
the files above.

## The old form

The core `dexed` is not described by data yet (`notes/core-spec.md`, section 10): its `core.lua` has
functions, and a `voice` that is one tells the host so. What they are, which `synthcore.lua` has too for the other
cores. The host tools load it as well as the kernel, so it may not require `native` as it loads.

| Field | What |
|---|---|
| `Name`, `NameSize` | the core's; the longest voice name |
| `MaxBank`, `PerBank` | the highest voice bank, and a bank's voices (from 1) |
| `TGRows` | its settings in a performance file, rows as in `perffile.lua`: `{ { after = "detune", row, ... }, { row, ... } }`. One with a TG parameter's name is bound to it; the others are bound by `voice`'s `bindings` |
| `CC` | what a CC does by default that is the core's: `{ [74] = "cutoff" }` |
| `check` | `{ [kind] = fn(v) -> v or nil }`: the kinds of value that are its own |
| `StateKeys` | what `synth.tgs[tg]` keeps for it, and the setting each starts at |
| `read_tg(file, where, warnings)` | a TG as a file has it, before it is checked; and what of its voice it does not understand (`voice_kept`, `perffile.lua`'s `parse`), or nil |
| `write_tg(list, indent, kept, hex)` | a TG's settings, before they are written, with what `read_tg` kept in the voice; hex: quickly, as bytes if it can |
| `VoiceKeys`, `json_voice(tg)` | the settings that are the voice, and the voice in the patch editor's JSON |
| `json_tg(out)` | may be nil: a TG for that JSON, as it is written |
| `voice(synth, host)` | adds its voice functions to `synth` (below); returns `{ bindings, start(cfg), boot(tg, state) }` |
| `sysex(midi, synth)` | sets `midi.send_voice`; returns `{ take(data, n, device, cable), commands, entries }` |
| `menus(layout)` | sets `layout.Menus.edit_voice`, and adds its menus, looks and formats (`layout.insert`: after the item that edits a path, never by a name shown). A menu that is one of several alike has `part = "OP%d"` |
| `voice_target(name)` | the target of a voice parameter (`voice.width`, `op3.level`), or nil. One of several parts alike has `part` and `key` (`targets.lua`) |
| `engine_target(name, host)` | the target of one of its curve targets, or nil |

The functions `voice` adds to `synth`. A TG that does not play gives nil and why
(`host.no_tg`), and a change calls `host.changed`:

| Function | What |
|---|---|
| `bank_valid(b)`, `bank_next(b, up)`, `bank_name(b)`, `bank_voice_name(b, n)` | the voice banks |
| `load_bank_voice(tg, b, n)`, `store_voice(tg, b, n)` | a bank's voice into a TG; the TG's into a bank |
| `voice_name(tg)`, `set_voice_name(tg, name)` | |
| `voice_field(path)` | a voice parameter: its part (0: the whole voice's), and `{ name, ..., label, format = }`: the third is the menus' name for it |
| `voice_get(tg, path)`, `voice_set(tg, path, v)` | |
| `voice_copy(tg)`, `voice_paste(tg, v, part)` | the whole voice, for undo, unison and copies. The host never looks in it. What its file had that is not understood goes with it (`synth.tgs[tg].voice_kept`); a voice loaded ends it. With a part, only that is put back |
| `voice_part(path)` | the part of the voice that setting `path` may change more of; nil: it alone |
| `voice_path(n)` | the parameter that the hook `voice.edited`'s number is |
| `voice_random(tg)`, `voice_hash(tg)` | Randomize; a number for `synth.dump` to compare |

## What is not a core's yet

- **Settings:** `engine.type`, `sound.compressor`, `midi.headerless_sysex_voices` are the DX7's
  but still in `configschema.lua`. Another core ignores them. It has no settings of its own there
  but `synth.params`.
- **Data in a voice** (`data`), and the parts of `code` that the DX7 needs: planned (`notes/core-spec.md`).
- **Voices stored in a bank:** a performance saves a voice.
- **The card:** `src/config/minidexed.lua` gives every default as the DX7's core has them (CCs 71
  and 74 too), and the performances have DX7 voices. With another core start from an empty
  `minidexed.lua`. A DX7's performance plays the core's first voice; the DX7's settings in it are kept,
  and saved again.
- **The controllers** are the DX7's four, each with a range and three switches (pitch,
  amplitude, EG bias).
- **Voice banks on the card** (`.syx` files, their numbers and names) are in the DX7's
  `voices.lua`. A core with files of its own writes its own reader.
- **The patch editor:** see `notes/divorce.md`, The patch editor.
- **Example scripts** `dx7eg.lua` and `morph.lua`, `docs/` and the release's performances are for
  the DX7.
