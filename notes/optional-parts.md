# Optional parts: what only some kernels have

> **Read it** before you add something to MiniDexed that the usual kernel shall not have, or change how [`src/ble/`](../src/ble/README.md), the first of them, is built in. A synth is not one: it is a [core](synthcores.md).
> **State:** built, with one part. Binding for the next.
> **In short:** a part is one folder of [`src/`](../src/README.md) with a `feature.mk`, and is in a kernel only if its name in capitals is 1 as it is built: `BLE=1`. Nothing else in `src/` names it but its settings, and one row of [`features.lua`](../src/lua/features.lua). Without it the kernel is what it was.

## When

An experiment, or what would encumber those who do not want it: a large submodule, a driver for few models, a licence to think about. Anything else is simply built in, with a setting.

## The folder

As it is in `src/ble/`, for a part called `NAME`:

| File | What |
|---|---|
| `feature.mk` | adds its objects to `OBJS`. Read only with `NAME=1`. If it is not for every Pi it looks at `$(MODEL)`, and takes itself out of `FEATURES` with a `$(warning)`. Include paths that only its files need are set for those files: `x.o x.d x.command: INCLUDE := ...` (the last is for [`tools/lint.sh`](../tools/lint.sh)) |
| `NAMEapi.h` | its natives, if it has any: `NAME_TYPES` and `NAME_FUNCTIONS(X)`, as in [`luaapi.h`](../src/lua_support/luaapi.h), which gets them by [`optionalapi.sh`](../src/optionalapi.sh) |
| `lua/` | its modules, built in with it. No name that another module has |
| `upstream/`, `patches/` | another's code, as a submodule, and our diffs with their `series` ([`upstream_patches.md`](upstream_patches.md)); `$(shell sh cores/apply-patches.sh ../NAME)` says `yes` once they are on |
| `README.md` | what each file is |

## The rest

1. **The Lua side** is a row of [`features.lua`](../src/lua/features.lua), and a module with any of `start(cfg)` (the boot, once the sound runs), `goodbye()` (before a reboot) and `console(commands)` (its commands). `start` looks at the setting: off is off, with nothing begun.
2. **Its settings** are rows of the [schema](../src/lua/configschema.lua) in every kernel, off by default, so that a file that has them is read everywhere. The row also says whether a lockdown and a safe boot turn it off (`needs`, `safe`). A kernel without the part says so, in the words of its row in `features.lua`.
3. **A submodule** gets `update = none` and `only = NAME` in [`.gitmodules`](../.gitmodules). Then `NAME=1 tools/submod.sh` fetches it, and no other clone or CI job does.
4. **Tests:** the host's, which are skipped without the submodule. The whole kernel's builds with `NAME=1` and puts the usual kernel back (`# Suite: none` at its top): a row of the full tranche ([`tests/tranches.txt`](../tests/tranches.txt)), as is the build for the models it is for.
5. **It runs beside the sound.** A fault ends the part, with a word in Problems, and never the synth. What two contexts touch is marked ([`coding.md`](coding.md#concurrency)).

`tools/lint.sh` looks at each part whose submodule is here, whatever is set. A build with other parts than the last compiles all of `src/` again (`.build-options`).
