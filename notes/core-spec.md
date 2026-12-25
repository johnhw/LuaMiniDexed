# A synth core described by data (proposed)

The aim: a core is **one Lua file that says what it is and what it can do**, with its own private Lua
and C++ behind it, and a core or the host can be upgraded without the other. This is the third version
of the plan, after a study of other plugin formats, two more trials and a review by a fresh reader. **Nothing is built in the
kernel yet.** The review of the `divorce` branch that led here is at the end.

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
| **CLAP** | value and modulation are two things, on one parameter | `move = "audio"`: an offset on the parameter, not a second one with a name of its own |
| **CLAP** | the same: "avoid shrinking parameter ranges"; store plain values and modulation in plain units | a range may only widen |
| **CLAP** | drafts had "draft" in their names, so becoming stable broke them | `api = 0` while it is a draft: a number, not a name |
| **CLAP** | saving is the plugin's job; hosts must not guess at it | saving is the loader's, one way for every core; a core has code only for an old form |
| **Surge** | 31 revisions of its patch format, each with a line saying what changed. Several are "same parameters, different sound" | the old sound is the `default` of a new parameter, the new one its `init`; `migrate` for the rest |
| **Protocol Buffers** | "never add a required field"; reserve the names of deleted ones; never change a type | the same: optional; a record of every name there has been; no change of kind |
| **SFZ** | players ignore opcodes they do not know, each its own set: the same file sounds different, silently | what is not understood is said, once, and kept |
| **RFC 9413** | tolerating mistakes makes them permanent; two stable states: everyone strict, or everyone lax | strict from the first day, as it cannot be made strict later |
| **RFC 9170** | a way to change that is never used does not work when it is needed | `migrate` and newer files are in the tests from the start |

## 3. Our own files have three of these faults now

