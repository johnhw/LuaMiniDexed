# Development notes

For people working on this MiniDexed. Users want `docs/` and the top-level `README.md`.

| File | What |
|---|---|
| `design.md` | how it is built: the C++/Lua split and why, the main loop, robustness, scripts, settings, conventions, decisions, open problems |
| `coding.md` | the coding standard: Lua and C++ layout, names, errors, logging, settings, ownership, hot paths |
| `waves.md` | the design of the operator waves and the TX81Z operator features (the code cites its sections) |
| `build.md` | building (QEMU and every Pi model), refreshing a Pi during development, LuaJIT on bare metal, debugging, boot time |
| `code-review.md` | what a code review here is for and looks for, the kinds asked for, how a thorough one is run |
| `review-2026-12.md` | the review of 23 December 2026: the worst it found, what the user decided, what is left |
| `bug-hunt.md` | how to run a bug hunt: the goal, the plan, find-then-fix, the fix list, the classes of failure, the tools, the hunters' brief |
| `testing.md` | the test approach, the host and hardware tests, what the Pi 4 has shown, what is untested |
| `releasing.md` | the release checklist and packaging |
| `hdmi.md`, `hdmi-menu.md`, `hdmi-progress.md` | the HDMI console: the plan and measurements; the on-screen menu and widgets; where the work stands |
| `hdmi-audio.md` | HDMI as a second sound output beside the DAC: the drift resampler, its queue, what was measured |
| `hdmi-layout/` | the user's stretched screen layout (`pilayout-wide`: REXPaint `.xp`, as text, and a screendump), the guide for the panels (`hdmi-menu.md` §10a) |
| `patch_editor.md`, `patch_editor_plan.md` | the patch editor: the brief, the decisions and Stage 1's results; then the plan it was built to |
| `recording.md` | recording the output to RAM and saving it as a float WAV: the plan (modes, the save, the steps) |
| `recording-wishlist.md` | recording's follow-ups: what is built (dry recording, BWF times, names, USB drives, MIDI and the patch beside the WAV), what is not yet tried, and the settings transcript (5c), on ice |
| `upstream_patches.md` | the changes applied to Circle, Synth_Dexed and LuaJIT (`src/patches/`): what each does, why, and what checked it |
| `synth-wishlist.md` | the synth engine's extensions in the DX7's spirit (operator features, filters, CZ-style waves): §1-8 built, §9 planned; what each built and left |
| `plan-2026-12.md` | the checklist of the unsupervised run of 22 December 2026 (the bug hunt's fix list, gamepad, synth), with its rules |
| `sync-to-build-clone.sh`, `build-hw-all.sh`, `make-hw-sd.sh` | the build clone's sync, every model's kernels, a Pi 4 development card |

## How it got here

This fork began on 15 November 2026 from upstream MiniDexed (probonopd's, 3f0fb34). The
work, 8–15 December 2026:

1. **The move to Lua (CLAUDE.md's Steps 1–11).** LuaJIT on bare metal; the settings,
   performances, voice banks, MIDI dispatch, buttons, menus, display, network bring-up
   and boot moved to Lua one at a time, each checked against the C++ it replaced, then
   the C++ removed. Then scripts from SD and SysEx with hooks, robustness (fault
   isolation, panic, watchdog, full reset), the MIDI parser back in C++, a scheduler,
   curves and click-free mixer ramps, and the ini files replaced by Lua files with a
   converter.
2. **Fixes and features on the way:** the original's quirks (MIDI parsing, USB SysEx,
   buttons, menus, banks), many of upstream's open issues, microtuning, new effects
   (Dattorro reverb, feedback delay, chorus, EQ), modulation matrix, tempo, MIDI learn,
   a telnet console, I2C and SPI for scripts.
3. **Reviews and a hardware pass** on a Pi 4, which found and fixed what QEMU could not
   show (SD stalls, memory, FTP and telnet edge cases).
4. **Operator waves:** the TX81Z's waveforms and frequency system, harmonic blends and
   tables, noise.

Releases are the `lua-*` tags (`git tag -l --format='%(refname:short) %(creatordate:short)' 'lua-*'`).
Upstream is not followed: the changes are too wide to merge either way.

The full plans and records of that work (`devplan.md`, `lua-plan.md`, `refinements.md`,
`debug_plan.md`, `hw-test-pass.md`, `waveforms-plan.md`, and the shelved
`algorithms-plan.md`) are in git history: `git show db474ca:notes/devplan.md`.
