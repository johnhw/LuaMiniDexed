# Synth cores

A synth core is how a tone generator (TG) sounds: the DX7's engine is one. Everything else (MIDI, scripts, the
matrix, the mixer and effects, menus, screens, files, network, recording) is the host, and is
the same for every core. **A core is a folder here:** a class in C++ that makes the sound, and one Lua file that says what it is.

<!-- synths: made by tools/generate.lua, of the line "In the lists" in each one's README and the most notes in its C++ -->
| Synth | What | Notes of a TG, at most |
|---|---|---|
| [`dexed`](dexed/README.md) | the DX7's engine (Synth_Dexed), with all that was added to it | 64 |
| [`analog`](analog/README.md) | two oscillators and a filter for each note, as analogue synths have them, with a DX7's envelopes, and one oscillator that moves the other as its operators do | 32 |
| [`drums`](drums/README.md) | a drum kit on one TG: up to sixteen computed drums, each on its own keys or struck with another; or one of them over the whole keyboard | 16 |
| [`epiano`](epiano/README.md) | an electric piano, by a physical model of its tines and pickups (after Frodhes). A kernel with it is under the GPL version 3 only | 64 |
| [`grain`](grain/README.md) | clouds of grains: short pieces of a WAV file or of a computed sound, each from a place, at a pitch and to a side left to chance; slow motion, freezing, pulse trains | 16 |
| [`pad`](pad/README.md) | long, soft waves made from the harmonics of a WAV file or of a computed sound, as PADsynth makes them | 32 |
| [`piano`](piano/README.md) | a piano, by a model of its strings, as an experiment | 32 |
| [`retro`](retro/README.md) | what the old sound chips had in common: pulse, triangle and saw with a width, shift-register noise, coarse steps | 32 |
| [`sampler`](sampler/README.md) | soundfonts, SFZ and WAV files from the card, in stereo (TinySoundFont) | 32 |
| [`sid`](sid/README.md) | the C64's sound chip (reSID), a whole one for each note | 16 |
| [`square`](square/README.md) | a pulse wave with one envelope: the least that is a whole synth | 64 |
<!-- end -->

**Start from `square`.** Not from `dexed`: it has a past to keep.

In each: `lua/NAME.lua`, what it is; `tonegenerator.h` and `tonegenerator.cpp`, its sound; `params.h`, its parameters' numbers, made of the Lua; `core.mk`, what to compile; perhaps `coreapi.h` and `coreapi.cpp`, functions for its own Lua.

**All of a synth is in its folder,** other people's code too: `upstream/`, a submodule, never edited in place, and `patches/`, our changes to it, which
[`apply-patches.sh`](apply-patches.sh) puts on ([`notes/upstream_patches.md`](../../notes/upstream_patches.md)). Or `engine/`, code cut out of another project, that stands alone. The rules, and how to bring one in:
[`notes/synthcores.md`](../../notes/synthcores.md).

## Which a kernel has

```
SYNTH_CORE="dexed pad sid" qemu/build.sh      # or tools/build.sh, make: the default is dexed
```

A TG that says nothing plays the DX7, or the first if that is not there. With more than one, each TG chooses (`synth = "pad"`, the TG menu's Synth). With one there is nothing to choose,
and nothing of the others in the kernel, its menus or its files.

**A release's card has all but those "by name only"** (a line in `core.mk`; now the piano, an experiment that is not good enough to keep, and `square`, which is there to begin from), and its second set of kernels the DX7 alone. [`tools/synths.sh`](../../tools/synths.sh) gives the list, as a build takes it:

```
SYNTH_CORE="$(tools/synths.sh)" tools/build-hw-all.sh "$PWD" 4        # the release's
SYNTH_CORE="$(tools/synths.sh -o)" tools/build-hw-all.sh "$PWD" 4     # without the electric piano: GPL version 3 or later
```

The electric piano's `engine/` is under the GPL version 3 only (the line `# GPL-3.0-only:` in its `core.mk`), and so are a kernel with it and the patch editor that we ship. All else is "version 3 or later". An editor without it, for yourself:
`SYNTH_CORE="$(tools/synths.sh -o)" patch_editor/wasm/build.sh DIR`. The host test `licence` watches over it.

[`cores.sh`](cores.sh) writes the list for the C++ (`cores.h`, made by the build).

## To write one

| Read | For |
|---|---|
| [`quickstart.md`](quickstart.md) | a core of your own, playing, in a quarter of an hour, and a first change to its sound |
| [`guide.md`](guide.md) | how the parts go together, and how to decide: the voice, the sound, its cost, what takes long to load, how to test it |
| [`common.md`](common.md) | what every synth does alike, since the DX7 did it: how a core gets each feature, and how one that cannot says so |
| [`faq.md`](faq.md) | what goes wrong, why, and what may never be changed |
| [`api.md`](api.md) | the reference: every field, function and class member |

Why it is as it is: [`notes/core-design.md`](../../notes/core-design.md). What is not built: [`notes/open.md`](../../notes/open.md#synth-cores).
