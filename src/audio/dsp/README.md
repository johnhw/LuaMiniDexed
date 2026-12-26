# The loops over samples

Add, scale, mix, ramp, interleave, convert, filter: the short loops that the mixer, the effects, the output and the synth
cores share. Each is written twice and gives the same.

| File | What |
|---|---|
| [`dsp.h`](dsp.h) | the only one to include: what each loop does, and which kind this build uses |
| [`portable.h`](portable.h) | in plain C++: the 32-bit Pis, the host, the browser |
| [`neon.h`](neon.h) | by hand, for a 64-bit Pi |
| [`selftest.h`](selftest.h) | both kinds against what they should give, at every short length and place in memory |
| [`compat/arm_math.h`](compat/arm_math.h) | the same loops by the names of ARM's library, which Synth_Dexed was written for |

A new loop goes in all of the first four. One that is not much faster by hand on a Pi does not belong in `neon.h`: measure it
([`notes/performance.md`](../../../notes/performance.md#the-loops-over-samples-25-december-2026), which also says why ARM's library went). The host test `dsp`
runs the plain ones, the in-kernel test `dsp` both. `make DSP_BACKEND=portable` builds a kernel without those by hand, to find a fault.
