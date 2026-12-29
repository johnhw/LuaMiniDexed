- Read `notes/agents.md` first (the rules, the working loop, the traps), then the row for your change in `notes/README.md`, the index of the notes. In a hurry: its part "With one minute".
- What is true of this site alone (the test Pi's address and logins, other machines, folders) is in `notes-local/site.md`. It is not in git: look in the main working tree, not in a clone. If it is not there, you have no Pi to test on: say so, do not guess an address.

- We are working on LuaMiniDexed, a MiniDexed in which LuaJIT does all that is not audio.
- The split is built (`notes/design.md`), and stays: all UI, inputs, MIDI processing and configuration are Lua scripts; audio processing and anything running at audio rate is C++.
- The goal is small, simple, fast, and configurable. The Lua scripts should be easy to read and modify, and can be loaded from the SD card or by MIDI SysEx at runtime.
- If abstraction is needed, we use LuaJIT's FFI to call C++ functions from Lua. Shims for access to hardware are simple, and generic where possible.
- The system is easy to configure, both at startup and at runtime: fixed parameters should be avoided unless they are absolutely necessary.

- After each well-defined change, test and commit. Commit regularly, with the code in a working state at all times. You do not need to ask permission to commit. Never push, and never publish a release: the user does.
- One job, one clone, one kernel, and that clone's own tools (`notes/agents.md`, Clones and kernels). Check which kernel the Pi runs before you believe a test.
- The test Pi: Claude may always overwrite anything on its SD card (kernels, settings, performances, voice banks, scripts, any other file) without asking. Back up what will be needed again first, and keep it reachable on the network.
- Before writing code, read the coding standard, `notes/coding.md`, and follow it.
- Testing (standing instruction, 2026-12-27): four disjoint tranches, run by `tests/test.sh`, listed in `tests/tranches.txt`. `light` (5 minutes, this computer) after every commit; `medium` (15 minutes, adds long host tests and the Pi) on request, or after a run of related commits or a merge; `full` (2 hours) and `endurance` (24 hours) for tagged releases only. By request only, a fifth: `ui` (the menus' graph and the persona review, by agents), normally after `full`. Always in that order, and all problems that one finds are fixed before the next is run. While working, test only what is touched.
- After a new feature (not a review, a bug fix or a refactoring): the review of what was awkward in making it, `notes/feature-review.md`, reported to the user with the feature.
- The development docs are in `notes/`, and `notes/README.md` indexes them all. The users' docs are in `docs/`.
