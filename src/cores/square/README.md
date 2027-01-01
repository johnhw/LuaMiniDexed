# Pulse Wave (the core `square`)

<!-- In the lists: a pulse wave with one envelope: the least that is a whole synth -->
A pulse wave with one envelope a note: a plain, small synth, up to 64 notes a TG. **A draft:** its voices may still change.

**To play it:** a TG's menu → **Synth** → **Pulse Wave**. It has five voices: *Square*, *Pulse*, *Organ*, *Pluck* and *Pad*. Under **Edit Voice** are *Attack*, *Decay*, *Sustain* and *Release* (0 to 99), and *Width* (1 to 99 %; 50 is a square).
It is the one synth whose TG has no filter and no compressor. For more of this kind there is [Retro](../retro/README.md).

## For developers

It is the least that is a whole synth core, and is here to show that one can be put in the DX7's place. A new one begins from much the same, [`tools/new-core/`](../../../tools/new-core/) ([`quickstart.md`](../quickstart.md) has the steps).

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/square.lua`](lua/square.lua) | what it is: five parameters, five factory voices |
| [`tonegenerator`](tonegenerator.h) | a TG: the notes, pedals and glides are [`tgnotes.h`](../../audio/tgnotes.h)'s, the wave and the envelope its own |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |

Keep it small: what a new core does not need does not go here. Its TG has no filter and compressor (`tone = false`) by choice. `SYNTH_CORE=square tests/run-core.sh` tries it in QEMU, with
[`tests/core-square.sh`](../../../tests/core-square.sh); the host test `cores` checks its pitch, envelope and pedals.
