# The core `drums`

<!-- In the lists: a drum kit on one TG: eight computed drums, each on its own keys; or one of them over the whole keyboard -->
A drum kit on one TG: eight computed drums, each on its own keys, with no samples. Or one of them over the whole keyboard, as a bass or a tuned tom. In stereo. **A draft:** its kits may still change.

```
SYNTH_CORE="dexed drums" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

## What a drum is

- **A tone,** a sine, a triangle or a square, which begins higher (*Bend*) and falls to its pitch at the *Strike Rate*. That is a kick, a tom, the skin of a snare.
- **A second sine moves it** (*Modulator*, *Ratio*), as a DX7's modulator moves its carrier, and dies away at the Strike Rate too. So a drum can be struck metal, wood or a bell.
- **Noise,** white or of *metal* (six square waves out of tune, as the cymbals of old drum machines), through a filter, with a rate of its own; struck up to six times close together for claps.
- **All of it** through a drive, which is dense at the stroke and cleaner as the drum dies away, to its level and its side.

Levels are a DX7's output levels, 0.75 dB a step, and rates are a DX7's too: 99 is over at once.

## The keys

The first eight are where General MIDI has them, so any drum pattern plays:

| Drum | Keys | |
|---|---|---|
| 1 | 35, 36 | kick |
| 2 | 37 to 40 | snare |
| 3 | 42 to 44 | closed hi-hat. It ends the open one: both are in Choke Group 1 |
| 4 | 46 | open hi-hat |
| 5 | 41 to 50, but for those others begin at | toms, one drum whose pitch goes up with its keys |
| 6 | 39 | clap |
| 7 | 56 | cowbell |
| 8 | 49 to 59 | cymbals |

Where two drums have a key, the one that begins there (*Key*) plays, else the one with fewer keys. A key that no drum has plays the kit an octave or more away, so there are drums all over the keyboard. A drum struck again takes its own place.

## The menus

| Menu | What |
|---|---|
| Play | *kit*, or one drum over the whole keyboard: at the key's pitch, middle C as it is |
| Keys End It | off: a drum sounds to its end, as drums do. On: only while its key is down |
| Tune, Decay, All Noise, Level | of all drums at once |
| Drum 1 to Drum 8 | *Key*, *Last Key*, *Choke Group*; *Wave*, *Pitch*, *Key Track*, *Bend*, *Strike Rate*, *Ratio*, *Modulator*, *Tone Level*, *Tone Rate*; *Noise Kind*, *Noise Level*, *Noise Rate*, *Claps*, *Noise Filter*, *Cutoff*, *Resonance*; *Drive*, *K Vel. Sens.*, *Level*, *Pan*. Press and turn goes from one drum to the next |

The matrix and curves move every number of them but the keys, the choke groups, the claps and the velocity: `voice.drum1.pitch`, `voice.drum4.noise_rate`. CC 72 is the decay and CC 74 the noise, of all. Of the macros that every performance has, *Longer* is the decay and *Brighter* the noise.

The effects, the filter and the compressor are the TG's, so all drums have the same. For a drum with its own echo, play the same kit on a second TG with a range of keys.

## Its files

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/drums.lua`](lua/drums.lua) | the description, and the factory kits |
| [`tonegenerator.cpp`](tonegenerator.cpp) | which drum a key plays, and its sound. Notes and pedals are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`editor/layout.json`](editor/layout.json) | the order of the patch editor's panel |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/drums`](../../../tests/host/drums/) (with `RENDER=FILE.wav` the factory kits, each drum and a beat, to listen to), `SYNTH_CORE=drums tests/run-core.sh`.
