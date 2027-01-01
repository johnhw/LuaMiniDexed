# The DX7 (the core `dexed`)

<!-- In the lists: the DX7's engine (Synth_Dexed), with all that was added to it -->
The DX7, and what a TG plays unless you choose another synth.

| To | Read |
|---|---|
| choose, load and keep voices | [Voices](../../../docs/configuring.md#voices), [The library](../../../docs/configuring.md#the-library) |
| edit one from the front panel, or in a browser | [The menus](../../../docs/configuring.md#the-menus), [the patch editor](../../../docs/patch_editor.md) |
| go further than a DX7: other waves, TX81Z frequencies, algorithms of your own | [Operator waves](../../../docs/configuring.md#operator-waves), [Beyond the DX7](../../../docs/configuring.md#beyond-the-dx7) |
| exchange voices with a real one | [With a real DX7](../../../docs/configuring.md#with-a-real-dx7) |

The rest of this page is for developers.

## The engine

It is Synth_Dexed, our own copy with what is ours in it ([`synth_dexed/`](synth_dexed/README.md)),
and what was added to it ([`notes/synth.md`](../../../notes/synth.md), [`notes/waves.md`](../../../notes/waves.md)).

| File | What |
|---|---|
| `tonegenerator.*` | a TG: a `Dexed` behind the TG's event queue, its voice's bytes, its compressor four at once |
| `coreapi.*`, [`coretest.cpp`](coretest.cpp) | the natives: voices, operators, wave tables, algorithms, key curves; the benches |
| [`coreparams.h`](coreparams.h) | its settings of a TG that are among the host's, a row each |
| `fm_fast.*`, [`fm_fast_loops.py`](fm_fast_loops.py) | the quick path for the DX7's algorithms ([`notes/performance.md`](../../../notes/performance.md)) |

## Its Lua modules

`core` is the description, as every core has one ([`../README.md`](../README.md)), and `dx7` the parts that are not data. Their
form is lua-1.6's in all that leaves the Pi: names, files, banks, SysEx, and what scripts call. Scripts may use the
modules marked **S**.

A TG's voice is Lua's (`dx7store`): the DX7's 156 bytes and the operators' extension. The engine is told of each
change and not asked, so whatever changes a voice goes through `synth`: a script that calls the natives
(`md_tg_voice_write`, `md_tg_op_ext_set`) is heard, but not saved. The test `dx7store` compares the two after anything that
can be done to a voice.

| Module | What it does |
|---|---|
| [`dexed`](lua/dexed.lua) | the description: the voice's 214 parameters, the TG's own, what a curve moves |
| [`dx7`](lua/dx7.lua) | what is not data: a voice in a performance file, the list of the waves, and which module has each other part |
| [`dx7store`](lua/dx7store.lua) | what a voice is: its bytes, a parameter's place in them, and the engine told of a change |
| [`dx7voice`](lua/dx7voice.lua) | the voice banks, and what scripts have in `synth`: a voice as bytes, waves, key curves, SysEx as bytes |
| [`dx7sysex`](lua/dx7sysex.lua) | Yamaha's voice, bank and parameter SysEx, the TX816's, the operators' extension's (in `midi`) |
| [`dx7library`](lua/dx7library.lua) | which voices are in a library's file, and one of them (`library`) |
| [`dx7menus`](lua/dx7menus.lua) | how the voice's values show (in `menu/layout`) |
| [`patch`](lua/patch.lua) **S** | DX7 voices as Lua tables, and back to the DX7's bytes |
| [`voices`](lua/voices.lua) **S** | DX7 voice banks (`.syx`) on the card, and the voice layout |
| [`voices_rom`](lua/voices_rom.lua) | The built-in voice bank (ROM1A), unpacked |
| [`waves`](lua/waves.lua) **S** | The operators' waves and their harmonic tables |
| [`algorithms`](lua/algorithms.lua) **S** | FM algorithms of a script's own (33-128) |
| [`tx81z`](lua/tx81z.lua) | An operator's TX81Z frequency, and the DX7 frequency nearest it |
| [`dx7swap`](lua/dx7swap.lua) | voices and banks to a real DX7 and from one, from a TG's menu (DX7 Exchange) |
