# The core `dexed`

The DX7's engine: Synth_Dexed (a submodule, with the patches in `src/patches/synth-dexed-*.diff`),
and what was added to it (`notes/synth.md`, `notes/waves.md`).

| File | What |
|---|---|
| `tonegenerator.*` | a TG: a `Dexed` behind the TG's event queue, its voice's bytes, its compressor four at once |
| `coreapi.*`, `coretest.cpp` | the natives: voices, operators, wave tables, algorithms, key curves; the benches |
| `fm_fast.*`, `fm_fast_loops.py` | the quick path for the DX7's algorithms (`notes/performance.md`) |

## Its Lua modules

`core` is what the host uses (`../README.md`). The others are the DX7's own, and scripts may use
those marked **S**.

| Module | What it does |
|---|---|
| `core` | the core, for the rest of the Lua: its settings, and its parts in the host's modules |
| `dx7voice` | the voice of each TG: loading, changing, parameters by path, banks, key curves (in `synth`) |
| `dx7sysex` | Yamaha's voice, bank and parameter SysEx, the TX816's, the operators' extension's (in `midi`) |
| `dx7menus` | the voice editor's menus, and the filter's, overdrive's and compressor's (in `menu/layout`) |
| `dx7targets` | the voice's parameters, and operators' amounts and levels, as targets (in `targets`) |
| `patch` **S** | DX7 voices as Lua tables, and back to the DX7's bytes |
| `voices` **S** | DX7 voice banks (`.syx`) on the card, and the voice layout |
| `voices_rom` | The built-in voice bank (ROM1A), unpacked |
| `waves` **S** | The operators' waves and their harmonic tables |
| `algorithms` **S** | FM algorithms of a script's own (33-128) |
| `tx81z` | An operator's TX81Z frequency, and the DX7 frequency nearest it |
