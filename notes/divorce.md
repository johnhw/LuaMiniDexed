# The divorce: the synth core apart from the rest

The aim: another synth core (a quad SID, say) dropped in where the DX7 engine is, with the
hardware, MIDI, scripts, modulation, network, screen, menus and recording kept as they are.
This is the analysis it started from (25 December 2026, from lua-1.6). How a core is written
is in `src/cores/README.md`.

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

**The patch editor** has the same shape: `dx7.js`, `waves.js`, `names.js` and the drawings in
`editor.js` (envelopes, algorithm, operators) are the DX7's; `sound.js` and `perffile.js` know
a voice's form; the rest (audio, MIDI, keys, library, player, undo, layout) does not.

## The partition

| Side | What |
|---|---|
| **The host** | the TGs and their count, the mixer, pan, sends, the TGs' delay, effects, volume and fades, curves, note limits, the notes' queue, the files, menus, MIDI, scripts, the network, the screens |
| **A core** | how a TG sounds: its voices, its parameters and their ranges, its own filter and compressor, a voice's form, its banks, its SysEx, its voice menus |

Decisions, and why:

- **A core is chosen when the kernel is built** (`CORE=dexed`, the default), not while it runs.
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

## What it must not cost

Bit for bit the same sound (`synthbench`'s hash 350aa0e4), about 1205 ns a note, the same notes
in the same chunk, the boot no slower.

## The work

1. C++: the event queue apart (`audio/tgevents.h`); `CDexedAdapter` becomes the core's
   `CToneGenerator`; the engine speaks only to that; the DX7's natives, curve targets, TG
   parameters and benches go to `src/cores/dexed/`.
2. Lua: `require "core"` is the core; the six modules move to `src/cores/dexed/lua/`, and what the
   eight others knew goes with them.
3. A check that the host names nothing of a core (`tests/host/cores.sh`).
4. `src/cores/square/`: an enveloped square wave with nothing of Synth_Dexed in it, built, played
   and tested in its place.
5. The guide to writing a core (`src/cores/README.md`).
