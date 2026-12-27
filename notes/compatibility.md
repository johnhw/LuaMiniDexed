# What people have saved stays right

> **Read it** before you change a parameter's name, kind, default, range or choices, what a performance or voice file holds, or the record of the releases. The rules in short are in [`coding.md`](coding.md#settings) (Settings).
> **State:** in force, for the host's settings and effects, the DX7's voices and every synth core that is no `draft`.
> **In short:** what people saved never changes its meaning. A path, kind and default stay for good; a range may only widen; a new meaning is a new name. What a file has that is not understood is said, and kept.
> `draft = true` for what is on trial. The host test `released` refuses the rest, until a line in its record says that it is meant.

## What is really hard to change

| What gets out | Where it is kept | Can we reach it? |
|---|---|---|
| performances, exported voices and TGs | users' cards, PCs, the editor | never |
| parameter names | `midi.cc`, learnt CCs, `mod` routes, game pads, scripts, OSC senders | never |
| what a value and a missing value mean | all of those | never |
| CC, program and bank numbers | keyboards, DAWs' songs | never |
| cores outside this repository | their authors (there are none yet) | by asking |
| the form of a core's description | this repository | yes |

A core and its host are compiled into one kernel, so they are never strangers at run time as a VST and its host are. The interface between them can change, in
the commit that changes the cores too.

**The rule that follows: be strict with descriptions, and lose nothing in files.** A mistake in a description stops the build. What a file has that is not understood is said, and kept.

## The rules

- **A released path never changes, and never changes its meaning.** A new meaning is a new name. What people see is `label`, which may change. A name taken out is never used
  again.
