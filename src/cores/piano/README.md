# The core `piano`

<!-- In the lists: a piano, by a model of its strings, as an experiment -->
A piano by a model of its strings, with no samples. An experiment: for a piano to play seriously, a good soundfont in the [`sampler`](../sampler/README.md) is closer to the real thing. This one
weighs 20 KB, and can be a piano that nobody has built. **A draft:** its voices may still change.

```
SYNTH_CORE="dexed piano" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

## A voice

| Menu | What |
|---|---|
| Hammer | its felt, from soft and dull to hard and bright. A soft blow is duller by itself |
| Touch | how much softer a soft note is; at 0 it is only duller |
| Soundboard, Ring | how long the knock on the board lasts; how much the board goes on and feeds the strings, as with the pedal down |
| String Detune | a key has two strings: 10 a tuned piano, 70 a bar room's |
| Stiffness | how sharp the high partials are: 0 a harp, 28 a piano, 100 iron bars |
| Decay, Release | how long a held note rings, and one that the damper is on |
| Coarse, Fine, Level | Coarse is another key's strings |
| EG 1 and 2, LFO 1 and 2, Routes (1 to 8) | what moves each note by itself ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

All but the pitch and the level are read as a note is struck; one that sounds goes on as it is. The scale, the bend, glides and the pedals do what they do on the other synths. Half a pedal and strings that sound
along with others are not modelled.

## How it works

"Commuted" synthesis (Julius Smith, Scott Van Duyne): what the soundboard does to the strings' sound can as well be done before them. So a knock on the board, a noise that dies away in a third of a second, goes through
the hammer (four one-pole filters) into two strings (a delay and three allpasses each), which share a bridge (a filter). The two are a little out of tune, so they go apart, and a note dies away fast at first and then slowly,
as a piano's does.

The design and the tables, key by key, are those of *A commuted WaveGuide piano* by Romain Michon, in [Faust](https://github.com/grame-cncm/faust/blob/master-dev/examples/physicalModeling/faust-stk/piano.dsp) (read on 1 January 2027), after the piano of the
[Synthesis ToolKit](https://github.com/thestk/stk) by Perry Cook and Gary Scavone, whose licence it has ([`LICENSE`](LICENSE), in the manner of MIT). The code is ours. What is different:

- **Each key has a noise of its own, always the same,** chosen of 200 for even partials, and a level that makes it as loud as its neighbours ([`voicing.h`](voicing.h), made by [`voicing.sh`](../../../tests/host/piano/voicing.sh)). With any noise, as in the original,
  partials were missing at random, and the same key differed from blow to blow. **After any change to the sound run it again;** the host test says when.
- **The strings play the top 21 keys too.** The original has other filters there, which as written there were 30 dB too soft.
- **Velocity** reaches the hammer, as in the ToolKit's and not in Faust's; how loud a note is depends on Touch alone.
- The delays are read between two samples by a cubic, not a line, which took the high partials away by a different amount for each key.
- The tables are for 48 kHz; at other rates the filters are moved to match.

## Its files

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/piano.lua`](lua/piano.lua) | the description, and the factory voices |
| [`tonegenerator.cpp`](tonegenerator.cpp) | the sound. Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`tables.h`](tables.h), [`voicing.h`](voicing.h) | the strings and hammers, key by key; each key's noise and level (made by [`voicing.sh`](../../../tests/host/piano/voicing.sh), in three minutes) |
| [`editor/layout.json`](editor/layout.json) | the order of the patch editor's panel |

Test: [`tests/host/piano`](../../../tests/host/piano/). To listen: `tools/hear/hear.sh piano`.
