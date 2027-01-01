# Electric Piano (the core `epiano`)

<!-- In the lists: an electric piano, by a physical model of its tines and pickups (after Frodhes). A kernel with it is under the GPL version 3 only -->
An electric piano, by a physical model: for each note a hammer sets a tine and its tone bar ringing, and the tine moves before a magnetic pickup, whose curve makes the bark. No samples.
It is based on [Frodhes](https://github.com/leonardoMirabal/frodhes) by Leonardo Mirabal, whose strikes it takes as they are ([`engine/PROVENANCE.md`](engine/PROVENANCE.md)). **A draft:** its voices may still change.

**To play it:** a TG's menu → **Synth** → **Electric Piano**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

A TG plays up to 64 notes. After them come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)): a little overdrive is an amplifier turned up, and the reverb and the delay are the room.

## A voice

| Menu | What |
|---|---|
| Type | **stage**: a stage piano, straight from its pickups. **suitcase**: with its own amplifier and cabinet, rounder. **felt**: an early one with soft hammers. **bell**: one set up to ring |
| Tone | where the tine rests before its pickup: round, with the fundamental; to bright, with the octave above |
| Bark | how near the pickup is: how much a hard note growls |
| Bell | the tine's own overtones as it is struck |
| Hammer | its tip, soft to hard |
| Touch | full: soft notes are very soft, as on the instrument. Light: less so |
| Decay, Release | how long a held note rings, and how long once the felt is on it |
| Noise | the hammer's thunk (the stage piano has none) and the felt as it lands |
| Coarse, Fine, Level | Coarse plays the tine of another key, it does not tune this one up |
| EG 1 and 2, LFO 1 and 2, Routes (1 to 8) | what moves each note by itself ([configuring.md](../../../docs/configuring.md#what-moves-each-note)). A tremolo is LFO 1 to `level` |

Tone, Bark, Bell, Hammer, Decay and Release are 0 on the instrument as it is, and go from -100 to 100; Noise goes from 0 to 100. **They, and the Noise, are read as a note is struck,** by a route too: turn a knob, and the next note has it, while those that sound go on as they are. The pitch and the level move at once.

**A key has one tine.** Struck again while it rings, under the pedal, the blow comes upon what still swings, as on the instrument: it is not a second note. If a knob was turned in between, it is.

The mod wheel gives vibrato, which no such piano had. CC 74 is the tone, 71 the bark and 72 the release.

## What it costs

On a Pi 4 a note takes 1.5 us a block of 64 samples, little more than a DX7's. 1,024 notes at once took 1.3 ms of the 2.7 there are.

## Its licence

[`engine/`](engine/) is under version 3 of the GPL alone, not "or later" as our own code is, and so is a kernel that has this core.

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed epiano" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/epiano.lua`](lua/epiano.lua) | the description, and the factory voices |
| [`engine/`](engine/README.md) | the model of one note, and what comes after them all: it stands alone |
| [`tonegenerator`](tonegenerator.h) | a TG of it |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`editor/layout.json`](editor/layout.json) | the order of its panel in the patch editor |

Tests: [`tests/host/epiano`](../../../tests/host/epiano/), `SYNTH_CORE=epiano tests/run-core.sh --host`. To hear it: `tools/hear/hear.sh epiano`.
