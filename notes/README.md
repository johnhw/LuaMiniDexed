# Development notes

For people working on this MiniDexed. Users want `docs/` and the top-level `README.md`.

**New here?** Read `design.md`, then `coding.md`, then `build.md`. **Looking for something
to do?** `open.md`.

## How it is built

| Note | What |
|---|---|
| `design.md` | the whole: the C++/Lua split, the main loop, robustness, scripts, settings, decisions |
| `synth.md` | what the engine has beyond a DX7, and the design of what comes next |
| `waves.md` | the operator waves and TX81Z features (the code cites its section numbers) |
| `oversampling.md` | the TGs' sound at 2 to 32 times the rate and back: how, and what it does |
| `hdmi.md` | the HDMI screen: console, panels, menus, Lua console; the sound over HDMI |
| `recording.md` | recording to RAM, the fast save, the files beside it |
| `patch_editor.md` | the editor in the browser, and how it is kept in step with the Pi |
| `upstream_patches.md` | our changes to Circle, Synth_Dexed and LuaJIT, one by one |

## How to work on it

| Note | What |
|---|---|
| `coding.md` | the coding standard, Lua and C++ |
| `build.md` | building for QEMU and every Pi, refreshing a Pi, debugging |
| `testing.md` | what to test when, and the rules for the real Pi |
| `performance.md` | the speed rule, the tools, every measurement |
| `code-review.md` | what a review looks for and how one is run |
| `bug-hunt.md` | how a bug hunt is run |
| `releasing.md` | the release checklist |

## Where it stands

| Note | What |
|---|---|
| `open.md` | everything unfinished, untried or undecided |
| `history.md` | what was done when, the last review, where the old plans are |

## Scripts and pictures

`sync-to-build-clone.sh` (the tree to a build clone), `build-hw-all.sh` (every model's
kernel), `make-hw-sd.sh` (a Pi 4 development card), `toolchain.sh` (sourced by the build
scripts). `hdmi-layout/` is the user's sketch of the dashboard.

## Keeping them neat

- **One note a subject, saying what is so now.** Rewrite the paragraph; don't add a dated one
  below it.
- **What is unfinished goes in `open.md`** only, and comes out when it is done.
- **Measurements go in `performance.md`**, unless they belong to one subject's note.
- A plan or a progress log lives while the work does. Then its reasons go into the subject's
  note and it is deleted: git keeps it, and `history.md` says where.
- What a user needs goes in `docs/`, and what a function takes in its module's header.
