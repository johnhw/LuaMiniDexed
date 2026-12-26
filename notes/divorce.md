# The divorce: the synth core apart from the rest

The aim: another synth core (a quad SID, say) dropped in where the DX7 engine is, with the
hardware, MIDI, scripts, modulation, network, screen, menus and recording kept as they are.
Done on 25 December 2026, from lua-1.6. This is what was found, what was decided and what came of
it, on that day: **what a core is now, and how one is written, is in [`src/cores/README.md`](../src/cores/README.md)**; why its description is
as it is, in [`core-design.md`](core-design.md).

## What was found

**In C++ the seam was nearly there.** `CSynthEngine` had one object per TG, `CDexedAdapter`,
which is a `Dexed`. Everything the rest of the kernel asks for goes through `CSynthEngine`.
But the engine called some 45 methods of `Dexed` by name, and the class mixed two things:

| In `CDexedAdapter` | Whose |
|---|---|
| the event queue: delays, panics overtaking notes, notes that start together, what was lost | any synth's |
| the lock against the render, fewer voices without a click, the voices' state | the engine's |

**In Lua the DX7 was spread over the modules.** Six modules are the DX7 and nothing else:
`voices`, `voices_rom`, `waves`, `algorithms`, `tx81z`, `patch`. Eight others knew of it:

| Module | What it knew |
|---|---|
| `synth` | a voice's bytes, the operators' extension and mask, key curves, the voice's fields, Yamaha's dumps |
| `midi` | a voice's SysEx, the TX816's parameters, the extension's messages |
| `perffile`, `perfjson` | the filter's, the compressor's, the phase's rows; `voice_data`, `ops`, `ops_on` |
| `targets` | `op3.level`, `voice.algorithm`, `op1.amount`, `op1.gain` |
| `menu`, `menu/layout`, `menu/text`, `menu/unison` | the voice editor, how a voice is copied, undone and named |

**Everything else is already free of it:** the kernel, the drivers, the MIDI devices, the
network, the displays, the HDMI screen and its panels, the effects, the mixer, the recorder,
the curves, the scripts, the hooks, the tempo, the tuning, MIDI learn, the matrix (it moves
targets by name and range), OSC.

**The patch editor** has the same shape: [`dx7.js`](../patch_editor/site/js/core/dx7.js), [`waves.js`](../patch_editor/site/js/core/waves.js), [`names.js`](../patch_editor/site/js/names.js) and the drawings in
[`editor.js`](../patch_editor/site/js/editor.js) (envelopes, algorithm, operators) are the DX7's; [`sound.js`](../patch_editor/site/js/sound.js) and [`perffile.js`](../patch_editor/site/js/perffile.js) know
a voice's form; the rest (audio, MIDI, keys, library, player, undo, layout) does not.

## The partition

| Side | What |
|---|---|
| **The host** | the TGs and their count, the mixer, pan, sends, the TGs' delay, effects, volume and fades, curves, note limits, the notes' queue, the files, menus, MIDI, scripts, the network, the screens |
| **A core** | how a TG sounds: its voices, its parameters and their ranges, its own filter and compressor, a voice's form, its banks, its SysEx, its voice menus |

Decisions, and why:

- **A core is chosen when the kernel is built** (`SYNTH_CORE=dexed`, the default), not while it runs.
  There is one class name, `CToneGenerator`, that the build's core defines. So there are no
  virtual calls, the compiler still sees through every call, and a core not built costs nothing.
- **A TG's own filter, overdrive and compressor go with the core.** They are Synth_Dexed's code,
  run inside its render, and a SID has a filter of its own. A strip shared by cores can be cut
  out when a second core wants one.
- **What every keyboard synth is told stays the host's:** notes, pedals, wheels, pressure, pitch
  bend, portamento, mono, detune, polyphony, tuning, each note's own gain and pitch. A core may
  leave out what it cannot do.
- **A voice is the core's own business.** The host can name it, copy it, put it back, step through
  banks, and read and set its parameters by path and range. It never looks inside.
- **The names users know do not move:** `synth.voice_get`, `synth.set_wave`, `require "voices"`,
  a performance file's settings, the console's commands. A core adds its own to `synth`.
- **Not generalised:** two cores in one kernel, a core loaded from the card, another number of
  controllers, or a voice of another core converted.

## What came of it

- **The seam:** in C++ the class `CToneGenerator` and three headers (`coreparams.h`, `coreapi.h`,
  `tonegenerator.h`); in Lua `require "synthcore"`; in the patch editor [`js/core/core.js`](../patch_editor/site/js/core/core.js). Each is one
  file to read to know what the host asks.
- **The DX7 behind it** ([`src/cores/dexed`](../src/cores/dexed/)) is the same synth. Every expected output of the QEMU
  suite is unchanged, `synthbench`'s hash is the same (350aa0e4), at 1205-1217 ns a note a block
  against lua-1.6's 1203-1214, and [`load.sh`](../tests/hw/load.sh)'s worst chunk 35% (37%). The browser's engine gives the same samples, byte for byte.
- **Another synth in its place** ([`src/cores/square`](../src/cores/square/)): 600 lines of C++ and 25 of Lua (its description), with nothing
  of Synth_Dexed in the kernel. Notes, programs, pedals, tunings, the menus, performances, undo,
  curves and a full reset work with it ([`tests/run-core.sh`](../tests/run-core.sh)), with no change to the host.
- **What the host had borrowed** from Synth_Dexed's headers, seen only once they were gone:
  [`arm_math.h`](../src/audio/dsp/compat/arm_math.h)'s types in [`support/common.h`](../src/support/common.h), CMSIS's place in the build (it has gone since: [`performance.md`](performance.md#the-loops-over-samples-25-december-2026), The loops over samples), and the
  default CCs 71 and 74.

**What keeps it so:** [`cores-test.sh`](../tests/host/cores/cores-test.sh) fails if the host names anything of a core's; the
in-kernel test `core` runs in every suite; [`tests/run-core.sh`](../tests/run-core.sh) builds and plays the other core
before a release.

## Another core

[`src/cores/README.md`](../src/cores/README.md) says how one is written. The steps that were here, for a quad SID, were from before a core was described by data
([`core-design.md`](core-design.md)); the SID there is now is [`src/cores/sid`](../src/cores/sid/).

## The patch editor

Its page is built from the schema, so most of it follows the core by itself. What is the DX7's is in
[`patch_editor/site/js/core/`](../patch_editor/site/js/core/) ([`core.js`](../patch_editor/site/js/core/core.js) says what the rest uses) and [`wasm/core_dexed.cpp`](../patch_editor/wasm/core_dexed.cpp). Other cores have the
live page ([`live.html`](../patch_editor/site/live.html)), made of what the synth says it has. Not done, so that this page is the DX7's:

- [`tools/export-editor-schema.lua`](../tools/export-editor-schema.lua) writes the DX7's voice fields, waves and extension.
- [`layout.json`](../patch_editor/site/layout.json) names its tabs and groups, and [`ui/patch.js`](../patch_editor/site/js/ui/patch.js) lists `.syx` banks.
- [`names.js`](../patch_editor/site/js/names.js) gives the Lua and OSC names of operators.

## Left as it is

The list is at the end of [`src/cores/README.md`](../src/cores/README.md): three settings of the DX7's in the host's schema,
the four controllers, the card's settings file. Each is small, and waits for a core that needs it.
