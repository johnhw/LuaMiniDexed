# Where this is from

| | |
|---|---|
| The original | [Frodhes](https://github.com/leonardoMirabal/frodhes), by Leonardo Mirabal: an electric piano for small keyboards. "Frodhes" and its logo are its author's, and this is not it: it is not made or endorsed by them |
| Commit | `c57960d48cabfc34134bc138bebba65e8acb77e0`, 31 December 2026 |
| Licence | GPL-3.0-only, and so is this folder |
| Changed | on 1 January 2027, for LuaMiniDexed |

| Here | From |
|---|---|
| `epiano.c`, "The strike" | `firmware/src/rhodes.c`: the functions that still have their names (`rh_init`, `rh_load_pulse`, `rh_drv_level` ...), with the knobs given to them in place of global variables. `epiano_release`: `rh_events`, `rh_settle` |
| `epiano.c`, "The sound" | written anew in floats after `rh_voice_sub`, `rh_mode_f_t`, `rh_mode_p_t`, `rh_s4_e`, `rh_pickup`, `rh_hd_step`, `rh_noise`, `rh_chain` |
| the filters after the sum | `biquad` in `tools/gen_rhodes.py`, and the types in `docs/model/data/params.json` |
| `epiano_knobs` | `param_apply` in `firmware/src/params.c`, `firmware/gen/fx_tables.h` |
| `tables.h` | `firmware/gen/rhodes_tables.h`, `rh_tone_g.h`, `rh_drive_mk.h`, `rh_top.h`, by `tools/tables.py`: the numbers as they are. The original's own scripts, which make them from the physics (`tools/gen_rhodes.py` and others), did not come along |

## What is as it was

Each number that a strike works out, over all keys, types and velocities, to the last bit. At 44.1 kHz the sound differs from the original's (taken before its dither) by 50 to 75 dB below the note. `tests/host/epiano` in LuaMiniDexed holds it to both.

## What is not

| Changed | Why |
|---|---|
| floats in place of 32-bit integers, and any sample rate | the original's processor has no floats. Up to E5 the harmonics are the same to 0.3 dB from 22 to 768 kHz, most to 0.05; the top two octaves are up to 1 dB louder above 44.1 kHz, where the hammer's push has more samples, and softer at 22 |
| the pickup's curve is worked out, not read from a table | as quick in floats, and the table was of the same formula. The difference between two samples is written so that a soft low note keeps its precision |
| a bend over any distance | the original's was a short series, good near the key. A note is as loud wherever it is bent to |
| the gain goes from one block's value to the next | it stepped: a softer blow on a loud tine clicked |
| each note has its own knock and its own noise | the original shares one among the strikes of a block |
| a note never ends by a clock | it did, after some 20 s |

## Left out

The reed piano, the vibraphone and the marimba; the better quality (`HQ`), which has 8 MB of tables; the velocity map; the key's release velocity and the half pedal, which LuaMiniDexed has not; the pedal's own thud; the stereo spread; the dither; the choice
of voices, the event queue, the effects.
