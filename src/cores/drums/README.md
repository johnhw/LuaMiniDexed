# Drums (the core `drums`)

<!-- In the lists: a drum kit on one TG: up to sixteen computed drums, each on its own keys or struck with another; or one of them over the whole keyboard -->
A drum kit on one TG: up to sixteen computed drums, each on its own keys or struck with another as its layer, with no samples. Or one of them over the whole keyboard, as a bass or a tuned tom. In stereo.

**To play it:** a TG's menu → **Synth** → **Drums**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

Of the 12 kits, *Plain Kit* is the one to begin with. The last three play one drum over the whole keyboard: *Boom Bass*, *Tuned Toms* and *Tuned Metal*.

## What a drum is

- **A tone,** a sine, a triangle or a square, which begins higher (*Bend*) and falls to its pitch. That is a kick, a tom, the skin of a snare.
- **Its pitch is a note, or fixed in Hz** (*Fixed*, *Frequency*), and then no key, *Tune*, pitch bend or scale moves it. *Bend* does, at the stroke.
- **Each can be off** (*On*), as an operator. Its keys stay its own, and its layers sound: so a layer is heard alone.
- **A second sine moves it** (*Modulator*, *Ratio*), as a DX7's modulator moves its carrier, and dies away with the bend. So a drum can be struck metal, wood or a bell.
- **Noise,** white, of *metal* (six square waves out of tune, as the cymbals of old drum machines) or of a *cymbal* (twelve, and some white noise); struck up to six times close together for claps.
- **A filter** for all of it, which may begin higher or lower than its cutoff and move to it (*Sweep*).
- **A drive,** dense at the stroke and cleaner as the drum dies away; then its level and its side.

**Three decays,** for the pitch, the filter and the volume, each with a time, from 1 ms to 10 s, and a curve:

| Curve | The decay |
|---|---|
| -99 | holds, then drops |
| 0 | a straight line |
| 30 | a full body that ends soon: most kicks and snares here |
| 70 | as a string or a skin dies away |
| 99 | falls at once, with a long tail: the click of a kick's bend |

Tone Level, Noise Level and Modulator are a DX7's output levels, 0 to 99, 0.75 dB a step. A drum's *Level* is in dB.

## Layers

*Layer Of* makes a drum a part of another: struck with it, choked with it, and one note with it, whatever its own keys are. The factory kits have a click under the kick, wires under the snare and a stick on the hi-hats so. For a sound that hits harder, give it a layer of low-passed noise, 2 to 5 ms long, or one an octave lower.

## The keys

They are where General MIDI has them, so any drum pattern plays. The menus show a key by its name, as MIDI numbers do with middle C as C3: 36 is C1, 38 is D1, 42 is F#1.

| Drum | Keys | |
|---|---|---|
| 1 | 35, 36 | kick; its click is drum 9 |
| 2 | 37 to 40 | snare; its wires are drum 10 |
| 3 | 42 to 44 | closed hi-hat; its stick is drum 11. It ends the open one: both are in Choke Group 1 |
| 4 | 46 | open hi-hat; its stick is drum 12 |
| 5 | 41 to 50, but for those others begin at | toms, one drum whose pitch goes up with its keys; the stick is drum 13 |
| 6 | 39 | clap |
| 7 | 56 | cowbell |
| 8 | 49 to 59 | cymbals; their wash is drum 14 |
| 15, 16 | | free |

Where two drums have a key, the one that begins there (*Key*) plays, else the one with fewer keys. A key that no drum has plays the kit an octave or more away, so there are drums all over the keyboard. A drum struck again takes its own place.

## The menus

| Menu | What |
|---|---|
| Play | *kit*, or one drum, with its layers, over the whole keyboard: at the key's pitch, middle C as it is |
| Drum by Key | strike a key, and the menu goes to the drum that it plays |
| Keys End It | off: a drum sounds to its end, as drums do. On: only while its key is down |
| Tune, Decay, All Noise, Level | of all drums at once |
| Drums 1-4, 5-8, 9-12, 13-16 | the drums, by what they are now: *1 Kick*, *11 Layer of 3*, *15 Free*. A drum is called as General MIDI has most of its keys |
| a drum | *On*, *Key*, *Last Key*, *Layer Of*, *Choke Group*, *K Vel. Sens.*, and the pages below. Press and turn goes from one drum to the next, through all sixteen, in a page too |

| Page of a drum | What |
|---|---|
| Pitch | *Tone Level*, *Wave*, *Fixed*, *Pitch* and *Key Track*, or with *Fixed* on *Frequency*, *Bend*, *Bend Time*, *Bend Curve*, *Ratio*, *Modulator* |
| Noise | *Noise Level*, *Noise Kind*, *Claps* |
| Filter | *Filter*, *Cutoff*, *Resonance*, *Sweep*, *Sweep Time*, *Sweep Curve* |
| Volume | *Level*, *Time*, *Curve*, *Drive*, *Pan* |

The matrix and curves move every number of them but the keys, the layers, the choke groups, the claps and the velocity: `voice.drum1.pitch`, `voice.drum4.time`. CC 72 is the decay and CC 74 the noise, of all. Of the macros that every performance has, *Longer* is the decay and *Brighter* the noise.

The effects, the TG's filter and the compressor are the TG's, so all drums have the same. For a drum with its own echo, play the same kit on a second TG with a range of keys.

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed drums" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/drums.lua`](lua/drums.lua) | the description, and the factory kits |
| [`lua/drumkeys.lua`](lua/drumkeys.lua) | *Drum by Key* |
| [`tonegenerator.cpp`](tonegenerator.cpp) | which drum a key plays, and its sound. Notes and pedals are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`editor/layout.json`](editor/layout.json) | the order of the patch editor's panel |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/drums`](../../../tests/host/drums/) (with `RENDER=FILE.wav` the factory kits, each drum and a beat, to listen to), `SYNTH_CORE=drums tests/run-core.sh`.
