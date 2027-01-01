# The synth core `square`

<!-- In the lists: a pulse wave with one envelope: the least that is a whole synth -->
A pulse wave with one envelope a note: the least that is a whole synth core. It is here to show that a core can be put in the
DX7's place. A new one begins from much the same, [`tools/new-core/`](../../../tools/new-core/) ([`quickstart.md`](../quickstart.md) has the steps). It is a draft.

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/square.lua`](lua/square.lua) | what it is: five parameters, five factory voices |
| [`tonegenerator`](tonegenerator.h) | a TG: the notes, pedals and glides are [`tgnotes.h`](../../audio/tgnotes.h)'s, the wave and the envelope its own |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |

Keep it small: what a new core does not need does not go here. It is the one core whose TG has no filter and compressor (`tone = false`), by the user's word. `SYNTH_CORE=square tests/run-core.sh` tries it in QEMU, with
[`tests/core-square.sh`](../../../tests/core-square.sh); the host test `cores` checks its pitch, envelope and pedals.
