# Our changes to other people's code

The submodules are never edited in place: each change is a diff here, put on when the kernel is built.
**[`notes/upstream_patches.md`](../../notes/upstream_patches.md) lists every one,** what it does and why, and how they are applied.

| Files | Of | Applied by |
|---|---|---|
| `circle-*.diff`, `hostap-*.diff`, `stdlib-*.diff` | Circle, its Wi-Fi's hostap, circle-stdlib | [`tools/circle-build.sh`](../../tools/circle-build.sh), in the order of their names |
| `synth-dexed-*.diff` | Synth_Dexed | [`apply-synth-dexed.sh`](apply-synth-dexed.sh), in the order of the list in [`core.mk`](../cores/dexed/core.mk) |
| `resid-*.diff`, `tsf-*.diff` | reSID, TinySoundFont | their cores' `core.mk`, with [`apply-patches.sh`](apply-patches.sh) |
| `luajit-baremetal.diff` | LuaJIT | [`LuaJIT.mk`](../LuaJIT.mk) |

The diffs of one submodule stack: each is against the tree with those before it. **When one changes, the submodule is reset and
all of them are put on again, so an edit there that is in no diff is lost.** A new diff gets its row in the note's table (the host test
`doclists` checks) and a host test, if the code can run on a computer. More traps: [`notes/agents.md`](../../notes/agents.md#patches), Patches.
