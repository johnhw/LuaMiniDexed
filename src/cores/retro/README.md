# Retro (the core `retro`)

<!-- In the lists: what the old sound chips had in common: pulse, triangle and saw with a width, shift-register noise, coarse steps -->
What the sound chips of the old home computers, consoles and arcade machines had in common, and none of them in particular: square,
triangle and saw, a shift register's noise, and their coarse steps. No filter in the voice, and no samples. All of it is our own code. For the C64's chip, with its filter, there is [`sid`](../sid/README.md). **A draft:** its voices may still change.

**To play it:** a TG's menu → **Synth** → **Retro**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

A TG plays up to 32 notes, each with two oscillators and an envelope. After them come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)): no chip had those, and they are off until you turn them on.

## A voice

| Menu | What |
|---|---|
| Osc 1, Osc 2 | **Wave**: pulse, triangle, saw; and three noises: *noise* without a pitch, *metal*, the same 127 steps over and over, *buzz*, 15 of them. Those two are in tune |
| | **Width**, 50% is plain. Of a pulse, how long it is up (12, 25 and 50 are the usual ones; 6 a thin buzz). Of a triangle, how long it rises: 1 and 99 are saws. Of a saw, how far from it a second saw is: towards 1 and 99 it goes up an octave. Moved, each gives what is known as PWM. A noise has none |
| | **Key Track** off: every key plays it as middle C does, for a noise in a drum. **Level**: -48 dB is silent |
| Osc 1 to 2 | what each cycle of the first does to the second. *Sync* starts it again. *Ring* turns it over while the first's pulse would be down (its width says how long that is), and *gate* silences it there. Osc 1 can be off, and still does it |
| Bits | the steps of the triangle, the saw and the envelope: 4 is 16 of them, as most chips had; 1 is on or off; 0 is smooth |
| Frames | how many times a second the envelopes, LFOs, routes and the wheel take effect. A game did that once for each picture, 50 or 60 times. 0 is smooth. Keys, the bend and glides are always at once |
| Coarse, Fine, Level, Velocity | of both |
| Envelope | attack, decay, sustain, release, 1 ms to 30 s |
| EG 1 and 2, LFO 1 and 2, Routes (1 to 8) | what moves each note by itself ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

The mod wheel gives vibrato; any controller can move the width instead (Modulation, Width), and CC 74 does.

## How a sound is made

| Sound | How |
|---|---|
| a bass drum, a tom | a triangle, EG 1 to `coarse`: a fall of 40 semitones, or 17 |
| a snare | noise, and a triangle that EG 1 soon silences (`osc1.level`) |
| a hi-hat | *metal* and *noise*, two octaves up and more, a short decay |
| a coin | Frames at 13, and EG 1 with an attack of 41 to `coarse`, 5: the second look, 77 ms on, finds it at the top |
| a jump, a zap | an EG with an attack and a sustain of 99 to `coarse`, up or down |
| a buzzing bass | Osc 2 a triangle of width 1 with 4 bits, *gate*, and some cents of `fine` between the two |
| an echo's or a chorus's thickness | two pulses, 5 to 10 cents apart |

Arpeggios and tunes are not the synth's. A script plays them: [`chiptune.lua`](../../../examples/scripts/chiptune.lua), or your own ([`docs/using_lua.md`](../../../docs/using_lua.md)).

## How it sounds, and what it costs

There is next to nothing beside a wave's harmonics: about 90 dB below them at 48 kHz, with any bits and link, and as the width moves; at the worst, the thinnest pulse and a noise in sync on high keys, 74. The square of [`square`](../square/README.md) has 36 dB, and needs
`engine.oversampling` at 8 for the same. So oversampling is not needed here. Pitch is right to a thousandth of a cent. A noise makes 128,000 steps a second at the most: *metal* above B5 plays an octave lower.
Why it is made so, and times: [`notes/engines.md`](../../../notes/engines.md#retro-srccoresretro).

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed retro" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/retro.lua`](lua/retro.lua) | the description, and the 32 factory voices |
| [`chiposc`](chiposc.h) | an oscillator: straight lines, and the table that rounds their steps and corners |
| [`tonegenerator`](tonegenerator.h) | a TG's notes: envelope, frames, the two oscillators' levels |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |

Tests: [`tests/host/retro`](../../../tests/host/retro/), `SYNTH_CORE=retro tests/run-core.sh --host`. To hear it: `tools/hear/hear.sh retro`.
