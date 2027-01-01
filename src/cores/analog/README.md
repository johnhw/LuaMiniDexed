# Analogue (the core `analog`)

<!-- In the lists: two oscillators and a filter for each note, as analogue synths have them, with a DX7's envelopes, and one oscillator that moves the other as its operators do -->
Two oscillators and a filter for each note, as analogue synths have them, on a DX7's frame: its envelopes of four rates and levels, its scaling by key and velocity, its LFO,
and one oscillator that can move the other as its operators do. All of it is our own code.

**To play it:** a TG's menu → **Synth** → **Analogue**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

A TG plays up to 32 notes. After them come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)).

## A voice

| Menu | What |
|---|---|
| Osc 1, Osc 2 | **Wave**: sine, triangle, saw, pulse. **Width**, 50% is plain: of a pulse, how long it is up; of a triangle, how long it rises (1 and 99 are saws). A sine and a saw have none |
| | **Stack**: up to seven of the wave at once, **Spread** cents to each side at the most. As loud as one |
| | **Level**: -48 dB is silent, though it still moves the other. **Key Track** off: every key plays it as middle C does |
| Sub | a sine or a square one or two octaves below Osc 1, in the middle: the bottom of a sound whose two oscillators are busy |
| Osc 2 to 1 | how far the second moves the first's phase, 0 to 99 as a DX7 modulator's output level. Two sines are two operators; a saw moved by a sine is no synth's in particular |
| Sync | each cycle of the second starts the first again. Move Osc 1's Coarse for the sound of it |
| Ring, Noise | the two multiplied; and noise: -48 dB is none of it |
| Osc Key Sync | each note starts its waves at the same place, as the DX7's: every attack alike. Off: anywhere |
| Drift | how far out of tune each oscillator of each note may be, another way each time |
| Coarse, Fine, Level | of all |
| Stereo Width | 0: mono. Above it the waves of a stack, or the two oscillators, go to both sides, the noise too, and each side has its own filter. That costs some 70 % more a note. Nothing is lost in mono |
| Note Filter | off, low (12 or 24 dB an octave), band or high; the cutoff as a key's number (60 is middle C's frequency); **Resonance**, which sings by itself from about 92, in tune if Key Track is 100%; **Drive**, how hard the filter is played: denser, and with less resonance; **Bass**, how much of the bass that a resonance takes away is given back (low filters; 0: as some old synths, thin); how far it follows the key and the velocity |
| Envelope, Pitch EG, LFO 1 | a DX7 operator's, as the pad has them ([`pad`](../pad/README.md#a-voice)) |
| EG 1 and 2, LFO 2, Routes (1 to 8) | what moves each note by itself. **The filter's envelope is a route:** EG 1 to `filter.cutoff`, as in most of the factory voices ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

The mod wheel gives vibrato; any controller can give that, a tremolo (*Level*, by A Mod Sens.) or open the filter.
CC 74 is the cutoff, 71 the resonance, 73 the attack and 72 the release.

## How a sound is made

| Sound | How |
|---|---|
| a bass that bites | a saw, Coarse -12, Cutoff about 50, EG 1 to `filter.cutoff` by 40 and more, quick to fall |
| a dense chord | Stack 7, Spread about 20, the filter nearly open, Stereo Width 90 |
| a thick bass | a saw with a Stack of 3, Sub a square, Drive about 50 |
| strings | a pulse, LFO 2 to `osc1.width`, slow; a saw beside it; the Envelope's Rate 1 about 50 |
| an electric piano, a bell | two sines, Osc 2's Level at -48, Osc 2 to 1 about 60, EG 1 to `mod`; a bell with Osc 2's Coarse at no whole interval |
| a whistle | Osc 1 at -30 dB, Resonance 99, Key Track 100% |

## How it sounds, and what it costs

What is beside a wave's harmonics is 80 dB and more below them in the bass, 60 in the middle and 53 to 60 on the highest keys (a saw, a pulse, with sync too); a sine and a triangle have 85 to 98. `engine.oversampling` above 2 makes it less.
On a Pi 4 a note in mono takes 3.3 to 5.4 us a block, as a pad's or a SID's; with a Stereo Width 6.4 to 10, Seven Saws 14. 512 notes at once fit in mono; of the wide voices about half as many at a time are a safe number. Why it is made so: [`notes/engines.md`](../../../notes/engines.md#the-analogue-synth-srccoresanalog).

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed analog" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/analog.lua`](lua/analog.lua) | the description, and the factory voices |
| [`voices.h`](voices.h) | four notes side by side: the oscillators and the filter |
| [`tonegenerator`](tonegenerator.h) | what moves each note, and a TG's notes four at a time |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`editor/layout.json`](editor/layout.json) | the order of its panel in the patch editor |

Tests: [`tests/host/analog`](../../../tests/host/analog/), `SYNTH_CORE=analog tests/run-core.sh --host`. To hear it: `tools/hear/hear.sh analog`.
