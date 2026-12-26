# A synth core described by data

The aim: a core is **one Lua file that says what it is and what it can do**, with its own private Lua
and C++ behind it, and a core or the host can be upgraded without the other.

**Who does what:** a developer writes a core, and chooses the one a kernel has when it is built. A user does not make or load cores. They configure the
one they have, in `minidexed.lua`, and it must go on playing whatever they write there.

This is the fifth version of the plan: after a study of other plugin formats, a review by a fresh reader, a cut of what would only be in the way (section 7), and a
comparison with the project's own goals (section 11). **Steps 1 to 7 of the order of work are built** (section 10): the
description, its check and its files, its menus, five cores with it (`square`, `sid`, `sampler`, `pad` and the DX7's, `dexed`), and the synth asked over MIDI, with a page of the
patch editor made of what it answers. What each step showed is in section 10 too. Step 8, the merge into `main`, was on 25 December 2026.

**This is why it is so. What a core has to do now is in [`src/cores/README.md`](../src/cores/README.md):** where the two differ, that is right, and section 10 says what was built in
another way than planned. The kind `data`, `pack` and `settings` in section 4 are not built. The review of the `divorce` branch that led here is at the end.

## 1. What is really hard to change

A core and its host are compiled into one kernel. They are never strangers at run time, as a VST and
its host are, and a core in this repository can be edited in the commit that changes the interface.
So the file `core.lua` is **not** what cannot be changed. This is:

| What gets out | Where it is kept | Can we reach it? |
|---|---|---|
| performances, exported voices and TGs | users' cards, PCs, the editor | never |
| parameter names | `midi.cc`, learnt CCs, `mod` routes, game pads, scripts, OSC senders | never |
| what a value and a missing value mean | all of those | never |
| CC, program and bank numbers | keyboards, DAWs' songs | never |
| cores outside this repository | their authors | by asking |
| `core.lua`'s own form | this repository | yes |

**The rule that follows: be strict with descriptions, and lose nothing in files.** The first version
of this plan had it the wrong way round: it ignored fields it did not know, and dropped values it did not know.

## 2. What other formats teach

| Format | What happened | What we do |
|---|---|---|
| **LADSPA** | ports are known by number; numeric IDs came from a central list; a default was added later, as a hint with a few fixed choices (440, 100, low, middle) | names, never numbers; the default is there from the start, as a value |
| **VST2 to VST3** | VST2 had parameters by index. A VST3 must use the old indexes as its IDs to keep automation; Steinberg added `IRemapParamID` in 3.7.11 for those who had not | a path never changes; what people read (`label`) may |
| **VST3** | values travel as 0 to 1, so "a fourth choice" makes stored automation wrong (their own documentation says so) | values are kept in their own units, choices by name. Never as a fraction, never as a place in a list |
| **VST3** | "no automated parameter must influence another" | one that sets others is `move = "no"` |
| **Audio Units, VCV Rack** | order was identity: adding or removing in the middle moved everything after it. Rack's authors are told only to append | order means nothing. Numbers are made by each build and are never stored |
| **LV2** | "no major version": what breaks compatibility is a new plugin, by a new URI | a name never changes its meaning. A new meaning is a new name |
| **LV2** | its author on what went wrong: "extension spam", and no strict test suite ("most of them are just broken"); on what went right: data that can be read without running code, and shared code between host and plugin | no extension mechanism; one strict checker, in the build; description is data; the loader is shared |
| **LV2** | "static data": no good way to describe what changes as it runs | a list may be made as it runs (`choices = "samples"`); what depends on another value is code |
| **CLAP** | value and modulation are two things, on one parameter | `move = "audio"`: the parameter's own name moves it, and what is set is kept apart |
| **CLAP** | the same: "avoid shrinking parameter ranges"; store plain values and modulation in plain units | a range may only widen |
| **CLAP** | drafts had "draft" in their names, so becoming stable broke them | `draft = true`: a mark beside the name, not in it |
| **CLAP** | saving is the plugin's job; hosts must not guess at it | saving is the loader's, one way for every core; a core has code only for an old form |
| **Surge** | 31 revisions of its patch format, each with a line saying what changed. Several are "same parameters, different sound" | most of those are not needed with names in place of numbers. The old sound is the `default` of a new parameter, the new one its `init` |
| **Protocol Buffers** | "never add a required field"; reserve the names of deleted ones; never change a type | the same: optional; a record of every name there has been; no change of kind |
| **SFZ** | players ignore opcodes they do not know, each its own set: the same file sounds different, silently | what is not understood is said, once, and kept |
| **RFC 9413** | tolerating mistakes makes them permanent; two stable states: everyone strict, or everyone lax | strict from the first day, as it cannot be made strict later |
| **RFC 9170** | a way to change that is never used does not work when it is needed | files newer than the program are in the tests from the start |

## 3. Our own files have three of these faults now

Tried on [`perffile.lua`](../src/lua/perffile.lua); lua-1.6 has the first three as well:

1. **A changed default changes old performances.** A save leaves out what is at its default. `volume = 100`
   saved, then the default changed to 90: it is read as 90. Every default is part of the file format.
2. **What is not known is lost at the next save:** a newer setting, or a newer choice (`filter.mode = "comb"`).
3. **A value past the range is clamped, and saved so.**
4. **Another core's work is destroyed.** `square` turns a DX7 voice into a square one with the same name, and `bank = 3,
   voice = 20` into 1 and 5: those are the host's settings, but their numbers are the core's.

**A bug in lua-1.6 now:** a voice whose operator has a script's wave (`wave = "my_wave"`), loaded while that script is not, is saved without the wave, and no warning is given. An LFO wave it does not know
loses the whole voice. A learnt CC whose target is not known is dropped at the next save too. `mod` routes are kept: that is right.

## 4. The interface

```lua
return {
  name = "sid",                 -- for ever: files have it
  label = "Quad SID",
  name_size = 16,               -- (the most notes are in the C++: MaxVoices)
  uses = { "pitch_bend", "mono", "portamento", "tuning", "sustain" },   -- the host's controls it obeys
  controllers = { pitch = "Vibrato", eg_bias = "Cutoff" },      -- what the wheel, foot, breath and pressure may move

  voice = {                     -- what a voice is
    { "cutoff", "number", 1024, min = 0, max = 2047, move = "audio" },
    { "filter", "choice", "lowpass", choices = { "lowpass", "bandpass", "highpass" } },
    { group = "osc", count = 3, label = "Osc",          -- osc1.width ... osc3.width
      { "width", "number", 2048, min = 0, max = 4095, move = "audio" },
      { "level", "number", 15, min = 0, max = 15, each = { 15, 0, 0 } } },
    { "steps", "data", {}, size = 1024 },               -- its own: the host only keeps it
  },
  tg = { { "chip", "choice", "6581", choices = { "6581", "8580" } } },  -- a TG's, whatever its voice
  live = {},                    -- moved, never saved (the DX7's opN.gain and opN.amount)
  settings = { { "clock", "choice", "pal", choices = { "pal", "ntsc" } } },     -- in minidexed.lua: sid.clock
  cc = { [74] = "voice.cutoff" },
  banks = { { name = "Factory", voices = { { name = "Lead", osc1 = { width = 1000 } } } } },
  code = "steps",               -- a private module, for what is not data (built: strings, not yet data)
}
```

**A row** is the one the settings and performances have: `{ path, kind, default, ... }`.

| Field | What |
|---|---|
| kind | `number` (whole), `real`, `bool`, `choice`, `string` (the name of something: `list` says what it may be), `data` (plain values the host keeps and does not read; to come) |
| `default` | what a file that does not say means. **Never changes** |
| `each` | in a group: a default for each of it. The DX7 needs it (a new voice has OP1 at 99 and the others at 0), and so does a group that grows |
| `init` | what a new voice starts with, if not the default. May change |
| `min`, `max` | may widen, not narrow |
| `choices` | saved by name: more may be added, anywhere; none taken out. A list made as it runs is a string's `list`, by `code` |
| `move` | `"audio"`: moved at audio rate, by a curve or a route; `"step"` (the default for a number); `"no"`: only a person or a file sets it. In place of the exceptions the host has by name now (`mono`, `polyphony`, `op1.wave`) |
| `draft` | `true`: on trial. It works and is saved, but nothing is promised (section 7). A whole core may be one |
| `size` | the longest `string`, the largest `data` |
| `unit`, `step`, `log`, `label`, `doc` | how it is shown and stepped |

**A group is a menu of its own** in the voice editor. With a `count` it is several alike: Osc 1 to Osc 3, each parameter shown once for all of them, press and turn going from one to the
next. Without one it has no number: `{ group = "filter", ... }` holds `filter.cutoff`.

**Once released, a path never changes, and never changes its meaning.** What people see is `label`, which may. Paths are small letters, with dots for groups. One is never both a
value and a group (`compressor` was once a switch, then a group: `read_tg` still pays for it). `name`, `v`, `core`, `bank`,
`voice` and `voice_data` are reserved.

**Everywhere outside the core** a voice's parameter is `voice.PATH` and the TG's and live ones are `sid.PATH`, so nothing the host gains later can clash.
The DX7's names of lua-1.6 stay bare (`cutoff`, `op3.level`): that list is closed.

**A field that is not in the interface fails the build's check**, with its name. A misspelling cannot pass for an
optional field, and a core that needs a newer host finds out at once: no list of needs, no version test.

**No code is generated.** The C++ has only the parameters' names, and keeps each value to what is safe for it. Their ranges, defaults and all the rest are in `core.lua` alone, and the two are matched by
name as the kernel starts (as `md_tg_param_info` is now). A test finds a name that only one of them has.

**`controllers`** names which of the three switches that lua-1.6's files have for each controller the core obeys (`pitch`, `amplitude`, `eg_bias`), and what the menus call it.
(The first plan had a list of the core's own names: the files' would have had to change.)

**`tg`** settings have plain names, with no dots: they are `sid.chip` outside the core. The C++ has them among the voice's names.

**`uses` lists what works.** A control the host gains later is not in an old core's list, so its menu
is not shown for that core, in place of a menu that does nothing.

**`code`** names a private module: a table of the parts that are not data, each optional. It may `require` the host's modules, as any script may: it is in the
same commit as they are, and the tests find what breaks. This is what the plan had. **What was built** is in [`src/cores/README.md`](../src/cores/README.md),
and what became of each part here is in section 10, "What the DX7 showed".

| Part | For |
|---|---|
| `lists` | what a string may be (soundfonts, waves), made as it runs; and how what it names is got ready, if that takes long (below) |
| `pack` | a `data` value as bytes for the C++ |
| `looks` | how a value shows, and its range and label, when they depend on another (fine frequency; a wave's P1 and P2): in the form the host's own menus have |
| `affects` | what else a parameter sets, for undo (`op1.wave` sets P1 and P2; the TX81Z's frequencies set the DX7's) |
| `read`, `write` | a voice in a form of its own (the DX7's `rates = { ... }`): `read` gives back what it did not understand, `write` takes it |
| `banks`, `sysex` | files on the card, and dumps, in its own format |
| `start`, `changed`, `release` | the start, a setting changed (`sound.compressor`), a script gone (its waves and curves) |
| `api` | functions for scripts (`synth.set_wave`). The names lua-1.6 has, modules too (`require "voices"`), stay |

**What takes long is prepared first.** A voice loads in one step under the lock, which is right for numbers and wrong for a sampler's files. So a voice only names what it needs
(`sample = "grand.sfz"`), and it comes to a TG in two parts:

1. **What it names is got ready** ([`lua/prepare.lua`](../src/lua/prepare.lua)), in the main loop and in steps, as a performance loads: the files read into memory, and what is made of them. No lock, nothing in the audio path, and the notes go on.
2. **The voice** as any other, once it is ready: `LoadVoiceParams`. In place of the text it has a number that the core gave the file, so the engine gets the file and the numbers together.

What the TG had stays until no note plays it, and is freed in the main loop; TGs with the same file share it. Its memory is not the heap's ([`memory.md`](memory.md)). A file that is not there, or no memory for it: the name is kept, and said, as a script's wave
is now. The DX7's wave tables work so already (`BuildWaveTable` refuses a slot that is playing). Whole samples in memory come first; reading them as they play is another matter, not planned.

**What a user configures**, in a section of `minidexed.lua` as everything else is, with no code:

```lua
synth = {
  clock = "ntsc",                               -- the core's own settings
  params = {                                    -- its parameters, their way
    ["osc.width"] = { label = "Duty", max = 3000 },
    cutoff = { init = 1500, step = 50 },
    resonance = { hide = true },
  },
}
```

| Field | What it changes |
|---|---|
| `label`, `step`, `hide` | what the menus show, and how they step |
| `init` | what a new voice starts with |
| `min`, `max` | how far knobs, menus and CCs reach. **Not what a voice may hold:** one past it plays and is saved as it is |

They cannot change `default` or `kind`, so nothing here can harm a file. Each value is checked by itself: one that is wrong is left out and shown in Problems, and the rest apply.
They are read as the kernel starts, before the menus are made.
What is there already goes on as it is, for every core: `midi.cc` for the CCs, the matrix, response curves, menus in `startup.lua`, and scripts, which reach every
parameter by its name.

**Scripts with parameters of their own** (`my.bright`, saved with the voice, in the menus, learnt as the others) were tried and work, as a file keeps what it does not know. They are left for later: nothing in the format has to change for them.

## 5. Files

```lua
return { tg = {
  { channel = 1, volume = 90,                   -- the host's
    core = { sid = { bank = 1, voice = 3, chip = "8580",         -- the core's
      voice_data = { name = "Bass", cutoff = 900, osc2 = { width = 300 } } } } },
} }
```

**One reserved key, `core`, holds each core's table by its name.** Another core's is known for what it is, kept, and written back. `bank` and
`voice` are in it, as only the core knows what the numbers mean.

**A voice is one thing**, wherever it is: a name and its values, and `core = "sid"` too when it is alone (an export, a user's bank: a list of them).
The host copies, undoes, checkpoints and saves it whole.

- **What is not understood is part of the voice** (a newer parameter, a newer choice, a value past the range). It is said once, goes where the voice goes, and is
  written back until that very value is set. It ends when another voice takes its place.
- **A file that has no table for this core** is another core's: its TGs play the first voice, the menus say whose it is, and
  its routes to a core's parameters are not used. A save adds to it, and takes nothing away.
- **A save has the voice itself**, not only its bank and number.

**The DX7's stay where they are**, beside the host's settings, for the names lua-1.6 has. Every file there is stays right, and lua-1.6 reads a new one that uses nothing newer.
A new TG setting of the DX7's goes in `core = { dexed = { ... } }`.

**No version numbers.** A sound that changed is a parameter whose `default` is the old way and whose `init` is
the new. An old form can be known by its shape (`compressor = true`). If a number is ever needed, a file without one is the first, and today's program keeps and writes back the `v` it does not know: that is
tried. So it costs nothing to leave out until then.

**Program changes:** a bank has room for 128 voices whatever it holds (the DX7's: 32), so one more voice does not move the banks after it.

### Asked over MIDI

**Built** ([`src/lua/remote.lua`](../src/lua/remote.lua); what the messages are is at its top, and their form is [`scripts.lua`](../src/lua/scripts.lua)'s). With a link both ways, the editor (or any program) asks the synth what it has, in place of carrying a list of its own. As the parameters are data, **one set of messages works
for every core**, and a core has nothing to write for it. They are MiniDexed's own SysEx (`F0 7D 4D 44`, `scripts.lua`), beside those there are:

| Message | What it does |
|---|---|
| Identity Request (`F0 7E 7F 06 01 F7`, any MIDI device's) | the standard answer: maker 7D, family "MD", the version. How an editor finds the port. 7D is anyone's non-commercial ID, so what comes next is the proof |
| **list:** `GET`, `what` = 1 | the core's name and its description as JSON, with the user's `synth.params` applied, read in pieces with `READ`, as the performance is now (`what` = 0). Its hash says whether a copy the editor has kept is still right. lua-1.6 answers this `what` with `bad_message`: so an old kernel is known, and the editor uses its own list |
| **get:** a TG and a path | the value |
| **set:** a TG, a path, a value | what the menu does: the same check, the same undo, and the answer is the value it has now |
| **watch:** a TG and paths, or all | each change, as it is made at the Pi, by a CC or by a script |

- **Names and plain values, as JSON text**, as in the files. No numbers for parameters, not even for a session: a message of 40 bytes takes 13 ms on a 5-pin cable, and a knob turned
  fast has CCs. If that is found too slow, numbers tied to the list's hash can be added.
- **Each request has a number of its own**, which its answer repeats: SysEx has nothing to pair them by. The one who asks waits, and asks again: every request can be sent twice with no harm.
- **What is not known is answered** (no such path, no such choice, not from this port), never passed over in silence.
- **A watch cannot flood or be left behind:** only the last value of each parameter, at a limited rate; it ends unless it is renewed, and at a reset. A change is not sent back to the one who
  set it, and our own answers that come back are ignored, as now: two synths joined in a ring must not talk for ever.
- **The value is the one that is saved**, not where the matrix has moved it at this moment.
- Notes come first: the answers are made in the main loop, in pieces. The settings that allow scripts over MIDI (`lua.script_sysex`, `lua.script_sysex_network`) hold for these too; the Identity Request is always answered.

The host's TG settings and effects are listed and asked for in the same way: they have rows of the same form. The DX7's own requests (a voice dump) stay as they are. **MIDI-CI Property Exchange** (part of MIDI 2.0) does the same job in a
standard way, with JSON inside SysEx. Few devices have it yet; if that changes, it can be put over the same list, get, set and watch.

## 6. The record: what is refused, and what is only said

**Built** ([`tools/released.lua`](../tools/released.lua)). One record, [`tests/host/released/record.lua`](../tests/host/released/record.lua), which the tool writes at a release: of every core that is no draft, every path there has been, with its kind, default, range and choices. `core.lua` is compared with it, for one purpose:
**no released file may lose something or sound different without a word.** All else is said, not refused.

| Refused | Said, for the release notes | Not looked at |
|---|---|---|
| a path gone, or used again for something else | a new parameter | `label`, `doc`, `init`, `move`, the rows' order |
| another kind or default | a wider range, another choice: a CC's steps move | the settings in `minidexed.lua`: that file is the user's own |
| a narrower range, a choice gone | another default CC, fewer factory voices, or in other places; a choice in another place | what is a `draft`, and any core not yet released |

**It is a speed bump, not a wall.** To do a refused thing on purpose, change its line in the record (`gone = true`, say): one line, seen in the commit. No one is asked, and nothing else is needed.

**It cannot see** that a new parameter's default leaves the old sound as it was, or that the same values play the same. The tool keeps a performance of each release beside the record, and a test reads it to the same values; how it
sounds is for ears.

**The host's own performance settings and effects need the same record** (`perffile.tg_schema`, [`fxparams.lua`](../src/lua/fxparams.lua)): they have the same problem today, and it is worth doing on `main` whatever becomes of this.

## 7. That it does not slow the work

The rules were tried on what was really done: the seven releases since lua-1.0, in eleven days (the TG settings, the effects, and the names of the voice's parameters).

| | |
|---|---|
| new parameters | 88: nothing in the way |
| said | 9: the effects' ranges made wider in lua-1.3 |
| refused | **1**: `compressor`, a switch made a group in lua-1.4. It was right: old files needed code of their own, which is still there |

The third version of this plan would have refused 9 more there, and about 10 changes of the settings, all made on purpose (the splash off by default, sample rates too low to work). So these were **cut**: a record of
the settings, a CC's span fixed for ever, new choices only at the end, default CCs that may not change, `api`, `revision`, `migrate`, and private code kept from the host's modules.

| To do this | It takes |
|---|---|
| try anything between releases | nothing: the record knows only what was released |
| add a parameter | a row and a line of C++. (The overdrive, on `main`, is written in 8 places in 7 files) |
| ship one before being sure of it | `draft = true`; take the mark away when it is good. Its name does not change |
| change a menu, a label, a factory voice, a new voice's start | edit it |
| change what a released default means | a new parameter, or one line in the record |
| change the interface itself | the same commit changes the cores. The host tests say which |
| make a release | the tool runs in the checklist, and writes the list of what is new |

**When each check runs:** mistakes in a description, at every build (it takes milliseconds, and finds a misspelling before the Pi does). The record, only in the host tests and at a release: an experiment on a branch builds and runs whatever it breaks.

**What freezes, and when:** files and names, at the first release a core is in without `draft`. The form of `core.lua`, not before a core outside this repository uses it.

**Left for later, as each can be added without breaking anything:** version numbers, roles ("this is the brightness", for a knob that works with any core), when a parameter is shown, menus in another order,
MIDI-CI, the most TGs a core can serve and a core whose sound does not come through `Render` (real SID chips), modulation of one note's parameter (MPE).
**Stereo TGs are built**: `static const unsigned Channels = 2` in a core's class (1, if it says nothing), so a mono core pays nothing, and no file or description knows of it. The TG's pan is a balance then.
**Left out for good:** renaming what is released, two cores in one kernel, C++ loaded from the card, a language for layouts, extensions by third parties.

## 8. The C++ side

The class has a base with a default for every optional member, so a new call of the host's does not stop an old core from building.

| Member | Why |
|---|---|
| `VoiceParamName[]` | the parameters' names, in the C++'s own order. The only thing written in both languages |
| `LoadVoiceParams (const float *)` | **a whole voice at once**, under the lock. The first trial set one after another: a note could be rendered with half of each voice. (Its packed data: to come) |
| `SetVoiceParam (n, float)` | one, as it is edited. `float`, not `int`: a real has to fit. A choice is its place in the list of this moment |
| `MoveVoiceParam (n, float)` | from the audio loop: **the value it sounds at for now**, in its own units; no number: back at what is set. The two are kept apart: what is saved is never the moved one |
| `OnVoiceParam (n, float)` | the one of these that a core writes: the value it sounds at now. The others are the base class's ([`audio/tgbase.h`](../src/audio/tgbase.h)) |

(The plan had the move as an offset, as CLAP has it. The host's matrix and curves send a value, in the target's own range, for the TG's settings and the effects: an
offset would have given `voice.width` two ranges, or two names.)

There is no call to read a voice back: Lua keeps each TG's, whole, and tells the engine. Each member says which core calls it, and whether the lock is held (as CLAP does for its threads).

**When something fails, it plays on.** The rule of the whole project, for a core:

| What fails | What happens |
|---|---|
| a value in `synth.params` or the core's settings | that one is left out, and said |
| a `core.lua` a developer put on the card is wrong, or means something else than the kernel's (it is from before a parameter came, say) | the kernel's own is used, and it is said |
| `looks` | the menus' own fault handling: that screen fails, nothing else |
| `affects` | undo puts the whole voice back |
| `lists` | the names in the voices are kept, and saved. What a name stands for cannot be had: the class gets 0 for it, and plays what it always has (the sampler: the font in the kernel) |
| `read` | the voice is kept as the file has it, and saved so; the TG plays the bank's first |
| `write` | the voice is saved in the plain form (its values by path), which every core can read |
| `pack` | the data before it stays |
| `banks`, `sysex` | the built-in bank; the message is passed over. Notes go on |
| a value that is no number, or far out of range, in the C++ | kept to what is safe: a core never uses one as an index as it came. The `core` test sends them |
| the sound is no number, or takes too long | as now: that TG from silence (`ClearSound`); fewer notes (`cpuguard`) |

All of it runs through `fault.call`, as the host's own does.

## 9. What was tried

In `~/build/core-proto`. **First trial:** the square core as 25 lines of data with a loader, in QEMU: the 8 checks of [`run-core.sh`](../tests/run-core.sh)
pass with no change to the host. **On the PC** (`spec4/`): the rules above as a checker, a record and a file layer (310 lines),
with 48 checks:

- Five unlike cores as data: the square, a quad SID (32 voice parameters), a sampler (files, seconds and hertz), a drum machine (a key is
  an instrument: 129), an organ (every note shares one voice).
- **The DX7, from its own field tables with INIT VOICE's defaults: 214 voice parameters, 14 of the TG, 12 live.** Not in its own form in a file: that is `read` and `write`.
- Mistakes refused; what the record refuses, says and lets by; files newer, older and another core's, read, edited and written.
- The seven releases, replayed (section 7).

**In a kernel** (`src/cores/proto`, `tests/run-coredata.sh`, in QEMU): the square's sound with its description read as it starts, and only names in the C++. All 8 checks of [`run-core.sh`](../tests/run-core.sh), and 23 of its own:

- `synth.params`: a label, a limit, a hidden one; three wrong values, each said, the rest applied; a voice past the user's limit played and saved as it was.
- A changed description on the card, without a build; three broken ones, each time the kernel's own played.
- `look` that fails; a voice of a newer core played, and saved whole.
- A script's own parameter: saved, copied, kept when the script goes, there again when it comes back.
- A test of mine was wrong in a useful way: it lowered a range below what a factory voice has, and was refused. From that comes the rule that a user's `max` is not the voice's.

To check a description as large as the DX7's (214 parameters) and spread it out takes 0.4 ms on the PC, with LuaJIT's compiler off; not measured on a Pi.

**A review by a fresh reader** of the second version found 15 things. The serious ones were reproduced, and changed the plan:

| Found | Changed |
|---|---|
| one default for a whole group: the DX7 could not be described, and a fourth oscillator sounded in every old voice | `each` |
| renames (`was`) lost edits when a file went between two versions | what is released is not renamed |
| a newer file edited on an older core was migrated twice | no migration by number |
| a name taken out could be used again a release later | the record is never shortened |
| widening a range, a choice in the middle, or one more factory voice changed what CCs and program changes did | said, for the release notes; 128 a bank |
| what was not understood could pass from one voice into the next | it is part of the voice |
| core tables beside the host's settings could still clash | the key `core`, and `sid.chip` |
| a voice on its own had no form; `data` could not reach the C++ with the values; `code` lacked parts the DX7 has now | a voice's form, `LoadVoice`, the table of parts |

**Built since** ([`tests/host/corespec`](../tests/host/corespec/); [`tests/core-square.sh`](../tests/core-square.sh), in a kernel): all of the above but a script's own parameters, and the DX7's files on another core.

**A second review, of the branch** (25 December 2026) found that a core had to have exactly 64 notes a TG to build, and that the test of every core played eight: `MaxVoices` is now the core's
to choose, and the test plays what it has. The square is tested with 3 notes and with 1. From it too: `prepare`, and what stereo would take.

**Not tried:** `data` for the C++.

## 10. The order of work

1. **Done, in `main`:** nothing lost at a save (section 3; the editor still loses it), and the record for the performance's settings, the effects and the DX7's voice ([`tools/released.lua`](../tools/released.lua)).
2. **Done:** the loader, the checker and the file layer ([`synthcore.lua`](../src/lua/synthcore.lua), [`corespec.lua`](../src/lua/corespec.lua), [`tools/corecheck.lua`](../tools/corecheck.lua)), with `square` as data, names only in its C++, the base class, and `synth.params`.
   What nothing uses yet is refused by the checker as planned, until its step: now `settings`, the kind `data`, `log`. A core's
   record comes with the first core that is not a draft.
3. **Done: groups in the host's menus**, by what an item edits, not by the text shown, and only the controls that a core `uses`. The host knows no operators now: they are a
   part of the voice, as any group is ([`targets.lua`](../src/lua/targets.lua): `part`, `key`). The mod wheel's, foot's, breath's and pressure's menus wait for `controllers`.
4. **Done: a SID core, with reSID** ([`src/cores/sid`](../src/cores/sid/), [`engines.md`](engines.md)). `chip`, 6581 or 8580, is the first TG setting of a core (`tg`), and `controllers` is there.
5. **Done: a sampler, with TinySoundFont** ([`src/cores/sampler`](../src/cores/sampler/), [`engines.md`](engines.md), [`memory.md`](memory.md)): `code`, strings, voice banks from the card, what takes long got ready first, and stereo TGs.
6. **Done: the DX7** as `core.lua` and `code` ([`src/cores/dexed`](../src/cores/dexed/)). The old form is gone: there is one kind of core.
7. **Done: asked over MIDI** (section 5: [`remote.lua`](../src/lua/remote.lua), [`tools/lua-sysex.py`](../tools/lua-sysex.py)), and **the editor's live page** ([`patch_editor/site/live.html`](../patch_editor/site/live.html)), made of the description from the Pi.
8. **Done: the merge** into `main` (25 December 2026). `square`, `sid` and `sampler` came as drafts. Nothing of the new file form is in a release yet: until then all of it may change.

The SID and the sampler come before the DX7 (the user, 25 December 2026): engines as unlike each other as these show what the form lacks, while it is cheap to change, and before any of it is in `main`.

**What each core showed**, for the next, and for the DX7:

| Core | It showed | So |
|---|---|---|
| `square` | the least is small, but its notes, pedals and glides were 200 lines of its own | |
| `sid` | a second core would have copied them | [`audio/tgnotes.h`](../src/audio/tgnotes.h), which the DX7 does not need |
| | a TG has settings that are not its voice's (the chip) | `tg` |
| | the four controllers are the host's, what they move is not | `controllers` |
| | a `real` is a float in the C++ | it is not read back from there: the voice is Lua's |
| `sampler` | a file's name is three things: the text (files), its place in a list (menus, CCs), a number for the engine | a `string` has a `list`, and only the core gives the number |
| | what takes long belongs to **what is named**, not to the voice or the TG: ten TGs may name one font, and a knob goes past twenty | [`prepare.lua`](../src/lua/prepare.lua): one for each name, shared, the last one wanted read, given back when neither a TG nor a note has it |
| | while it is read a TG has two voices: the one it is to have, which is shown, edited and saved, and the one it plays | the host sends the whole voice when it is ready; edits until then need nothing |
| | a bank's numbers can mean something (General MIDI) | a bank may have gaps, and a program that is not there is the nearest below |
| | a voice group with a file in it is one thing | Randomize takes it whole |
| | notes of several sounding voices, and one that ends another's (a hi-hat) | nothing: [`tgnotes.h`](../src/audio/tgnotes.h) did not have to know |
| | the time of one step is the main loop's, so the notes' | small steps (16 KB), and the way to a place in a large file is a walk too |
| `pad` | what takes long is made of several parameters, not read from one file | a string's `key`, and `made` rows, which only it has |

**What the DX7 showed.** Its 214 parameters went into the form as they are, and the menus made of it are lua-1.6's to the letter: the suites that
compare every screen, menu and engine call (`menu`, `midi`, `parse`, `ui`) are unchanged, and so are both schemas. What the form lacked was not in the parameters:

| It showed | So |
|---|---|
| its voice is bytes, in files, SysEx, banks and in what scripts call; 214 values in a table beside them would be a second truth | `store`: what a voice is, the core may say. The host copies it, asks and sets by path, and never looks inside |
| the engine kept the voice, and Lua asked for it | Lua's is the voice here too. No lock to read one, and a copy is a copy |
| the plan's `read` and `write` were not enough: the voice is three settings of a TG, beside the host's | `file`, with those rows |
| `affects` is one word: the group | a row's field, not code. Three settings that the old code took for such are not |
| `pack` and `data`: nothing needed them, as `store` sends the bytes | not built |
| `release` and `changed`: hooks and `config.on_change` do it | not built |
| its settings (`engine.type` ...) are in every card's `minidexed.lua` | left with the host: taken out, another core's kernel would call them wrong. `settings` waits for a core with new ones |
| waves come and go with scripts | the list's names are asked for each time, not kept |
| its names have no `voice.` before them, its TG settings no table of their own | `bare`, for it alone |
| the amount and gain of an operator are moved, and nobody's setting | `live` |
| a choice may be a number (`eg_shift = 48`), or moved in steps by a route | both work |
| its banks are 16384 numbers with files read as they are asked for | `banks` may be functions |
| the TG menu's Filter and Compressor, and formats that need two values | `menus`, code: a language for layouts is still left out |

`store`, `file` and banks as functions are for a core that has a past. The other three do without, and a new one should.

**One thing changed for a user:** a CC learnt for an operator's wave now goes evenly through the waves there are. It went through their numbers, of which some are
no wave. (`set:op1.wave=17` means the 18th in the list now, not wave 17: a name, `set:op1.wave=odds`, means what it did.) And the DX7 has `synth.params`.

**On a Pi 4** (25 December 2026, against `main`'s build), a call: a parameter set 2 us (1.4 before), read 0.7 (0.5), a voice of a bank 7.5 (3.4), `voice_update` with 4 bytes
changed 5 (1.5), a performance's text 23 ms (23). Lua's memory (its JIT code aside) 3.5 MB (3.2). From power to the start-up performance ready 0.89 s (0.86). Memory and boot are all of this branch's, not the DX7's part alone.
The engine's C++ was not touched. The test `dx7store` does 1500 random things to a voice and compares Lua's with the engine's after each.

**Not done for the DX7:** its harmonic tables got ready as a font is; INIT VOICE in its voice menu, as the other
cores have ([`dx7menus.lua`](../src/cores/dexed/lua/dx7menus.lua) takes it out, so that the menu is lua-1.6's).

**What the requests over MIDI showed.** All four cores are listed, read, set and watched with no word about it in any of them (the test `remote`, the same for each).

| It showed | So |
|---|---|
| get, set and watch are one message with JSON in it, not three | `ASK`: `{ "get": [...] }`; the answer to each has the same form, and so has what a watch tells |
| a value alone does not say how it reads (`5` is "1.05", and is not when the operator is fixed) | the answers have the menus' own text where it is not the value: no format is written again in the editor. Another value of the same group may change it, so a group is looked at again when one of it moves |
| a range may hang on another value too (a wave's P1) | `ranges`, in the same answer |
| there is no one place that hears of every change (the menus, CCs, scripts, a performance, a bank's voice) | a watch looks at the values in turn, 64 each 10 ms, and tells what is not as last told: nothing can be forgotten, and a flood is one value |
| to read what a route moves would have stopped it for a moment (`settle`) | `modmatrix.setting`: what it was set to, while it goes on moving |
| a program that sets values is a hand at the controls | a set is a step of the menus' undo (`menu.put`); a CC is not |
| settings in `minidexed.lua`, and what is only moved (the wheel, `opN.gain`) | refused: a script can do that. Voices as whole tables too: a performance is sent for that |

**On a Pi 4, over a 5-pin MIDI cable** (25 December 2026): a value set and answered 49 ms; the description (22 KB) 10 s, once, as its hash says whether the copy kept is right; a TG's
282 values 7 s, then what changes. To make the description took 12 ms of the main loop at once (now 2 ms a pass: below), and a watch takes 0.1 ms of each 10 ms. With QEMU's USB: 16 ms, 0.6 s, 1.4 s.

**On the editor.** The plan was the description from the Pi in place of the editor's list. The editor plays the DX7's engine in the browser and works with no Pi, so its
list stays ([`schema.json`](../patch_editor/site/schema.json)). What asks is a page of its own, with no engine and no parameter of any core in it: a new core has an editor on the day it plays.

**An outside review of the branch** (25 December 2026) agreed with the design, and with leaving it at that: no more is made general before a core needs it. What it changed:

| It said | So |
|---|---|
| a card's `core.lua` can change what a value means: the names of a choice in another order gave the C++ another wave, with no word | tried, and true. Worse: a copy from before a parameter came gave the engine 0 for it (the SID's filter shut), and another core's stopped Lua's first start. Now what a value means is the kernel's alone (`corespec.unlike`) |
| the record should see every core | it does ([`tools/released.lua`](../tools/released.lua)): a core is refused until it is in it from the day it is no draft. A changed CC and a factory voice moved are said, not refused, as section 6 has it |
| how long notes wait should be measured, as the audio is | [`tests/hw/notelag.lua`](../tests/hw/notelag.lua). Loading a soundfont is right (6 ms at the most). The texts sent over MIDI were not: 50 to 100 ms with 32 TGs, now 2 ms a pass |
| an editor that has never heard of a core | it is there (step 7), and is now tried with all four ([`tests/run-core.sh`](../tests/run-core.sh)) |

## 11. Does it follow the project's goals?

| Goal ([`design.md`](design.md)) | The fourth version | Now |
|---|---|---|
| **Data-driven** | yes, but the build copied the data into C++ | `core.lua` is the one place |
| **Lua first** | the ranges and defaults were C++'s as it ran | C++ has the sound, the names, and what is safe |
| **Configurable**, "no fixed parameters where a setting will do" | **no:** all of it was fixed by the build | `synth` in `minidexed.lua` |
| **Extensible by users** | nothing said | what they have now works with every core: scripts, the matrix, CCs, menus. Parameters of their own can come later |
| **"A Lua failure never crashes, hangs or silences it for long"** | **nothing said** | the table in section 8 |
| **Nothing lost** | yes | yes: the same rule as [`design.md`](design.md) has for TGs past the Pi's count and scripts not loaded |
| **Small, simple** | a generator, and checks in the build | no generator |

**Is it the best there could be?** The other ways that were weighed:

| Way | Why not |
|---|---|
| the C++ describes itself, and Lua asks (CLAP, LADSPA) | labels, choices and menus in C++, a build for each change |
| the build makes C++ from the Lua | the fourth version: one more tool, and nothing can be changed after |
| a Lua object with methods (the branch now) | nothing can read it without running it: no check, no record, no editor |
| a form of its own (LV2's Turtle, JSON) | one more language, where the settings and performances are Lua already |

It is the best this study could find. The DX7 was the hard case: it went through with three parts more, all of them code (section 10). Nothing of it is in a release yet, and what can be added later is left out.

## Appendix: the review of the branch

| # | Found | Where it is dealt with |
|---|---|---|
| 1 | no version of the interface, a core, or a saved voice | 4, 5 |
| 2 | a performance does not say which core it is for | 5 |
| 3 | a parameter is written down two to four times ([`coreparams.h`](../src/cores/dexed/coreparams.h), `TGRows`, menus, looks, enums) | 4, 8 |
| 4 | a core edits the host's menus and rows by the text shown or the row before (`M.insert (Menus.tg, "Detune", ...)`): renamed, the items move to the end with no error | 10.3, done |
| 5 | the host still knows operators: `op%d` in [`layout.lua`](../src/lua/menu/layout.lua), [`menu.lua`](../src/lua/menu.lua), [`modmatrix.lua`](../src/lua/modmatrix.lua). [`cores-test.sh`](../tests/host/cores/cores-test.sh) looks for modules and classes, so it misses this | 10.3, done |
| 6 | a core may use any of the host's modules: the DX7's use 12 | 4, `code` |
| 7 | every member of the class must be there: `square` has four that do nothing | 8 |
| 8 | a core's files share the host's names: its `config.h` would be taken for the host's in [`midi/`](../src/midi/), its `util.lua` would clash | 10.2: `core.NAME`, and the folder last in the path |
| 9 | three settings of the DX7's, and the controllers' switches, are in the host | 4: `settings`, `controllers` |

## Sources

CLAP: `params.h`, `state.h`, `remote-controls.h`, `conventions/extension-id.md`, `ChangeLog.md` (github.com/free-audio/clap).
LADSPA: `ladspa.h`. LV2: the specification of `minorVersion` (lv2plug.in/ns/lv2core); D. Robillard, "LV2: The Good, Bad, and Ugly"
(drobilla.net, 2019). VST3: "Parameters and Automation", "IRemapParamID", "Compatibility with VST 2.x" (steinbergmedia.github.io/vst3_dev_portal).
Surge: `SurgeStorage.h`, the revision list. VCV Rack: "Plugin Manifest", "Versioning" (vcvrack.com/manual), and its developers' forum for the order of
parameters. Protocol Buffers: "Best Practices" (protobuf.dev). RFC 9413 and RFC 9170. Audio Units' order: JUCE's
documentation and forum, whose reports on Logic disagree. SFZ: forum reports, as it has no binding specification.
