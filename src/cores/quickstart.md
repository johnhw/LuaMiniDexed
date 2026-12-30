# A synth core of your own: quickstart

From nothing to a synth that plays in MiniDexed, with menus, MIDI, modulation and files, then a first change to its sound. You need
some C++ and a Linux computer that builds the kernel for QEMU: [`notes/build.md`](../../notes/build.md) has the toolchain and the submodules, `qemu/build.sh` must work.

## 1. Make it

```
tools/new-core.sh reed "Reed"
```

This is a pulse wave with an envelope, in `src/cores/reed/`.

| File | What |
|---|---|
| `lua/reed.lua` | what it is: its parameters, its factory voices |
| `tonegenerator.h`, `tonegenerator.cpp` | its sound |
| `core.mk` | what to compile |

The name goes into performance files, so choose one you can keep. What people read is the label.

## 2. Hear it

```
tools/hear/hear.sh reed
```

Each factory voice plays a phrase into `reed.wav`, on your computer, in about a second. **This is the loop to work in:** change, hear, change. It also says how loud each voice
is, and whether one is silent or gives a sample that is no number.

## 3. Play it

```
SYNTH_CORE=reed tests/run-core.sh --host      # a kernel with it alone, on this computer, in seconds: what every core must do
SYNTH_CORE=reed tests/run-core.sh             # the same in QEMU, in minutes
SYNTH_CORE="dexed reed" qemu/build.sh         # a kernel with the DX7 and yours
SYNTH_CORE="dexed reed" tools/build-hw-all.sh "$PWD" 4      # the same for a Pi 4
```

On the Pi ([`notes/build.md`](../../notes/build.md) says how a kernel gets there) turn to a TG's menu, then **Synth**. The voice editor, the program changes, the modulation matrix, MIDI learn, undo and
saving a performance work already: the host makes them of `reed.lua`. And all its notes go through the TG's overdrive, volume, filter and compressor, as the DX7's do:
turn up Overdrive, or down Cutoff, in the TG's menu.

## 4. Give it a parameter

A second oscillator, an octave below. Four places, and no more:

**What it is**, in `lua/reed.lua`, after `width`:

```lua
    { "sub", "number", 0, min = 0, max = 99, label = "Sub", move = "audio", doc = "a square an octave below" },
```

The default is 0, so that the voices there are sound as before. `move = "audio"` lets the modulation matrix move it smoothly.

**Its name**, in the C++. In `tonegenerator.h` its place among the parameters, and where each note is in its wave:

```cpp
enum TVoiceParam { ParamAttack, ParamDecay, ParamSustain, ParamRelease, ParamWidth, ParamSub, ParamCount };
```
```cpp
		uint32_t nPhase, nSub;
```

and in `tonegenerator.cpp` the same name as in Lua, in the same order as the `enum`:

```cpp
	"attack", "decay", "sustain", "release", "width", "sub",
```

**Its sound**, in `RenderNote`. Before the loop:

```cpp
	const float fSub = m_Voice[ParamSub] / 99.0f;
```

and in it, before the line that begins with `pBuffer[i] +=`, which gets `(x + fSub * y)` in place of `x`:

```cpp
		const float s = rPulse.nSub / 4294967296.0f;
		const float y = (s < 0.5f ? 1.0f : -1.0f) + Edge (s, dt / 2) - Edge (s < 0.5f ? s + 0.5f : s - 0.5f, dt / 2);
		rPulse.nSub += nStep / 2;
```

**A voice that uses it**, in the bank of `lua/reed.lua`:

```lua
      { name = "Deep", width = 30, sub = 80 },
```

Hear it again. A name that only one side has stops `hear.sh` and says which; so does a mistake in the Lua, there and at each build. Then
`SYNTH_CORE=reed tests/run-core.sh --host`: Sub is in the menus, the files and the matrix, with no code for any of them.

## What next

- **[`guide.md`](guide.md)** for a synth that is not this one: how to choose its parameters, what `RenderBlock` may cost, files that take long to load.
- **[`common.md`](common.md)** for what every synth does alike, and yours too, unless you write down why not.
- **[`faq.md`](faq.md)** when it clicks, hangs or is refused.
- **[`api.md`](api.md)** for every field and function.
- The cores that are there, as examples: [`sid`](sid/) (another's engine wrapped), [`sampler`](sampler/) (files), [`pad`](pad/) (something made in steps before it plays).
