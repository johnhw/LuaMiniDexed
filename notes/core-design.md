# Why a synth core is as it is

> **Read it** before you change the form of a synth core's description, or the host's side of the cores. To write a core you need [`src/cores/`](../src/cores/README.md) alone; where this differs from [`api.md`](../src/cores/api.md), that is right.
> **State:** built, but for what [`open.md`](open.md#synth-cores) has.
> **In short:** a synth core is one Lua file of data that says what it is and can do, with its own Lua and C++ behind it. A kernel has one or several, and each TG says which it plays; who has one core notices nothing.
> The host names nothing of a core's. A developer writes a core; a user configures it, and it plays on whatever they write.

| To know | Read |
|---|---|
| how one is written, field by field | [`src/cores/`](../src/cores/README.md): a quickstart, a guide, a FAQ and [`api.md`](../src/cores/api.md) |
| what may never change once it is released, and what a file holds | [`compatibility.md`](compatibility.md) |
| how the synth is asked over MIDI what it has | [`remote.md`](remote.md) |
| the SID, the sampler, the pad and the old chips: their sound, their cost | [`engines.md`](engines.md) |
| where a core's files go, and how to bring one in | [`synthcores.md`](synthcores.md) |

## What is whose

| Side | What |
|---|---|
| **The host** | the TGs and their count, the mixer, the TGs' overdrive, filter and compressor, pan, sends, the TGs' delay, effects, volume and fades, curves, note limits, the notes' queue, the files, menus, MIDI, scripts, the network, the screens |
| **A core** | how a TG sounds: its voices, its parameters and their ranges, its notes' own filter, a voice's form, its banks, its SysEx, its voice menus |

- **What every keyboard synth is told is the host's:** notes, pedals, wheels, pressure, pitch bend, portamento, mono, detune, polyphony, tuning, each
  note's own gain and pitch, the overdrive. A core may leave out what it cannot do.
- **A filter of a voice's own goes with the core:** a SID has its chip's. **The TG's filter and compressor are every synth's** since 29 December 2026 ([below](#the-tgs-filter-and-compressor)); Synth_Dexed's run inside its render. **The overdrive is every synth's** since 28 December 2026: the setting is the host's, the DX7's engine does it in its
  render (oversampled, before its filter), and [`tgnotes.h`](../src/audio/tgnotes.h) does it for the others.
- **A voice is the core's own business.** The host can name it, copy it, put it back, step through banks, and read and set its parameters by path and
  range. It never looks inside.
- **The names users know do not move:** `synth.voice_get`, `synth.set_wave`, `require "voices"`, a performance file's settings.

The DX7 and the rest came apart on 25 December 2026, with the same sound to the bit and every expected output unchanged. [`cores-test.sh`](../tests/host/cores/cores-test.sh)
keeps it so: it fails if the host names anything of a core's.

## A synth for each TG

A kernel may have several cores since 26 December 2026. **The rule: whoever has one core notices nothing,** in the menus, in the files, in a script or in a core's code.

- **The calls from the engine are virtual** ([`audio/tg.h`](../src/audio/tg.h)): a few for a TG in each chunk, one for a note. Inside a core there is none, as before, and the loops are the same machine
  code. What it costs is in [`performance.md`](performance.md).
- **All of a core is in a namespace of its name,** so two can each have a `CToneGenerator` and a `CWave`. A build with other cores compiles only what asks which there are
  ([`cores.sh`](../src/cores/cores.sh) writes that list).
- **A TG keeps each synth that it has played.** The object is made the first time and never freed: the audio is never without one, and going back is at once. That is
  memory, at most 0.2 MB for each TG and core.
- **A change of synth** is seen by the audio as a chunk begins: the old one's notes, which core 0 has told to stop, get one chunk more to fade, then the new one is rendered. Core 0 gives the new one
  everything the TG has (parameters, tuning, responses, pedals and wheels) before that.
- **In a file** `synth = "pad"` names it, and the DX7's is not named, as no file of lua-1.6 does. So a kernel with the DX7 alone writes no name, and one with another core alone writes that. A file of before 27 December 2026 may lack it: a TG that has only another core's table is read as that core's.
- **A name can be several cores' parameter** (`voice.filter.cutoff`, 135 at the most on the pad and 2047 on the SID). So what the menus, routes and CCs have of it, a target, is asked for by TG
  (`targets.at`), and a TG whose synth has none is passed over.
- **`synth`'s functions are those of the TG's synth.** With one core they are that core's own, with nothing between. With several, [`cores.lua`](../src/lua/cores.lua) puts one in front that looks at the TG. A function that takes no TG
  (`bank_name(n)`) takes it last, and may be called without, so scripts of lua-1.6 work.
- **Not done:** a voice of one core turned into another's, and a core loaded from the card.

## What the DX7 has, and the others

Looked through on 28 December 2026, in the code: what the DX7's core does that is not of FM itself, and whether every other synth has it. **Host:** done once for all, a core writes nothing.

| What | The others |
|---|---|
| glides, glissando, their modes; mono and legato; the bend and its steps; detune, tunings; the pedals; polyphony, which note is given up, no click at it; each note's own gain, pitch and pressure; soft layers | host ([`tgnotes.h`](../src/audio/tgnotes.h)). In mono the DX7 plays the highest key held, the others the last struck |
| oversampling ([`oversampling.md`](oversampling.md)); the way down asleep once a TG is silent | host |
| **the overdrive** | host, since this review. The DX7's runs at the oversampled rate, before its filter; theirs at the audio rate, after the notes' filters |
| **Store and Keep: voices of your own on the card** | host, since this review ([`ownvoices.lua`](../src/lua/ownvoices.lua)); before, a voice could be kept in a performance alone |
| **the wheel's vibrato** | host, since this review (`Vibrato`): each core had written it |
| the LFO, a pitch envelope, velocity and key scaling, random detune, in time with the tempo | host, for each note ([below](#what-moves-each-note)); the square, the least there is, has none |
| the wheel, foot, breath and pressure: pitch, amplitude, EG bias | host. What each is there is the core's: the pad, the SID and the sampler have vibrato and cutoff, `retro` vibrato and width. Their tremolo is a route (`lfo1` by `mod_wheel` to `level`), or the matrix's to `volume` |
| velocity's and the controllers' curves, the matrix, macros, curves at audio rate, CCs, NRPNs, MIDI learn, OSC, undo, copy, Randomize, unison (over TGs), pan, sends, the delay | host |
| **the TG's filter, one for all its notes** | host, since 29 December 2026 ([below](#the-tgs-filter-and-compressor)); the square has none, by the user's word. The pad, the SID and the sampler have one for each note as well |
| **the TG's compressor** | host, the same; off by default, where the DX7's is on |
| `phase`: notes started at zero, for a unison | only the DX7's and the pad's notes start anywhere; the square's, `retro`'s, the SID's and the sampler's always begin at the wave's beginning |
| the library; voices over SysEx in the DX7's own form; voice edits by its SysEx | the DX7's: it has forty years of files. The others' voices go by [`remote.md`](remote.md), with the performance, and their files are banks |
| blending two voices ([`morph.lua`](../examples/scripts/morph.lua)) | the DX7's bytes only ([`open.md`](open.md#synth-cores)) |
| the editor, the live page, asking over MIDI | host, from the description |
| what every core's test checks | [`everycore.h`](../tests/host/cores/everycore.h), [`core.lua`](../tests/lua/core.lua) |

The other way round, the DX7 has not: a key's own pressure as a source for its note (`expression.poly_pressure` swells it), stereo, a filter for each note.

## What moves each note

Three of the first four new cores had written an LFO, two of them envelopes beside the amplitude's, each with other shapes and other limits; and the matrix moves a TG, not a note. So the host has them for each note now, since
26 December 2026 ([`audio/notemod.h`](../src/audio/notemod.h), [`lua/notemod.lua`](../src/lua/notemod.lua)), and the three lost theirs: 14 parameters of the pad, 6 of the SID, 4 of the sampler, and the code for them.

- **They are parameters of the voice,** rows like the core's, put after them. So the files, menus, undo, CCs, the answers over MIDI and the live page have them with no code for it.
- **The words are the matrix's** (`source`, `by`, `target`, `depth`, `eg1`, `lfo1`): one thing to learn, at two places. The matrix is for the TG and the performance, this for the note and the voice.
- **A depth is in the target's units.** So a vibrato goes to `fine`, a pitch envelope to `coarse`, and there is no scale to look up.
- **A core asks for it with one word in a row and one in its class,** and gets a note's parameters as an array, whatever moved them. It does not know what a route is. A core that does not ask has none of it: no parameter, no menu, no time.
- **The amplitude's envelope stays the core's:** it says when a note is over, and in the SID and the sampler it is the chip's and the font's.
- **The pad has a DX7's** (29 December 2026): the user asked why it had no breakpoint envelopes, and wants it to be almost a drop-in replacement for a DX7 TG. So its amplitude, pitch, EG 1 and 2 have four rates and levels, and LFO 1 is the DX7's, with the DX7's
  own tables and sums ([`dx7tables.h`](../src/audio/dx7tables.h)), in [`dx7notes.h`](../src/audio/dx7notes.h): a class in `CNoteMod`'s place, which any core may ask for. For now only the pad does, by the user's word.
  One kind, no switch between two. EG 1 and 2 go in straight lines, not as the DX7's level in dB does, since a route's target is not a level. LFO 2 stays the host's, for the tempo and for a phase of each note's own; the routes stay as they are. `output_level` came with the scaling: at 99 no key
  can be louder, so a curve upwards does nothing without it.
- **The DX7 has none.** Its envelopes and its LFO are its sound.
- **The wheel's vibrato** (`controllers`) stays too, by LFO 1 (`Vibrato`): it works with nothing set, as on the DX7.
- **The LFOs keep to one beat** (`CBeat`): the engine takes it on with the sound, and Lua says every 10 ms where the tempo has it. The two are drawn together slowly, so a MIDI clock's jitter does not reach the sound: 0.2% of a cycle, with Lua up to 1 ms wrong.
- **Not taken:** fixed places for a filter's envelope and a vibrato, each with a knob beside what it moves. They would be more menus for a voice that has none, and the first thing that somebody wants is another target.

What it costs is in [`performance.md`](performance.md#the-cost-of-a-note-release-by-release).

## The TG's filter and compressor

With the overdrive, they were the DX7's in every way: the code in its folder, the settings in its description. On 27 December 2026 the pad was to be almost a drop-in replacement for a DX7 TG, and got all three; then the user, on hearing of it:
"I think the TG-level filter, overdrive and compressor should also be added to the SID and sampler, and we should make that standard practice (in addition to their private note-level features)." And of the square: "square should *not* change". The overdrive came to every synth by another way a day later, as one of the host's controls ([above](#what-the-dx7-has-and-the-others)), and stayed so; this is of the other two.

- **Every core has them unless it says `tone = false`.** The other way, a word to ask for them, would have made a practice of something that the next author forgets, and a synth without a filter in its TG's menu looks broken beside one that has it. Off, they cost a test each a chunk, and a file of
  before sounds as it did. A core of ours leaves them out by two short words, one in the description and one in the class, as neither side reads the other; the start compares them (`md_core_tone`).
- **Both or none.** With a word for each, a TG that goes from one synth to another would keep some and lose others.
- **The code is the host's,** in [`src/audio/`](../src/audio/): [`tgfilter.h`](../src/audio/tgfilter.h) (upstream's `PluginFx`) and [`tgcompressor.h`](../src/audio/tgcompressor.h) moved there whole, and [`tgtone.h`](../src/audio/tgtone.h), which `CTGNotes` has, is the chain
  for one side or two. No core may include another's files or build them, so it could not stay in the DX7's; a second copy would have been two sounds in a year.
- **The DX7 still has the objects in its engine,** as they were: no member moved, and the machine code of `dexed.cpp` came out the same. Giving it the new chain too would be tidier, and would put its speed and its bits at stake for nothing.
- **Stereo is two of the DX7's objects done side by side** (`processTwo`), not one with twice the state, so its class did not change. Where the compiler can do two at once (the SVF, the ladder) one loop does; else the processor overlaps them.
- **What follows the level is one for both sides:** the compressor's power is the mean of the two. So the picture stays. One side, or two alike, give the DX7's sound bit for bit, which the test `tone` checks.
- **From one filter to another it fades,** 5 ms, both playing: the DX7 starts the new one from silence within a block, which can be heard on a held pad. The compressor's switch fades too.
- **The settings are the host's rows,** in [`tone.lua`](../src/lua/tone.lua). As a described core's own they would be `pad.cutoff`: another CC, route and menu for the same thing.
- **In a file they are in the core's table** (`core.pad.cutoff`), and the DX7's stay beside the host's. Beside them too, the pad's would be taken for the DX7's in three places: a file of before, where a pad TG may still have the settings of the DX7 it was;
  one from a kernel with the pad alone, which names no synth, and is known by having only another core's table; and a kernel with the DX7 alone, which would play its DX7 with them. (The overdrive is beside the host's on every synth, and is read so: a pad that was a DX7 with one keeps it.)
- **They stay with the TG when its synth changes,** as its volume does; what is a synth's alone (`sid.chip`, `phase`) is remembered for each, as before.
- **The compressor is on by default for the DX7 and off for any other core,** as the files of both have it. So `compressor.enabled` is the one row with two defaults. A TG that was a DX7 and becomes a pad has it on, and the pad's file then says so.
- **A core's own filter has another label** (Note Filter, Chip Filter). The path stays: `voice.filter.cutoff` was never the TG's `cutoff`. The TG's is *Filter* on every synth, as it was on the DX7. CC 71 and 74 stay each synth's own as they come, for a pad's filter is played with its notes.

## Data, in Lua

The other ways that were weighed:

| Way | Why not |
|---|---|
| the C++ describes itself, and Lua asks (CLAP, LADSPA) | labels, choices and menus in C++, a build for each change |
| the build makes C++ from the Lua | one more tool, and nothing can be changed after the build |
| a Lua object with methods | nothing can read it without running it: no check, no record, no editor |
| a form of its own (LV2's Turtle, JSON) | one more language, where the settings and performances are Lua already |

What the data gives, with no code in any core: the voice's files, targets, menus, undo and CCs; the check at each build; the
record of what was released; the answers over MIDI, and so an editor for a new core on the day it plays.

## Decisions, and why

- **A field that is not in the interface fails the build's check,** with its name. A misspelling cannot pass for an optional
  field, and a core that needs a newer host finds out at once. So there is no list of needs and no version test. What the loader does nothing with yet is refused too.
- **No code is generated.** The C++ has only the parameters' names, and keeps each value to what is safe for it. Ranges, defaults and all the
  rest are in the description alone. The two are matched by name as the kernel starts.
- **The voice is Lua's.** The engine is told, and never asked back: no lock to read a voice, a copy is a copy, and what is saved is never what a
  route has moved for a moment.
- **A whole voice goes to the engine at once,** under the lock (`LoadVoiceParams`). Set one parameter after another, a note could be rendered with half of
  each voice.
- **A curve or route sends the value a parameter sounds at,** in its own units, not an offset (CLAP's way). The host's matrix does so for the TG's settings and
  the effects; an offset would have given `voice.width` two ranges, or two names.
- **`uses` lists what works, and is left out if all does,** as with every core on `tgnotes.h`: what the host gains there is every such core's at once. A core that does the notes itself (the DX7's) lists them, so that one that comes later has no menu, in place of a menu that does nothing.
- **`controllers` has three fixed names** (`pitch`, `amplitude`, `eg_bias`), and a core says what each is in it. A list of the core's own names would have changed the files.
- **`move` is a field of each row.** Before, the host had the exceptions by name (`mono`, `polyphony`, `op1.wave`).
- **A user's `max` is how far the knobs go, not what a voice may hold:** one past it plays and is saved as it is. `synth.params` cannot change a default or a kind, so nothing there can harm
  a file.
- **What a value means is the kernel's alone** (`corespec.unlike`). A description on the card with a choice's names in another order gave the C++ another wave, with no word; one from before a
  parameter came gave the engine 0 for it (the SID's filter shut).
- **`code` may use the host's modules.** It is in the same commit as they are, and the tests find what breaks.
- **Too many notes: one let go goes first, the softest; else the oldest that only a pedal holds; else the oldest** (`Least` in [`audio/tgnotes.h`](../src/audio/tgnotes.h)), for a new note and for fewer voices alike. Of keys
  that are down not the softest: a pad's note just struck, in a slow attack, is the softest of all. The DX7 takes the oldest too.
- **What a note is given as it waits goes with its key** (its own gain, pitch and pressure), not in events of their own: a bend that came before a key due later would be lost, and a stream of them would fill the queue.
- **All notes off lets go what a pedal holds,** in every synth: it is what a player sends when a pedal-up was lost. The pedals stay as they are.
- **A synth that a TG leaves gives back its files** once they were kept their time, and a TG that comes back later reads them again.
- **What takes long is prepared first** (next section).
- **When something fails, it plays on:** the rule of the whole project ([`design.md`](design.md#robustness), Robustness). The table for a core is in
  [`src/cores/api.md`](../src/cores/api.md#when-something-fails).

### What takes long is prepared first

A voice loads in one step under the lock, which is right for numbers and wrong for a sampler's files. So a voice only names what it needs
(`sample = "grand.sfz"`), and comes to a TG in two parts:

1. **What it names is got ready** ([`prepare.lua`](../src/lua/prepare.lua)), in the main loop and in steps, as a performance loads: the files read into memory, and what is made
   of them. No lock, nothing in the audio path, and the notes go on.
2. **The voice,** as any other, once that is ready. In place of the text it has a number that the core gave the file, so the engine gets the file and the numbers together.

What the TG had stays until no note plays it, and is freed in the main loop. TGs with the same file share it. Its memory is not the heap's ([`memory.md`](memory.md)).

- It belongs to **what is named**, not to the voice or the TG: ten TGs may name one font, and a knob goes past twenty.
- While it is read a TG has two voices: the one it is to have, which is shown, edited and saved, and the one it plays. The host sends the whole voice when it is ready, so
  edits until then need nothing.
- The time of one step is the main loop's, so the notes'. So the steps are small (16 KB), and the way to a place in a large file is a walk in steps too.

## What each core showed

They came in this order on purpose: engines as unlike each other as these showed what the form lacked, while it was cheap to change. A part of the interface is there because one of them
needed it, and nothing is made general before that.

| Core | It showed | So |
|---|---|---|
| `square` | the least is small, but its notes, pedals and glides were 200 lines of its own | |
| `sid` | a second core would have copied them | [`audio/tgnotes.h`](../src/audio/tgnotes.h), which the DX7 does not need |
| | a TG has settings that are not its voice's (the chip) | `tg` |
| | the four controllers are the host's, what they move is not | `controllers` |
| | a `real` is a float in the C++ | it is not read back from there |
| `sampler` | a file's name is three things: the text (files), its place in a list (menus, CCs), a number for the engine | a `string` has a `list`, and only the core gives the number |
| | a bank's numbers can mean something (General MIDI) | a bank may have gaps, and a program that is not there is the nearest below |
| | a voice group with a file in it is one thing | Randomize takes it whole |
| | stereo | `Channels` in the class. A mono core pays nothing, and no file or description knows of it |
| `pad` | what takes long is made of several parameters, not read from one file | a string's `key`, and `made` rows |

**The DX7 was the hard case.** Its 214 parameters went into the form as they are, and the menus made of it are lua-1.6's to the letter (`menu`, `midi`, `parse` and `ui`
compare them). What the form lacked was not in the parameters:

| It showed | So |
|---|---|
| its voice is bytes, in files, SysEx, banks and in what scripts call; 214 values in a table beside them would be a second truth | `store`: what a voice is, the core may say. The host copies it, asks and sets by path, and never looks inside |
| in a file the voice is three settings of a TG, beside the host's | `file`, with those rows |
| setting one parameter changes others of its group | `affects`: a row's field, not code |
| its settings (`engine.type` ...) are in every card's `minidexed.lua` | left with the host: taken out, another core's kernel would call them wrong |
| waves come and go with scripts | the list's names are asked for each time, not kept |
| its names have no `voice.` before them, its TG settings no table of their own | `bare`, for it alone: a closed list |
| an operator's amount and gain are moved, and are nobody's setting | `live` |
| its banks are 16384 numbers with files read as they are asked for | `banks` may be functions |
| the TG menu's Filter and Compressor, and formats that need two values | `menus`, code |

`store`, `file` and banks as functions are for a core that has a past. The others do without, and a new one should.

**One thing changed for a user:** a CC learnt for an operator's wave goes evenly through the waves there are. It went through their numbers, of which some are
no wave. (`set:op1.wave=17` means the 18th in the list now, not wave 17; a name, `set:op1.wave=odds`, means what it did.)

## Left out for good

A language for menu layouts (it is code: `menus`), C++ loaded from the card, extensions by third parties, and renaming what is released.
