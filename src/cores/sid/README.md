# SID (the core `sid`)

<!-- In the lists: the C64's sound chip (reSID), a whole one for each note -->
The C64's sound chip, by reSID 0.16 (Dag Lem) with three patches of ours
([`notes/upstream_patches.md`](../../../notes/upstream_patches.md)).

**To play it:** a TG's menu → **Synth** → **SID**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

**Each note has a whole chip:** three oscillators, each with a wave and an envelope, and one filter.
A TG plays up to 16 notes.

## A voice

| Menu | What |
|---|---|
| Osc 1 to 3 | the wave (triangle, saw, pulse, noise, and the chip's combined ones), the pulse's width (0 to 4095; 2048 is a square), pitch, the envelope with the chip's 16 steps (0 to 15), and whether it goes through the filter (*Filtered*) |
| | **Sync**: started again by each cycle of the oscillator before it. **Ring Mod**: a triangle turned over by it. Before Osc 1 is Osc 3 |
| | **Wave Off** is silent, but still synchronizes and rings the next |
| Chip Filter | cutoff (0 to 2047), resonance (0 to 15), and lowpass, bandpass and highpass, any together (low and high: a notch) |
| Coarse, Fine, Velocity | the pitch of all three; how much softer a soft note is (half way it does less than on the sampler or in `retro`; at 99 the same) |
| EG 1 and 2, LFO 1 and 2, Routes (1 to 8) | what moves each note by itself: the pitch, all of it or an oscillator's, the pulses' width, the cutoff and resonance ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

The chip has no such envelopes, LFOs or velocity: a C64's program did that. They are ours, and so are notes above 4 kHz.

**Chip**, in the TG's menu, stays whatever the voice: `6581`, the first, with a filter that is dark, uneven and a
little different in every C64, and a thump in each note; or `8580`, clean. The same cutoff is another
frequency on each. A voice does not say which it was made for.

After the chips come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)): three more kinds of filter, which are no SID's.

The mod wheel gives vibrato. Any controller can be set to open the filter instead (Modulation, Cutoff). CC 74 is the cutoff, and 71 the resonance.
The width, the tuning, the filter and an LFO's rate can be moved at audio rate by curves and the
modulation matrix (`voice.osc1.width`, `voice.filter.cutoff`).

## How it sounds, and what it costs

The chip runs at 960 kHz (a C64's: 985), ten cycles to a sample at 96 kHz, and one filter a TG brings
that down to 48 ([`audio/halfband.h`](../../audio/halfband.h)). With `engine.oversampling` at 4 or more it is five cycles at 192 kHz, and what is
beside a high saw's harmonics is 12 dB lower. More would need fewer cycles than keep the chip's speed. `engine.type` does nothing here.
What is not modelled: the distortion of the 6581's filter. Times: [`notes/engines.md`](../../../notes/engines.md).

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed sid" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

[`lua/sid.lua`](lua/sid.lua) is the description, and the 16 factory voices; [`params.h`](params.h) its parameters' numbers and names for the C++, made of the Lua at each build; [`core.mk`](core.mk) what to compile, with our changes to reSID. [`editor/`](editor/) is the patch editor's part: its panel's order ([`layout.json`](editor/layout.json)) and the filter's curve ([`code.js`](editor/code.js)), for which [`coreapi.cpp`](coreapi.cpp) gives a cutoff in Hz. [`tonegenerator.cpp`](tonegenerator.cpp) has the sound: the voice into the chip's
registers once a block of 64 samples, and the sum. Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)).
Tests: [`tests/host/sid`](../../../tests/host/sid/), `SYNTH_CORE=sid tests/run-core.sh` ([`tests/core-sid.sh`](../../../tests/core-sid.sh)).
