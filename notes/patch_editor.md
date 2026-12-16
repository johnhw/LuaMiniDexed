We don't currently have a patch editor. We now are quite far from the original DX7 system (and anyway there isn't really an editor/emulator that simulates multiple TGs)

# Stage 1: feasibility

We need to determine if producing a web-based patch editor is reasonable. It will be a lot of code and a big maintenance surface. We will not do this unless it is.

- Can we compile the existing synthesis and export/import functionality to WebAssembly? Creating a separate reimplementation in Javascript of this core is not desirable and we should pause if that is the only viable option.
- Is the patch editor itself simple enough to be a reasonable part of this project?

## Stage 2: planning

We need a plan for this, including a plan for how we will keep the editor in sync with the RPi system. We need to document the interfaces that are used (if not already) and make sure that serialiasation formats remain compatible.

There are several desiderata:

- We should be able to import and export standard DX7 patches into individual TGs.
- We should be able to import/export full TG specifications (inc. waveforms) etc in our custom format.
- We should be able to import/export entire performances in our custom format (all TGs + effects).
- Lua scripting is *not* part of the editor and functions that depend on it like microtuning can be ignored for now.
- We should have a common interface control for all inputs - something like Blender's sliders, that allow variable precision sliding, direct number entry, and *possibly* simple expressions. Discrete controls should have the same look and feel but w/detents + labels. We'll treat values on a large-ish range, like 127 or 64 steps as if they were continuous for the UI purposes.
- We should have a semantic grouping of one operator, in a portion of a screen.
- We should have a group of six ops in a TG, and global TG params (like algorithm) on a separate group.
- Individual TG should be on individual tabs
- FX should be on their own tab.
- We will favour a clean, simplistic aesthetic (gray/black/white?) but allow CSS customisation. Ideally the UI layout should be fairly easy to reconfigure via CSS, but at least colour scheme and font.
- We'll use Comfortaa as the default font.
- We need to be able to preview the audio, via PC keyboard and ideally via MIDI input (not essential), and through MIDI file upload. 
- We need full undo/redo functionality.

## Stage 3: implementation
Implement in stages, with human-review in between.
- Branch to "patch_editor" branch. Keep code separate from the main project (in patch_editor/) but keep docs required for correct interplay in the main notes dir.
- Port engine to WASM. See if feasible. Go/no go.
- Performance study of synth engine; test if runs at adequate speed to be usable. Go/no go.
- UI mockup 1: demo of slider controls. User fbk.
- UI mockup 2: one TG tab, layout prototyped. User fbk.
- UI mockup 3: complete UI test. User fbk.
- Serialisation test: import/export DX7. Autonomous.
- Serialisation test: import/export our custom formats, round-trip test, and verification that real HW can load.  Autonomous.
- Audio test: PC keyboard only. User fbk.
- Implement remaining features. User fbk.

# Decisions (16 December 2026)

1. Files only: the editor imports and exports files; no live link to the Pi
   (planning should leave room for one).
2. and 7. No Lua in the editor. A new reference format (JSON) holds a TG
   (voice, operator extension, waves, TG settings) or a performance (all
   TGs and the effects); the Pi gets a small Lua importer and exporter.
   Whether the editor also opens performance.lua directly: Stage 2.
3. Sounds the same as the Pi; bit-exact is a nice-to-have. Every engine
   (msfa, mki, opl) and every effect.
4. A static site, hosted or a local copy; not served by the Pi.
5. Emscripten for the engine.
6. Go if at least four TGs play in real time.

# Stage 1 results: GO

## The engine in WebAssembly

`patch_editor/wasm/` builds the Pi's own code, unchanged, with Emscripten:
Synth_Dexed with MiniDexed's patches (all three engines), the TG adapter
(`src/audio/dexedadapter.h`) and the effects (`src/core/effects.cpp`, plate,
Dattorro, delay, chorus, EQ, sends and route). What it needed:

- `shim/`: Circle's spin lock, barriers and timer as no-ops (one thread);
  the part of `CConfig` the effects use; the dozen CMSIS-DSP functions used,
  as plain C (CMSIS's arm_sin_f32/arm_cos_f32, the pan law, become sinf/cosf).
- `engine.cpp`: the chunk's mixing as `CMiniDexed::ProcessSound` does it
  (about 30 lines) and a small C API. 115 KB of wasm.

No JavaScript reimplementation of any synthesis.

## Speed (bench.mjs, Node 25, one thread of an i7-6700K at 4 GHz)

Every voice sounding, a new chord each second, every effect on:

| TGs x 16 voices | msfa | mki | opl |
|---|---|---|---|
| 1 | 52x real time | 36x | 35x |
| 4 | 17x | 10x | 8x |
| 8 | 9x | 5.5x | 5x |
| 16 | 4.9x | 2.9x | 2.8x |

Four TGs have a large margin; a whole 16-TG performance plays in real time.
WebAssembly SIMD adds nothing (the operators are integer code).

## The editor's size

About 300 controls, nearly all from tables that exist: the DX7 voice (155),
the operators' extension, `perffile.lua`'s TG schema (30 rows) and the
effects' parameter tables (`effects.cpp`). `tools/export-schema.lua` already
exports the settings' schema for `tools/ini2lua.py`; exporting the editor's
from the same tables keeps it in step with the Pi. A rough size: 3000-4000
lines of plain JavaScript and CSS (the slider, panels built from the
schema, undo/redo, DX7 and JSON files, the AudioWorklet, PC keyboard, Web
MIDI, a MIDI file player), plus the engine's C API. Reasonable for the
project, if the panels are built from the schema and not by hand.

## For Stage 2

- The TG settings are applied in C++ (`CMiniDexed::SetTGParam` and
  `ApplyTGParam`, about 70 lines, but in `minidexed.cpp` with Circle):
  move them to a Circle-free file that the Pi and the browser both
  compile, rather than copy them. Some settings are Lua-only on the Pi
  (`note_filter`, `velocity_range`): small, in the editor's own code.
- Bit-exactness: the Pi runs NEON operator kernels and CMSIS's table sine
  for the pan law; the browser runs the C kernels and sinf. To measure
  against QEMU's output in Stage 3.
- `build.sh` takes the patched Synth_Dexed from the QEMU build clone; it
  should apply the patches itself, as `tests/host/waves` does.
