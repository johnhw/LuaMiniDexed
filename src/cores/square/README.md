# The synth core `square`

A pulse wave with one envelope a note: the least that is a whole synth core. It is here to show that a core can be put in the
DX7's place, and **to copy for a new one** ([`src/cores/README.md`](../README.md) has the steps). It is a draft.

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/core.lua`](lua/core.lua) | what it is: five parameters, five factory voices |
| [`tonegenerator`](tonegenerator.h) | a TG: the notes, pedals and glides are [`tgnotes.h`](../../audio/tgnotes.h)'s, the wave and the envelope its own |

Keep it small: what a new core does not need does not go here. `SYNTH_CORE=square tests/run-core.sh` tries it in QEMU, with
[`tests/core-square.sh`](../../../tests/core-square.sh); the host test `cores` checks its pitch, envelope and pedals.