Tried on `perffile.lua`; lua-1.6 has the first three as well:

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
  api = 0,                      -- 0 while it is a draft (section 7)
  name = "sid",                 -- for ever: files have it
  revision = 1,                 -- of what is saved (section 5)
  label = "Quad SID",
  voices = 12, name_size = 16,
  uses = { "pitch_bend", "mono", "portamento", "tuning", "sustain" },   -- the host's controls it obeys
  controllers = { "vibrato", "cutoff" },        -- what the wheel, foot, breath and pressure may move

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
  code = "steps",               -- a private module, for what is not data
}
```

**A row** is the one the settings and performances have: `{ path, kind, default, ... }`.

| Field | What |
|---|---|
| kind | `number` (whole), `real`, `bool`, `choice`, `string`, `data` (plain values the host keeps and does not read) |
| `default` | what a file that does not say means. **Never changes** |
| `each` | in a group: a default for each of it. The DX7 needs it (a new voice has OP1 at 99 and the others at 0), and so does a group that grows |
| `init` | what a new voice starts with, if not the default. May change |
| `min`, `max` | may only widen |
| `choices` | saved by name. A new one goes last; none is taken out. A name in place of a list: made as it runs, by `code` |
| `span` | what a CC's 0-127 covers, if not all of it: `{ 0, 15 }`, or the first so many choices |
| `move` | `"audio"`: an offset at audio rate; `"step"` (the default for a number); `"no"`: only a person or a file sets it. In place of the exceptions the host has by name now (`mono`, `polyphony`, `op1.wave`) |
| `size` | the longest `string`, the largest `data` |
| `unit`, `step`, `log`, `label`, `doc` | how it is shown and stepped |

**A path never changes, and never changes its meaning.** What people see is `label`, which may. Paths are small letters, with dots for groups. One is never both a
value and a group (`compressor` was once a switch, then a group: `read_tg` still pays for it). `name`, `v`, `core`, `bank`,
`voice` and `voice_data` are reserved.

**Everywhere outside the core** a voice's parameter is `voice.PATH` and the TG's and live ones are `sid.PATH`, so nothing the host gains later can clash.
The DX7's names of lua-1.6 stay bare (`cutoff`, `op3.level`): that list is closed.

**A field that is not in the interface stops the build**, with its name. A misspelling cannot pass for an
optional field, and a core that needs a newer host finds out at once: no list of needs, no version test.

**`uses` lists what works.** A control the host gains later is not in an old core's list, so its menu
is not shown for that core, in place of a menu that does nothing.

**`code`** names a private module: a table of the parts that are not data, each optional. It is given one table of what it may use of the host. The DX7 needs all of these, the square none:

| Part | For |
|---|---|
| `choices`, `pack` | a list made as it runs (waves, samples); a `data` value as bytes for the C++ |
| `look`, `range` | how a value shows, and its range and label, when they depend on another (fine frequency; a wave's P1 and P2) |
| `affects` | what else a parameter sets, for undo (`op1.wave` sets P1 and P2; the TX81Z's frequencies set the DX7's) |
| `read`, `write` | a voice in a form of its own (the DX7's `rates = { ... }`): `read` gives back what it did not understand, `write` takes it |
| `banks`, `sysex` | files on the card, and dumps, in its own format |
| `start`, `changed`, `release` | the start, a setting changed (`sound.compressor`), a script gone (its waves and curves) |
| `api` | functions for scripts (`synth.set_wave`). The names lua-1.6 has, modules too (`require "voices"`), stay |
| `migrate` | section 5 |

## 5. Files

```lua
return { tg = {
  { channel = 1, volume = 90,                   -- the host's
    core = { sid = { v = 1, bank = 1, voice = 3, chip = "8580",         -- the core's
      voice_data = { v = 1, name = "Bass", cutoff = 900, osc2 = { width = 300 } } } } },
} }
```

**One reserved key, `core`, holds each core's table by its name.** Another core's is known for what it is, kept, and written back. `bank` and
`voice` are in it, as only the core knows what the numbers mean.

**A voice is one thing**, wherever it is: `{ v, name, values }`, and `core = "sid"` too when it is alone (an export, a user's bank: a list of them).
The host copies, undoes, checkpoints and saves it whole.

- **What is not understood is part of the voice** (a newer parameter, a newer choice, a value past the range). It is said once, goes where the voice goes, and is
  written back until that very value is set. It ends when another voice takes its place.
- **A file that has no table for this core** is another core's: its TGs play the first voice, the menus say whose it is, and
  its routes to a core's parameters are not used. A save adds to it, and takes nothing away.
- **A save has the voice itself**, not only its bank and number.

**The DX7's stay where they are**, beside the host's settings, for the names lua-1.6 has. Every file there is stays right, and lua-1.6 reads a new one that uses nothing newer.
A new TG setting of the DX7's, or a `v` past 1, goes in `core = { dexed = { ... } }`. No `v` means 1.

**`revision` should hardly ever go up.** A sound that changed does not need it: the new way is a parameter whose `default` is the old way and whose `init` is
the new. It is for two parameters made into one. Then `migrate[n]` changes the raw table, once: a file is saved with the higher of its own `v` and the core's, or
an older core's save would have it changed again.

**Program changes:** a bank has room for 128 voices whatever it holds (the DX7's: 32), so one more voice does not move the banks after it.

**Over MIDI** (the editor, dumps): names, or numbers agreed at the start of a session. The editor asks which core and revision it is talking to, and takes the description from the Pi.

## 6. The record: the rules enforced by a test, not by memory

Each core has a `released.lua`, which a tool adds to at each release and nothing is ever removed from: every path there has been, with its kind, default, range, choices and CC span; the settings; the default CCs;
the controllers' names; how many voices each factory bank has. The build compares `core.lua` with it:

| May | May not |
|---|---|
| add a parameter, a group, a factory voice at the end | change a path, a kind or a default, at any revision |
| widen a range, or add a choice at the end, with the released `span` | narrow a range; take out a choice, or put one before another |
| make a group larger, each new one with its own default | make it smaller |
| take a parameter out: `gone = true` in the record, by hand | use its name again, ever |
| change `init`, `label`, `doc`, the rows' order | give a default CC another meaning |

**Two things it cannot see:** that a new parameter's default leaves the old sound as it was, and that the core plays the same values the same way. So beside the
record there is a performance of each release, which must still read to the same values; how it sounds is listened to, or compared by hash where the sound may not change.

**The host's own rows need the same record** (`perffile.tg_schema`, the effects, the settings): they have the same
problem today, and it is worth doing on `main` whatever becomes of this.

## 7. When it is frozen

Two things freeze, at different times:

- **Files and names, at the first release a core is in.** For the DX7 that was long ago. A core not yet released is free to change.
- **`core.lua`'s form, when a core outside this repository uses it.** `api` stays 0 until the square, a SID-like core and the DX7 all work with it. After
  that an optional field may be added at any time, and only a changed one raises the number.

**Left for later, as each can be added without breaking anything:** roles ("this is the brightness", for a knob that works with any core), when a parameter is shown, menus in another order,
the most TGs a core can serve and a core whose sound does not come through `Render` (real SID chips), modulation of one note's parameter (MPE).
**Left out for good:** renaming, two cores in one kernel, C++ loaded from the card, a language for layouts, extensions by third parties.

## 8. The C++ side

The build makes from `core.lua` the parameters' numbers, ranges and defaults, and the names of what moves. The class has a base with a default for
every optional member, so a new call of the host's does not stop an old core from building.

| Member | Why |
|---|---|
| `LoadVoice (const TVoice &)` | **a whole voice at once**, under the lock: its values, and its packed data. The first trial set one after another: a note could be rendered with half of each voice |
| `SetVoiceParam (n, float)`, `GetVoiceParam (n)` | one, as it is edited. `float`, not `int`: a real has to fit. A choice is its place in the list of this moment |
| `MoveParam (n, float)` | the offset, from the audio loop. The value is kept apart: what is saved is never the moved one |

Each member says which core calls it, and whether the lock is held (as CLAP does for its threads).

## 9. What was tried

In `~/build/core-proto`. **First trial:** the square core as 25 lines of data with a loader, in QEMU: the 8 checks of `run-core.sh`
pass with no change to the host. **Second and third** (`spec3/`, on the PC): the rules above as a checker, a record and a file layer (330 lines),
with 54 checks:

- Five unlike cores as data: the square, a quad SID (32 voice parameters), a sampler (files, seconds and hertz), a drum machine (a key is
  an instrument: 129), an organ (every note shares one voice).
- **The DX7, from its own field tables with INIT VOICE's defaults: 214 voice parameters, 14 of the TG, 12 live.** Not in its own form in a file: that is `read` and `write`.
- Mistakes refused; what the record allows and refuses; files newer, older and another core's, read, edited and written.

**A review by a fresh reader** of the second version found 15 things. The serious ones were reproduced, and changed the plan:

| Found | Changed |
|---|---|
| one default for a whole group: the DX7 could not be described, and a fourth oscillator sounded in every old voice | `each` |
| renames (`was`) lost edits when a file went between two versions, and hid a parameter from `migrate` | no renaming at all |
| a newer file edited on an older core was migrated twice | `v` is the higher one |
| a name taken out could be used again a release later | the record is never shortened |
| widening a range, a choice in the middle, or one more factory voice changed what CCs and program changes did | `span`, choices last, 128 a bank |
| what was not understood could pass from one voice into the next | it is part of the voice |
| core tables beside the host's settings could still clash | the key `core`, and `sid.chip` |
| a voice on its own had no form; `data` could not reach the C++ with the values; `code` lacked parts the DX7 has now | a voice's form, `LoadVoice`, the table of parts |

**Not tried:** any of this third version in a kernel, the C++ made by the build, groups in the menus, the DX7 through `code`, the editor.

## 10. The order of work

1. **For `main`, whatever becomes of the rest:** nothing lost at a save (section 3), and the record for the host's own rows and the DX7's.
2. **The loader, the checker and the file layer**, with `square` as data.
3. **The C++ made by the build**, and the base class.
4. **Groups in the host's menus**; the menus by place, not by the text shown.
5. **A SID-like toy core**, written from the guide alone.
6. **The DX7** as `core.lua` and `code`. The largest step, and the one that shows what the format lacks.
7. **The editor**: the description from the Pi.
8. **The merge.** Nothing of the new file form is in a release before this: until then all of it may change.

The SID comes before the DX7, not last as in the first plan: what it shows is cheaper to change then.

## Appendix: the review of the branch

| # | Found | Where it is dealt with |
|---|---|---|
| 1 | no version of the interface, a core, or a saved voice | 4, 5 |
| 2 | a performance does not say which core it is for | 5 |
| 3 | a parameter is written down two to four times (`coreparams.h`, `TGRows`, menus, looks, enums) | 4, 8 |
| 4 | a core edits the host's menus and rows by the text shown or the row before (`M.insert (Menus.tg, "Detune", ...)`): renamed, the items move to the end with no error | 10.4 |
| 5 | the host still knows operators: `op%d` in `layout.lua`, `menu.lua`, `modmatrix.lua`. `cores-test.sh` looks for modules and classes, so it misses this | 10.4 |
| 6 | a core may use any of the host's modules: the DX7's use 12 | 4, `code` |
| 7 | every member of the class must be there: `square` has four that do nothing | 8 |
| 8 | a core's files share the host's names: its `config.h` would be taken for the host's in `midi/`, its `util.lua` would clash | 10.2: `core.NAME`, and the folder last in the path |
| 9 | three settings of the DX7's, and the controllers' switches, are in the host | 4: `settings`, `controllers` |

## Sources

CLAP: `params.h`, `state.h`, `remote-controls.h`, `conventions/extension-id.md`, `ChangeLog.md` (github.com/free-audio/clap).
LADSPA: `ladspa.h`. LV2: the specification of `minorVersion` (lv2plug.in/ns/lv2core); D. Robillard, "LV2: The Good, Bad, and Ugly"
(drobilla.net, 2019). VST3: "Parameters and Automation", "IRemapParamID", "Compatibility with VST 2.x" (steinbergmedia.github.io/vst3_dev_portal).
Surge: `SurgeStorage.h`, the revision list. VCV Rack: "Plugin Manifest", "Versioning" (vcvrack.com/manual), and its developers' forum for the order of
parameters. Protocol Buffers: "Best Practices" (protobuf.dev). RFC 9413 and RFC 9170. Audio Units' order: JUCE's
documentation and forum, whose reports on Logic disagree. SFZ: forum reports, as it has no binding specification.