- **A path is never both a value and a group.** (`compressor` was once a switch, then a group: the DX7's reader still pays for it.)
- **Numbers are never stored:** no parameter's number, no choice's place in its list, no fraction of a range. Values are kept in their own units, choices by name.
- **A default is part of the format.** A save leaves out what is at its default, so with another default old files sound different. A sound that is to change is a new parameter, or the same
  one with another `init` (what a *new* voice starts with).
- **A range may widen, not narrow; choices are added, not taken out.** Either is said in the release notes: a CC spreads over the whole range, so its steps move.
- **`draft = true`** marks what is on trial, a row or a whole core. It works and is saved, and nothing is promised. Taking the mark away changes no name.

## What a performance holds of a synth

```lua
return { tg = {
  { channel = 1, volume = 90, synth = "sid",    -- the host's; which synth it plays (not there: the DX7)
    core = { sid = { bank = 1, voice = 3, chip = "8580",         -- the core's
      voice_data = { name = "Bass", cutoff = 900, osc2 = { width = 300 } } } } },
} }
```

**One reserved key, `core`, holds each core's table by its name.** `bank` and `voice` are in it, as only the core knows what the numbers mean. The DX7's stay where lua-1.6 has them,
beside the host's settings, so lua-1.6 reads a new file that uses nothing newer.

- **A save has the voice itself,** not only its bank and number.
- **A voice is one thing:** a name and its values. The host copies, undoes, checkpoints and saves it whole.
- **What is not understood is part of the voice** (a newer parameter, a newer choice, a value past the range). It is said once, goes where the voice goes, and is
  written back until that very value is set. It ends when another voice takes its place. The host's settings do the same ([`design.md`](design.md#settings-and-performances)).
- **A TG whose synth is not in the kernel** plays the first there is, and Problems says whose its sounds are. A save adds to it, and takes nothing away.
- **`synth` is written only where there is a choice.** A TG that names none is the DX7's, unless it has only another core's table: a kernel with that core alone wrote it.
- **No version numbers.** An old form is known by its shape (`compressor = true`). If a number is ever needed, a file without one is the first, and today's program keeps and writes back
  the `v` it does not know.

**Program changes:** a bank has room for 128 voices whatever it holds (the DX7's: 32), so one more voice does not move the banks after it.

## The record: what is refused, and what is only said

[`tools/released.lua`](../tools/released.lua) keeps one record, [`tests/host/released/record.lua`](../tests/host/released/record.lua), written at each release: every path there has been, with its kind, default, range and choices, of
the performance's settings, the effects, the DX7's voice and each core that is no draft; and the names that files use: response curves (with their points), the matrix's LFO shapes and its
sources named for a CC, a game pad's buttons. The host test `released` compares the code with it, for one purpose:
**no released file may lose something or sound different without a word.**

| Refused | Said, for the release notes | Not looked at |
|---|---|---|
| a path gone, or used again for something else | a new parameter | `label`, `doc`, `init`, `move`, the rows' order |
| another kind or default | a wider range, another choice | the settings in `minidexed.lua`: that file is the user's own |
| a narrower range, a choice gone | another default CC, fewer factory voices, or in other places; a choice in another place | what is a `draft` |

**It is a speed bump, not a wall.** To do a refused thing on purpose, change its line in the record (`gone = true`, say): one line, seen in the commit. No one is asked, and nothing else is needed.

**It does not look at** the matrix's other sources and its targets (`eg1`, `tg1.cutoff`): they are made of numbers and of paths, which it has.

**It cannot see** that a new parameter's default leaves the old sound as it was, or that the same values play the same. That is for ears.

## What it costs the work

Tried on the seven releases from lua-1.0 on: of 98 changes to what files hold, 88 were new parameters and met nothing, 9 were wider ranges and would be said, and **one would have been
refused**: `compressor`, a switch made a group. It was right: old files needed code of their own, which is still there. An earlier, stricter plan would have refused some 20 more, all made on purpose, so
that was cut (the settings recorded too, a CC's span fixed for ever, new choices only at the end).

| To do this | It takes |
|---|---|
| try anything between releases | nothing: the record knows only what was released |
| add a parameter | a row, and a line of C++ |
| ship one before being sure of it | `draft = true`; take the mark away when it is good |
| change a menu, a label, a factory voice, a new voice's start | edit it |
| change what a released default means | a new parameter, or one line in the record |
| change the interface of the cores | the same commit changes the cores. The host tests say which |
| make a release | the tool runs in the checklist ([`releasing.md`](releasing.md)), and lists what is new |

**When each check runs:** mistakes in a description, at every build (milliseconds). The record, only in the host tests and at a release: an experiment on a branch builds and runs whatever it breaks.

**What freezes, and when:** files and names, at the first release they are in without `draft`. The form of a description, not before a core outside this repository uses it.

## What other formats teach

| Format | What happened | What we do |
|---|---|---|
| **LADSPA** | ports are known by number; numeric IDs came from a central list; a default was added later, as a hint with a few fixed choices (440, 100, low, middle) | names, never numbers; the default is there from the start, as a value |
| **VST2 to VST3** | VST2 had parameters by index. A VST3 must use the old indexes as its IDs to keep automation; Steinberg added `IRemapParamID` in 3.7.11 for those who had not | a path never changes; what people read (`label`) may |
| **VST3** | values travel as 0 to 1, so "a fourth choice" makes stored automation wrong (their own documentation says so) | values are kept in their own units, choices by name |
| **VST3** | "no automated parameter must influence another" | one that sets others is `move = "no"` |
| **Audio Units, VCV Rack** | order was identity: adding or removing in the middle moved everything after it. Rack's authors are told only to append | order means nothing. Numbers are made by each build and are never stored |
| **LV2** | "no major version": what breaks compatibility is a new plugin, by a new URI | a name never changes its meaning. A new meaning is a new name |
| **LV2** | its author on what went wrong: "extension spam", and no strict test suite ("most of them are just broken"); on what went right: data that can be read without running code, and shared code between host and plugin | no extension mechanism; one strict checker, in the build; the description is data; the loader is shared |
| **LV2** | "static data": no good way to describe what changes as it runs | a list may be made as it runs (a string's `list`); what depends on another value is code |
| **CLAP** | value and modulation are two things, on one parameter | `move = "audio"`: the parameter's own name moves it, and what is set is kept apart |
| **CLAP** | "avoid shrinking parameter ranges"; store plain values and modulation in plain units | a range may only widen |
| **CLAP** | drafts had "draft" in their names, so becoming stable broke them | `draft = true`: a mark beside the name, not in it |
| **CLAP** | saving is the plugin's job; hosts must not guess at it | saving is the loader's, one way for every core; a core has code only for an old form |
| **Surge** | 31 revisions of its patch format, each with a line saying what changed. Several are "same parameters, different sound" | most of those are not needed with names in place of numbers. The old sound is the `default` of a new parameter, the new one its `init` |
| **Protocol Buffers** | "never add a required field"; reserve the names of deleted ones; never change a type | the same: optional; a record of every name there has been; no change of kind |
| **SFZ** | players ignore opcodes they do not know, each its own set: the same file sounds different, silently | what is not understood is said, once, and kept |
| **RFC 9413** | tolerating mistakes makes them permanent; two stable states: everyone strict, or everyone lax | strict from the first day, as it cannot be made strict later |
| **RFC 9170** | a way to change that is never used does not work when it is needed | files newer than the program are in the tests from the start |

**What our own first plan had wrong,** found by a reader who tried it:

| It had | What went wrong |
|---|---|
| one default for a whole group | the DX7 could not be described, and a fourth oscillator sounded in every old voice. So `each` |
| renames in the description (`was = `) | edits were lost when a file went between two versions |
| migration by a version's number | a newer file edited on an older core was migrated twice |
| a record that forgets what was taken out | the name could be used again a release later |
| what was not understood kept beside the TG | it passed from one voice into the next |
| the cores' tables beside the host's settings | their names could still clash with it. So the key `core`, and `sid.chip` |

### Sources

CLAP: `params.h`, `state.h`, `remote-controls.h`, `conventions/extension-id.md`, `ChangeLog.md` (github.com/free-audio/clap).
LADSPA: `ladspa.h`. LV2: the specification of `minorVersion` (lv2plug.in/ns/lv2core); D. Robillard, "LV2: The Good, Bad, and Ugly"
(drobilla.net, 2019). VST3: "Parameters and Automation", "IRemapParamID", "Compatibility with VST 2.x" (steinbergmedia.github.io/vst3_dev_portal).
Surge: `SurgeStorage.h`, the revision list. VCV Rack: "Plugin Manifest", "Versioning" (vcvrack.com/manual), and its developers' forum for the order of
parameters. Protocol Buffers: "Best Practices" (protobuf.dev). RFC 9413 and RFC 9170. Audio Units' order: JUCE's
documentation and forum, whose reports on Logic disagree. SFZ: forum reports, as it has no binding specification.
