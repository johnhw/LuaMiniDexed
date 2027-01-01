# What every synth has in common

The DX7's core came first, and much of what a player could do with it is now true of every synth here. A new core respects all of it. Work through this page as you write one, and again before its `draft` mark comes off.

- [The rule](#the-rule)
- [What the host does for you](#what-the-host-does-for-you)
- [What your core has to do](#what-your-core-has-to-do)
- [What stays the DX7's own](#what-stays-the-dx7s-own)
- [How an exception is written](#how-an-exception-is-written)
- [The exceptions there are](#the-exceptions-there-are)

## The rule

**A player who knows one synth knows them all.** The bend, the pedals, a scale or a glide does on your synth what it does on the others.

**If your core cannot do one of these, or should not, say so explicitly, with the reason:** [below](#how-an-exception-is-written). A gap that nobody wrote down looks like a bug to the player, and to the next developer.

It is no exception if your sound has no use for something and it does no harm there. It is one if a control is there and does nothing, or does something else.

## What the host does for you

With nothing written in the core. These hold for any core, on `CTGNotes` or not, unless the third column says otherwise.

| Feature | Where | To know |
|---|---|---|
| channel, device, note limits, every Nth note, note shift | [`midi.lua`](../lua/midi.lua), [`synth.lua`](../lua/synth.lua), `ApplyNoteLimits` in [`synthengine.cpp`](../core/synthengine.cpp) | the shift comes before the core: it is given another key, and a scale is moved by keys, not by semitones |
| velocity range, velocity curve | [`layers.lua`](../lua/layers.lua), [`response.lua`](../lua/response.lua) | the velocity that you get has its curve already |
| pan, reverb and delay sends, the TG's delay | `ApplyTGParam` in [`synthengine.cpp`](../core/synthengine.cpp) | a stereo core's pan is its balance |
| unison, over several TGs | [`unison.lua`](../lua/menu/unison.lua) | how far apart in pitch: by `detune`, below |
| modulation matrix, macros, curves, CCs, NRPNs, MIDI learn, OSC | [`targets.lua`](../lua/targets.lua), [`modmatrix.lua`](../lua/modmatrix.lua) | they reach your parameters by the `move` of each row. `cc` in the description gives the usual CCs (71 to 74) a meaning in your synth |
| bank select, program change, names of voices, Randomize, undo, copy | [`synthcore.lua`](../lua/synthcore.lua) | from `voice` and `banks` in the description |
| Store and Keep: the user's own voices, bank 128 | [`ownvoices.lua`](../lua/ownvoices.lua) | the DX7 has its `.syx` banks instead |
| the voice, with its edits, saved in a performance | [`perffile.lua`](../lua/perffile.lua), [`synthcore.lua`](../lua/synthcore.lua) | what is not at its default. So a default never changes once it is released |
| menus, the patch editor, the live page, the synth asked over MIDI | from the description ([`remote.md`](../../notes/remote.md), [`editor-cores.md`](../../notes/editor-cores.md)) | |

## What your core has to do

Derived from `CTGNotes` ([`tgnotes.h`](../audio/tgnotes.h)), most of this is a line in the render. One derived from `CTGBase`, as the DX7's is, does all of it itself. The word in the second column is the feature's name in
the description's `uses`; "-" means that it has none.

| Feature | `uses` | With `CTGNotes` | Without: the member of the class |
|---|---|---|---|
| **microtuning:** scales, the TG's own, MIDI Tuning Standard, the master tune | `tuning` | take the pitch from `NotePitch ()` **in each block**, not from the key as the note starts | `SetTuning`, and `Retune` if notes read it only as they start |
| **pitch bend,** its range and its steps | `pitch_bend` | `SharedPitch ()`, given to `NotePitch` | `ApplyParam` |
| **detune** | `detune` | the same. A step is a cent, or `detune_cents` | `ApplyParam` |
| **portamento, glissando,** fingered or full time, CC 65 | `portamento` | in `NotePitch ()` | `ApplyParam` |
| **each note's own pitch** (scripts, MPE) | `note_pitch` | in `NotePitch ()` | `OnNoteOwn` |
| **each note's own gain** (soft layers, scripts) | `note_gain` | ramp to `m_Note[i].fGain` | `OnKeyDown`'s gain, `OnNoteOwn` |
| **mono,** with legato | `mono` | done. A legato note is not started again: `StartNote` is not called, only the pitch moves; `LegatoNote (i)` if yours has more to change, as the sampler's samples | `ApplyParam`, `OnKeyDown`, `OnKeyUp` |
| **sustain, sostenuto, hold;** all notes off; panic | `sustain`, `sostenuto`, `hold` | done; end each note with `End (i)`. `ReleaseNote` says that one is let go | `OnControl` |
| **polyphony, and which note gives way** | - | done, by `GetLevel (i)`. Say `MaxVoices`, go on from where a note is if `bIdle` is false | `SetVoices`, `OnKeyDown` |
| **mod wheel, foot, breath, aftertouch:** a range, a curve, and switches for pitch, amplitude and EG bias | `controllers`, a field of its own | add `Vibrato (i)` to the pitch, and use `Sourced ()` for the others. `controllers` says which you have, and what each is called | `OnControl`, `ApplyParam`, `SetResponse` |
| **velocity** makes a note softer | - | yours: `m_Note[i].uchVelocity`. A parameter for how much | `OnKeyDown` |
| **envelopes, LFOs and routes for each note,** poly aftertouch among their sources | - | `move = "note"` in the rows, `true` in the class, and `NoteParams (i)` ([`api.md`](api.md#what-moves-each-note)) | nothing: your own |
| **volume and expression** | - | done | `SetGain`, ramped |
| **overdrive** | `overdrive` | done | `ApplyParam` |
| **the TG's filter and compressor** | `tone`, a field of its own | done ([`api.md`](api.md#filter-and-compressor)) | `ApplyParam`, `Render` |
| **oversampling** | - | use `m_fSampleRate` ([`api.md`](api.md#oversampling)) | the constructor's number |

**What checks it:** `Obeys`, `Keys` and `GivenUp` in [`everycore.h`](../../tests/host/cores/everycore.h), which your host test calls, and [`core.lua`](../../tests/lua/core.lua) in a kernel. They do not hear whether a control
suits your sound, nor what mono legato does to it. Try these by ear: a scale, a full bend, a slow glide, mono legato over three octaves, each pedal, and the wheel.

## What stays the DX7's own

A new core need not have these, and writes nothing about it.

| What | Why |
|---|---|
| voices over SysEx, voice edits by its SysEx, `.syx` banks, the library | it has forty years of files. The others' voices go by [`remote.md`](../../notes/remote.md) and with the performance. A core with files of its own may have `library` and `sysex` ([`api.md`](api.md#code-what-is-not-data)) |
| `engine.type`, the operators' waves, algorithms of a script's own | they are FM's |
| `phase`: notes started at zero, for a unison | the square's, `retro`'s, the SID's and the sampler's notes always begin at the wave's beginning (for the pad see below); `analog` has Osc Key Sync in the voice |
| blending two voices ([`morph.lua`](../../examples/scripts/morph.lua)) | it knows the DX7's bytes only; for all synths it is not done ([`open.md`](../../notes/open.md#synth-cores)) |

## How an exception is written

In the same commit as the core, in up to three places:

1. **The description, if it has a field for it.** Give `uses` with every control that works and leave out the one that does not; leave the switch out of `controllers`; or say `tone = false`, in the class too. The menus then do not show it, and the
   test in the kernel does not ask for it. The setting stays in the performance file and does nothing (with `tone = false` there is none). [`everycore.h`](../../tests/host/cores/everycore.h) reads no `uses`: it checks every control, so it needs a way to leave yours out.
2. **A row in [the table below](#the-exceptions-there-are),** with the reason. Always.
3. **The core's `README.md`,** in the player's words, if a player would notice.

The reason is one of two, and says which: it **cannot** (and what would have to be different), or it **should not** (and who decided). "Not done yet" is no exception: that goes in [`open.md`](../../notes/open.md#synth-cores).

For example, in a piano that is modelled from its strings, a scale might be more than another number for the pitch. If that turned out so, the description would have a `uses` without `tuning`, and the row might be:

| Core | Feature | What it does instead | Why |
|---|---|---|---|
| (a modelled piano) | microtuning | always equal temperament; no Scale in the TG's menu | cannot: each string's model is worked out beforehand for its pitch |

That shows the form only. Nothing has been decided or tried about such a core.

## The exceptions there are

As the code has it on 30 December 2026. "Not recorded" means that neither the code nor a note gives a reason: whoever knows it, or decides it, writes it here.

| Core | Feature | What it does instead | Why |
|---|---|---|---|
| `dexed` | detune | a step is 2 cents, not 1 | saved performances rest on it ([`synth.md`](../../notes/synth.md#where-the-dx7-differs-from-the-other-synths)) |
| `dexed` | mono | the highest key held plays, not the last struck, unless the TG's `mono_priority` says | the same |
| `dexed` | hold (CC 69) | a latch: the next key ends the notes that it holds. On the others it is a second sustain pedal | the same |
| `dexed` | microtuning | a note that sounds keeps its pitch when the scale changes, until `Retune`; the TG's own setting calls that | not recorded |
| `dexed` | which note gives way | of those that only a pedal holds the quietest goes, not the oldest; one that sostenuto holds counts as a key that is down | not recorded |
| `dexed` | poly aftertouch | a key's own pressure does not reach its note. A script can make it louder (`expression.poly_pressure`) | not recorded |
| `dexed` | envelopes, LFOs and routes for each note | its own envelopes and LFO | they are its sound ([`core-design.md`](../../notes/core-design.md#what-moves-each-note)) |
| `dexed` | overdrive | at the oversampled rate, before its filter. The others' runs at the audio rate | changing the others: only if somebody hears it ([`open.md`](../../notes/open.md#synth-cores)) |
| `dexed` | compressor | on by default, off on the others | files have it so ([`core-design.md`](../../notes/core-design.md#the-tgs-filter-and-compressor)) |
| `square` | the TG's filter and compressor | none (`tone = false`) | the user's word: it stays as small as a core can be |
| `square` | envelopes, LFOs and routes for each note, and so poly aftertouch | none | it is the least that is a whole core |
| `square` | controllers | vibrato only | the same |
| `square` | velocity | always at full depth, no parameter | the same |
| `sid`, `sampler`, `retro` | controllers: amplitude | no switch for it. A tremolo is a route (`lfo1` by `mod_wheel` to `level`), or the matrix's to `volume`. The SID has no `level`, so there only the matrix | not recorded |
| `sid` | oversampling | 2x at the least, 4x at the most (at 48 kHz) | more would leave too few of the chip's cycles for a sample ([`README.md`](sid/README.md)) |
| `sid` | velocity | its depth is another feel: at 50 a soft note (32 of 127) is 6 dB down, on the sampler and in `retro` 12; at 99 all are 24 | sounds are saved with it (the user) |
| `sampler` | microtuning, glides | they move a sample as far as the font has its keys tuned: a drum, not at all. The bend, detune and a note's own pitch move every sample | the font says so (`pitch_keytrack`, [`tonegenerator.cpp`](sampler/tonegenerator.cpp)) |
| `sampler` | mono, legato | the sample goes on at the next key's pitch only if it is that key's too. Else (the font's next zone, another drum) the key's own start, from their beginning | a sample is right for its own keys only (`LegatoNote`, [`tonegenerator.cpp`](sampler/tonegenerator.cpp)) |
| `pad` | oversampling | 2x at the least | its tables are made for twice the rate ([`README.md`](pad/README.md)) |
| `analog` | oversampling | 2x at the least | its waves are cut for twice the rate ([`README.md`](analog/README.md)) |
| `analog` | microtuning, glides | with an oscillator's Key Track off, as `retro` | the voice asks for it |
| `epiano` | a key struck again while its note still sounds | one note, struck again: every other synth has two | a key has one tine (the user's plan, [`synthcores.md`](../../notes/synthcores.md#the-first-an-electric-piano-after-frodhes)). If the voice was changed in between, it is two |
| `epiano` | the voice's parameters | all but the pitch and the level are heard from the next note on, moved by a route or a knob | a strike works the sound out from them, as the instrument does ([`README.md`](epiano/README.md)) |
| `epiano` | controllers: amplitude | as `sid`, `sampler`, `retro`: a tremolo is a route | the same |
| `epiano` | mono, legato | the tine goes on, bent to the next key | it was struck once |
| `piano` | oversampling | none | should not: nothing in it makes partials that could fold back, so twice the rate would give the same sound at twice the price |
| `piano` | the voice's parameters | as `epiano`: all but the pitch and the level from the next note on | the same |
| `piano` | controllers: amplitude | as `sid`, `sampler`, `retro`: a tremolo is a route | the same |
| `grain` | oversampling | none | should not: a grain played higher than its sound was recorded may fold, but the card's files are mostly played near their own pitch, and twice the rate would halve the grains |
| `grain` | the voice's parameters | those of a grain are read as it begins; the next has the new ones | there are many a second |
| `drums` | oversampling | 2x at the least | its square wave, its drive and its second sine make partials that would fold back |
| `drums` | microtuning | in a kit none, with one drum over the keyboard as every synth | in a kit a key says which drum, not how high: a scale would detune the drums by where they lie |
| `drums` | a key let go | nothing, unless the kit has *Keys End It* | so drums are; the pedals do nothing then either |
| `drums` | envelopes, LFOs and routes for each note | none | each drum has its own envelopes, and eight drums of 23 values make enough menus. The matrix and curves move all that is a number |
| `drums` | controllers: amplitude, EG bias | none | a tremolo of a drum is hardly heard; the decay and the noise of all drums are targets |
| `pad` | `phase` | notes always start anywhere, as the DX7's do by default, with no setting for it | not recorded |
| `retro` | microtuning, glides | with an oscillator's Key Track off it plays middle C whatever the key, in equal temperament. The bend, detune and a note's own pitch still work | the voice asks for it, for a noise in a drum ([`README.md`](retro/README.md)) |
| `retro` | controllers | with Frames above 0 they take effect only so many times a second | a game did it so ([`README.md`](retro/README.md)) |

The most notes of a TG (`MaxVoices`) are 64 for the DX7, `epiano` and the square, 32 for the pad, the sampler, `retro`, `analog` and `piano`, and 16 for the SID, `grain` and `drums`, by what a note costs ([`engines.md`](../../notes/engines.md)).
