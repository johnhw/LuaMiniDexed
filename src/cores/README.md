# Synth cores

A synth core is how a tone generator (TG) sounds: the DX7's engine is one. Everything else (MIDI, scripts, the
matrix, the mixer and effects, menus, screens, files, network, recording) is the host, and is
the same for every core. **A core is a folder here:** a class in C++ that makes the sound, and one Lua file that says what it is.

| Core | What |
|---|---|
| `dexed` | the DX7's engine (Synth_Dexed), with all that was added to it ([`dexed/README.md`](dexed/README.md)). Not one to start from: it has a past to keep |
| `square` | a pulse wave with one envelope: the least that is a whole core ([`square/README.md`](square/README.md)). **Start from this one** |
| `sid` | the C64's sound chip (reSID), a whole one for each note ([`sid/README.md`](sid/README.md)) |
| `sampler` | soundfonts and WAV files from the card, in stereo (TinySoundFont) ([`sampler/README.md`](sampler/README.md)) |
| `retro` | what the old sound chips had in common: pulse, triangle and saw with a width, shift-register noise, coarse steps ([`retro/README.md`](retro/README.md)) |
| `analog` | two oscillators and a filter for each note, as analogue synths have them, with a DX7's envelopes, and one oscillator that moves the other as its operators do ([`analog/README.md`](analog/README.md)) |
| `epiano` | an electric piano, by a physical model of its tines and pickups (after Frodhes) ([`epiano/README.md`](epiano/README.md)). Its `engine/` is GPL version 3 only |
| `piano` | a piano, by a model of its strings, as an experiment (after Faust's and the Synthesis ToolKit's) ([`piano/README.md`](piano/README.md)) |
| `grain` | clouds of grains: short pieces of a WAV file or of a computed sound, each from a place, at a pitch and to a side left to chance; slow motion, freezing, pulse trains ([`grain/README.md`](grain/README.md)) |
| `drums` | a drum kit on one TG: eight computed drums, each on its own keys; or one of them over the whole keyboard ([`drums/README.md`](drums/README.md)) |
| `pad` | long, soft waves made from a sampled sound's harmonics, as PADsynth makes them ([`pad/README.md`](pad/README.md)) |

In each: `lua/NAME.lua`, what it is; `tonegenerator.h` and `tonegenerator.cpp`, its sound; `core.mk`, what to compile; perhaps `coreapi.h` and `coreapi.cpp`, functions for its own Lua.

**All of a synth is in its folder,** other people's code too: `upstream/`, a submodule, never edited in place, and `patches/`, our changes to it, which
[`apply-patches.sh`](apply-patches.sh) puts on ([`notes/upstream_patches.md`](../../notes/upstream_patches.md)). Or `engine/`, code cut out of another project, that stands alone. The rules, and how to bring one in:
[`notes/synthcores.md`](../../notes/synthcores.md).

## Which a kernel has

```
SYNTH_CORE="dexed pad sid" qemu/build.sh      # or tools/build.sh, make: the default is dexed
```

A TG that says nothing plays the DX7, or the first if that is not there. With more than one, each TG chooses (`synth = "pad"`, the TG menu's Synth). With one there is nothing to choose,
and nothing of the others in the kernel, its menus or its files. [`cores.sh`](cores.sh) writes the list for the C++ (`cores.h`, made by the build).

## To write one

| Read | For |
|---|---|
| [`quickstart.md`](quickstart.md) | a core of your own, playing, in a quarter of an hour, and a first change to its sound |
| [`guide.md`](guide.md) | how the parts go together, and how to decide: the voice, the sound, its cost, what takes long to load, how to test it |
| [`common.md`](common.md) | what every synth does alike, since the DX7 did it: how a core gets each feature, and how one that cannot says so |
| [`faq.md`](faq.md) | what goes wrong, why, and what may never be changed |
| [`api.md`](api.md) | the reference: every field, function and class member |

Why it is as it is: [`notes/core-design.md`](../../notes/core-design.md). What is not built: [`notes/open.md`](../../notes/open.md#synth-cores).
