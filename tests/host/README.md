# The host tests

What can be checked on a computer, with no kernel and no emulator: the sound measured, the drivers against a simulated device, the
Lua modules with their natives stubbed, the tools, and whether the documents are current. They take minutes, one alone seconds; `tests/test.sh` runs them, the longer ones in the medium tranche.
**[`tests/README.md`](../README.md#host-tests) lists them,** with what each checks.

```
tests/host/run.sh                 # all
tests/host/run.sh waves eq        # these
```

## How the folder works

- **A test is one script:** `NAME.sh` here, or `NAME/NAME-test.sh` with its program and data beside it. [`run.sh`](run.sh) finds both; a file in `.lua` or
  `.txt` beside a script is that test's.
- **It says how it went by its exit status:** 0 passed, 77 cannot run here (a submodule is missing), anything else failed.
- [`lib.sh`](lib.sh) is sourced first by the tests in folders: paths, a work folder that is removed after, and the submodules with our patches on.
- [`luajit.sh`](luajit.sh) finds a LuaJIT for those that run Lua.
- **Circle is stood in for.** The common stubs are in [`tools/render/hostinc/`](../../tools/render/hostinc/). A test that needs more has an `inc/` of its own, which comes first on the
  include path: a fake pin, bus, timer or USB controller that notes what is done to it. Tests of our patches take Circle's committed files and put the diffs on a copy.

- **Two tests run all of the Lua over a made-up Pi,** each its own way: [`menus/world.lua`](menus/world.lua), [`perfs/world.lua`](perfs/world.lua) (`saves` too). What
  is so of any Pi they share: [`world/natives.lua`](world/natives.lua), and [`world/api.cpp`](world/api.cpp), which prints it from the C++.

## To add one

Copy the nearest: [`eq/`](eq/) for sound, [`hd44780/`](hd44780/) for a driver, [`i2c.sh`](i2c.sh) with [`i2c.lua`](i2c.lua) for a Lua module. The steps, and the table it
goes in, are in [`tests/README.md`](../README.md#adding-a-test). Put the fault back once and see it fail: many here passed on the broken code at first.
A test of random input takes its seed from a fixed number, so that a failure comes again.

GitHub runs them too, for `main` and each pull request ([`build.yml`](../../.github/workflows/build.yml)).
