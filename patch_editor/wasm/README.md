# The sound engine for the browser

Compiles the Pi's own sound code to WebAssembly, so that the patch editor sounds as the Pi does. The result is
[`engine.wasm`](../site/engine.wasm) and [`engine.mjs`](../site/engine.mjs), which are committed.

| File | What |
|---|---|
| [`build.sh`](build.sh) | the build, with Emscripten, from `src/`: the DX7's core with its engine, the other synths that the editor has, the engine and the effects. It makes the Help tab too |
| [`built-from`](built-from) | what the engine was built from: the SHA-256 of each file, written by the build |
| [`coremk.sh`](coremk.sh) | what each other synth core compiles, by its `core.mk` |
| [`engine.cpp`](engine.cpp) | the C functions that JavaScript calls (`ed_...`): values passed through, nothing decided. Any synth core's voice, by its parameters' numbers |
| [`core_dexed.cpp`](core_dexed.cpp) | the same for what is the DX7's: voices, operators, wave tables, algorithms, envelopes |
| [`engine.h`](engine.h) | what the two share |
| [`shim/`](shim/) | stand-ins for the little of Circle that the sound code uses ([`spinlock.h`](shim/circle/spinlock.h), [`synchronize.h`](shim/circle/synchronize.h), [`timer.h`](shim/circle/timer.h), [`types.h`](shim/circle/types.h)), for the settings' limits ([`config_wasm.h`](shim/config_wasm.h), which has GCC's shuffles for Clang too), and, in `shim/cores/`, for what a synth core's natives use of the host: its large memory ([`arena.h`](shim/cores/arena.h)), the card, on which no file opens ([`ff.h`](shim/cores/fatfs/ff.h)), and Lua's side ([`luaapi.h`](shim/cores/luaapi.h), [`minidexed.h`](shim/cores/minidexed.h)) |

- **Build again** after a change to the sound, run the [tests](../tests/README.md), and commit the two files and [`built-from`](built-from). The
  tests say when it is due.
- TGs, operators and effects count from 0 here, from 1 in the Pi's Lua.
- If the shared code needs something new of Circle, it belongs outside the engine, not in the shim
  ([`synthengine.h`](../../src/core/synthengine.h) says so at its top).
