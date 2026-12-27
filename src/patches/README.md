# Our changes to other people's code

The submodules are never edited in place: each change is a diff here, put on when the kernel is built. It begins with its reason, as a commit does.
**[`notes/upstream_patches.md`](../../notes/upstream_patches.md) lists every one,** and how they are applied.

| Files | Of | Applied by |
|---|---|---|
| `circle-*.diff`, `hostap-*.diff`, `stdlib-*.diff` | Circle, its Wi-Fi's hostap, circle-stdlib | [`tools/patches.sh`](../../tools/patches.sh), in the order of `series` |
| `luajit-baremetal.diff` | LuaJIT | [`LuaJIT.mk`](../LuaJIT.mk) |

The synth cores' submodules and the diffs to them are in the cores' own folders ([`cores/README.md`](../cores/README.md)).

The diffs of one submodule stack: each is against the tree with those before it. **To change one, `tools/patches.sh out`:** a commit for each, on a branch in the submodule; `in` makes
them diffs again. When one changes, the submodule is reset and all of them are put on again, so an edit there that is in no diff is lost. A new diff gets its row in the note's table (the host test
`doclists` checks) and a host test, if the code can run on a computer. More traps: [`notes/agents.md`](../../notes/agents.md#patches), Patches.
