# Operator waveforms: a plan

The goal is to give each of a voice's 6 operators a waveform other than the sine:

- the TX81Z's 8 waveforms (W1–W8);
- three **harmonic blends** with an amount: even, odd and rich;
- **harmonic tables** built from a list of harmonics: all-harmonic and odd-harmonic
  series, an even series, an FS1R-style resonance, and any a script defines.

W1 is the sine. A voice with every operator on W1 renders exactly as today, sample for
sample. DX7 voices, banks and SysEx are unchanged.

Nothing here is implemented yet. (It replaces `algorithms-plan.md`, which is shelved.)

The earlier version of this plan covered W1–W8 only. Its engine work (§4.1, §4.3) stands.
The storage and control sections (§5–§7) are new. They change three things in it:

- the 3-bit packed native API becomes one call per operator, with parameters;
- performances carry a `waves` table per operator, not a list of numbers;
- the claim that "a bank of Lua voice tables carries the waves" was wrong. No such bank
  exists: banks are .syx only. Sidecar files (§6.3) take its place.

## 1. Recommendations in short

1. **Three tiers, with one engine interface.** Each operator has a wave id and two
   parameter bytes, `(wave, p1, p2)`, whatever the tier:

   | Tier | Waves | How they're made | Can the shape be modulated? |
   |---|---|---|---|
   | Shaped sines | W1–W8 | computed: the sine with a few cheap steps | no (no parameters) |
   | Harmonic blends | even, odd, rich | computed: from sin p and cos p | yes: the amount, per block |
   | Harmonic tables | all, odd, even series, res, script-defined | a table built on the main core from a list of harmonic amplitudes | no: a new table per change |

2. **One wave catalogue in Lua (`waves.lua`) is the single source of truth.** It lists
   each wave's id, name, parameters and ranges, and for tables, the function that gives
   its harmonics. Menus, validation, SysEx, performances, docs and tests all read it, as
   they read `voices.lua`'s field lists today.
3. **Every voice's waves live in a small "operator extension" block next to the DX7's
   156 bytes.** It's never inside them. Everywhere a voice goes, the block goes with it
   or is explicitly reset.
4. **Names in text and numbers on the wire.** Lua files and performances store wave
   names (`"odd"`), which survive renumbering and read well. SysEx and the native API use
   ids. Ids are never reused or renumbered.
5. **The order is: engine plumbing, then W1–W8, then storage, then blends, then tables,
   then SysEx.** Settle the storage format (§5) before W1–W8 ship, so that saved files
   never need converting. Measure the Pi load after each engine step.

## 2. The waves

### 2.1 Shaped sines: the TX81Z's W1–W8 (no parameters)

The TX81Z (the YM2414, "OPZ") builds every waveform from its sine. The shapes below are
those of the ymfm emulator (`ymfm_opz.cpp`, BSD), which took them from the TX81Z
manual's pictures. They haven't been checked against a real chip.

| Wave | First half of the cycle | Second half |
|---|---|---|
| W1 | sine | sine (the negative half) |
| W2 | sine squared, sign kept | the same, negative |
| W3 | sine | silent |
| W4 | sine squared | silent |
| W5 | a whole sine cycle, at twice the rate | silent |
| W6 | as W5, squared, sign kept | silent |
| W7 | two positive half-sines, at twice the rate | silent |
| W8 | as W7, squared | silent |

- **W2 is a guess.** ymfm's comment says "suspecting waveform 1 … are sin^2". Each shape
  is its own entry, so a better reading can replace one later.
- Each wave is a sine with up to four steps applied:
  - twice the phase rate (W5–W8);
  - the absolute value (W7, W8);
  - squaring with the sign kept (W2, W4, W6, W8);
  - silencing the second half (W3–W8).

### 2.2 Harmonic blends (p1: the amount, 0–99)

With phase p and a = p1 / 99:

| Wave | Shape | Harmonics |
|---|---|---|
| even | sin p + a·sin 2p | 1, 2 |
| odd | sin p + a·sin 3p | 1, 3 |
| rich | sin p + a·sin 2p + a²·sin 3p | 1, 2, 3 |

- **They're cheap to compute exactly:**
  - sin 2p = 2·sin p·cos p;
  - sin 3p = sin p·(3 − 4·sin² p), from sin p alone.

  So each needs at most one more polynomial (the cosine) and a few multiplies, and no
  table.
- **Amount 0 is the sine.** The engine then runs the W1 kernel, so the result is
  bit-identical to W1, not just close to it.
- **Each is scaled to a peak of 1** (§3), like every other wave. The scale depends on a,
  so it comes from a 100-entry table computed at start-up.
- **None of them has a DC offset.** sin 2p and sin 3p average to zero.
- **The amount can be a modulation target** (velocity, the mod wheel, an LFO or a curve,
  through `modmatrix.lua`). The engine applies it per block, like an output level.
  That's this tier's reason to exist: a timbre you can move while a note plays.

### 2.3 Harmonic tables (p1, p2: depending on the wave)

Each wave is a list of harmonic amplitudes, made into one cycle by the engine:

| Wave | Harmonics k, amplitude | p1 | p2 |
|---|---|---|---|
| all | 1, 2, 3 … N: r^(k−1) | the slope r | the count N |
| odd series | 1, 3, 5 …: r^((k−1)/2) | the slope r | the count N |
| even series | 1, then 2, 4, 6 …: r^(k/2) | the slope r | the count N |
| res | 1 … N: exp(−((k − c)/w)²) | the centre c | the width w |
| a script's | anything | its own | its own |

**These definitions are our own.** "res" is styled after the FS1R's resonant spectral
forms, but we don't have Yamaha's exact definition. These waves don't claim to match
the FS1R.

Two design choices:

- **The even series keeps the fundamental.** Even harmonics without it are just an
  all-harmonic wave an octave up, which the frequency ratio already gives.
- **N is capped at 16 for the built-in waves**, and at 32 for scripts'. A higher count
  only adds aliasing on all but the lowest notes: the 16th harmonic of C6 (1047 Hz) is
  already at 16.7 kHz.

**The amplitude formulas live in Lua**, in `waves.lua`. The engine only turns a list of
amplitudes (and optional phases) into a table. So a script can add a wave with
`waves.define("organ", function(p1, p2) return { 1, 0.5, 0, 0.25 } end)` and nothing in
C++ changes. This fits the project's rule of Lua-first, with generic C++ primitives.

## 3. Sound, levels and compatibility

- **Output level keeps its meaning.** Every wave peaks at the same amplitude as the
  sine, so the DX7's output levels, scaling and envelopes act as they do today.
- **Loudness differs for the same level.** Because waves are scaled by their peak, most
  are quieter than the sine (they hold less energy), and a few flat-topped blends are
  louder. This is not compensated. It is the TX81Z's behaviour, and it
  keeps a modulator's index meaning "the same peak phase deviation".
- **A DC offset only comes with W3, W4, W7 and W8.**
  - As a modulator it's a constant phase offset, which is part of the sound.
  - As a carrier it shifts the voice's offset with its envelope, which can click on
    release. Measure it on the Pi (§8). If it's audible, add a DC blocker to a TG only
    while one of its carriers uses such a wave.
- **Aliasing.** W3–W8 have corners. Blends add up to the 3rd harmonic and tables up to
  the 16th (or the 32nd), all before FM's own sidebands.
  - Nothing is filtered. FM aliases anyway, and the TX81Z and FS1R did too.
  - The tests listen for it. A table could later be chosen per octave (mipmaps) if it
    turns out to matter.
- **Engines other than msfa** (§4.2): mki and opl get W1–W8, as the plan had them.
  Blends and tables are msfa-only at first. On mki and opl they play as a sine, with
  one log line per voice load.

## 4. The engine (C++, a new `src/patches/synth-dexed-waves.diff`)

### 4.1 msfa, the default engine

On the Pi, msfa's `compute` and `compute_pure` call `neon_fm_kernel`. It computes the
sine with an even polynomial of the distance from the peak, then flips the sign. Only
`compute_fb` uses the sine table (`Sin::lookup`, 1024 points with deltas, 8 KB).

- **Shaped sines:** a template version of the NEON kernel, with the four steps of §2.1
  as template parameters.
  - Each step is a few vector instructions on the phase or on the sine.
  - None of them branches per sample.
  - W1 keeps calling today's kernel unchanged.
- **Blends:** one more template kernel.
  - It adds an odd polynomial on the same input for cos p, and multiplies in the
    harmonics (§2.2).
  - The amount and its scale are a per-block argument, as `gain1` and `dgain` are.
- **Tables:** a third kernel that reads a table in the same format as `sintab`.
  - NEON can't gather, so each sample is two lane loads (the value and its delta).
  - This is the dearest kernel. §8 sets a budget for it.
  - 1024 points is about −58 dB of interpolation error at the 16th harmonic. Scripts'
    32-harmonic waves get 2048 points.
- **The feedback path** (`compute_fb`, one sample at a time):
  - shaped sines use one table each (8 KB × 7, built at start-up);
  - blends compute from two `Sin::lookup` calls;
  - tables use their own table.
- **The engine's interface:**
  - `FmOpParams` gains `wave`, `p1`, `p2`, and for tables a table pointer;
  - the render loop picks the kernel once per operator per block.

### 4.2 mki and opl

Both compute in logarithms (`sinLog`, then an exp table), as the TX81Z chip did.

- **Shaped sines:**

  | Step | In the log domain |
  |---|---|
  | Twice the rate | shift the phase index by one more bit |
  | Absolute value | drop the sign bit |
  | Squared | double the log value, clamped at silence |
  | Second half silent | return silence when the phase's top bit is set |

  This is ymfm's construction, so mki becomes the closest to the chip. It costs one
  template `mkiSin`/`oplSin` per wave and no per-sample branch.
- mki's special code for algorithms 4 and 6 (`compute_fb2`, `compute_fb3`) needs each
  operator's wave.
- **Later, if wanted:** a harmonic table can also be built as a log table (log of |x|
  plus a sign bit). That would give mki the table waves too, but not the blends, whose
  sums don't stay in the log domain.

### 4.3 Per note and per voice

- `Dexed` keeps the TG's operator extension (§5), outside the DX7's 156 bytes.
  `data[]` is unchanged.
- `Dx7Note` reads it at each render, as it does the levels. A change reaches notes
  already playing at their next block.
- **The native API:**

  | Function | What it does |
  |---|---|
  | `md_op_wave (tg, op, wave, p1, p2)` | sets one operator's wave; out-of-range ids become W1 |
  | `md_op_wave_get (tg, op)` | returns it, packed |
  | `md_wave_table (slot, amps, phases, n, size)` | builds table `slot` from n harmonics; on the main core |
  | `md_wave_table_free (slot)` | lets a slot go (§4.4) |

- **A DX7 voice loaded into a TG resets its waves to W1.** That's `CMiniDexed::LoadVoice`,
  under every path: program changes, voice dumps and a performance's voice data. Lua then
  applies the waves if the source carries them (§6). This is the rule that keeps every
  existing path compatible.

### 4.4 The table cache

- **Slots:** tables live in a fixed set of slots, at first 32 × 8 KB = 256 KB.
  - Lua keys each slot by its wave and parameters. Two operators or TGs with the same
    table share one slot.
  - When none is free, the least recently used unreferenced slot is reused.
- **Built off the audio cores.** A table is built on the main core (Lua's), at a voice
  load or an edit. It's published to the audio cores with a memory barrier: the pointer
  goes in last.
  - Building takes 1024 × N sines, well under a millisecond, but it's never done on an
    audio core.
- **Freeing waits a block.** A slot is reused only once no TG has referenced it for a
  full block. That way a note on another core can't read a table that's being rewritten.
- **Cache size is a risk.** The Pi 4's L2 is 1 MB, shared by four cores. Many different
  tables in play at once compete with the engine for it. §8 measures this.

## 5. The operator extension: one format, everywhere

A voice is now **the DX7's 156 bytes plus an extension**:

| Bytes | What they hold |
|---|---|
| 0 | the format version (1) |
| 1–18 | per operator, OP1 first: wave, p1, p2 (each 0–127) |

- **Every byte is 7-bit**, so the block goes into SysEx unchanged.
- **It's in operator order, OP1 first**, unlike the DX7's OP6-first bytes, because
  that's how people number them. The code that converts between the two is in one place
  (`voices.lua`).
- **Room for later:** future TX81Z-style features (FINE, fixed ranges, EG shift; §9)
  become version 2, with more bytes after these. A reader that's given a newer version
  reads the bytes it knows.
- **All W1 with zero parameters is "no extension"**, and every format writes nothing
  for it. Unedited voices stay pure DX7 everywhere.

### 5.1 Wave ids

| Ids | Waves |
|---|---|
| 0–7 | W1–W8 (0 is the sine) |
| 8–10 | even, odd, rich |
| 16–19 | all, odd series, even series, res |
| 64–127 | scripts' waves |

- The gaps are left for future built-ins.
- **A script's wave is portable by name only.** In Lua files it's stored as its name.
  On the wire (SysEx), its id only means something to a unit that has defined the same
  wave. A voice that names an unknown wave plays a sine and logs it once.

## 6. Storage and control (Lua)

### 6.1 The catalogue and the voice tables

- **`waves.lua`** holds the catalogue (§1): for each wave, its id, name, parameter names,
  ranges and defaults, and for tables, the harmonics function.
  - It also has `waves.define` for scripts.
  - Its entries go with their script (`hooks.on_release`), as other registrations do.
- **Voice tables** (`patch.lua`): an operator gains optional `wave` and parameter fields.
  Missing means W1:

  ```lua
  ops = { { ..., wave = "W5" },
          { ..., wave = "odd", amount = 40 },
          { ..., wave = "res", centre = 5, width = 3 }, ... }
  ```

  - `to_table` writes them only when they aren't the default.
  - `from_table` checks them against the catalogue, so an unknown wave or an
    out-of-range parameter is an error, as other fields are.
- **Voice paths** (`synth.voice_field`): `"op3.wave"` and `"op3.amount"` join
  `"op3.level"`. They're stored in the extension rather than in a byte of the 156.
  - Because they're on the same path system, the menus, MIDI learn, `show_midi_edits`
    and `modmatrix` targets reach them with little new code.
  - Only blends' amounts are good modulation targets. A table parameter rebuilds a
    table, so it's refused as a modulation target.
- **`synth.voice_load(tg, voice, ext)`** is the one place a voice gets into a TG. With no
  `ext` it resets to W1 (§4.3). `synth.voice(tg)` returns both parts. Everything that
  copies a voice from one TG to another goes through these, so nothing copies half a
  voice. That includes unison, performance copy and checkpoints.

### 6.2 Performances

- A TG's entry gains `waves`. It's written only when some operator isn't W1, and only
  the operators that aren't are listed:

  ```lua
  waves = { [3] = { "odd", amount = 40 }, [5] = "W5" },
  ```

- **Old performances load unchanged.**
- **New performances in old firmware** load with a warning ("waves (not a setting)")
  and play sines. That's a graceful degradation, since `perf.lua` already treats an
  unknown field as a warning.
- **A bug to fix along the way:** `voice_data` given as a voice table is turned into hex
  (`perf.lua`), which would drop its waves. Their waves must move to the TG's `waves`
  when that happens. Waves in both places is an error, reported like any other.

### 6.3 Voice banks: sidecar files

.syx banks can't carry the extension, and they should stay plain DX7, readable by every
other tool. So:

- **A bank `000005_mybank.syx` may have a sidecar, `000005_mybank.waves.lua`.** It
  returns the extensions of the voices that have one, by voice number:

  ```lua
  return { [3] = { [1] = "W5", [2] = { "odd", amount = 40 } }, [17] = { ... } }
  ```

- **A program change** loads the DX7 voice, which resets the waves, and then applies
  the sidecar's entry, if there is one.
- **Saving a voice into a user bank** writes both files. If it can't write the sidecar,
  it says so, and doesn't drop the waves silently.
- **A .syx copied on its own** (FTP, or a bank sent as SysEx) plays as plain DX7. That's
  the expected result, not a fault.
- The sidecar is Lua, so it's readable and editable by hand. `voices.lua` scans for it
  with the bank, and a sidecar without its bank is ignored, with a log line.

### 6.4 Menus, scripts, checkpoints

- **The operator page** gets "Wave" after "Level". When the wave has parameters, their
  items follow it ("Amount", "Centre", "Width"). The catalogue gives the names and
  ranges, so a script's wave gets its items too.
- **Scripts:**
  - `synth.set_wave(tg, op, "odd", { amount = 40 })` and `synth.wave(tg, op)`;
  - `waves.define(name, fn, params)`;
  - an action for bindings, so a button or CC can step an operator's wave.
- **Checkpoints and the full reset** keep or restore the extension with the voice.
  `reset` returns to W1.
- **A voice "changed" check, or a compare, must include the extension.** Two voices
  with the same 156 bytes but different waves are different voices.

## 7. SysEx

The DX7's formats can't be extended without breaking other gear, and borrowing an
unused group of Yamaha's parameter-change (F0 43 1n gg …) risks a collision with real
Yamaha units on the same chain. So the extension uses MiniDexed's own messages. They
follow the script upload's header, **F0 7D 4D 44** (non-commercial ID 7D, then "MD").
Its commands are 1–6 and 7F; these take 10–13:

| Message | Bytes |
|---|---|
| Voice extension (a dump) | `F0 7D 4D 44 10 0n vv <18 bytes> cs F7` |
| Operator parameter change | `F0 7D 4D 44 11 0n op ff vv F7` (op 0–5 is OP1–OP6; ff 0–2: wave, p1, p2) |
| Extension request | `F0 7D 4D 44 12 0n F7` (the reply is a 10) |
| Bank extension (32 voices) | `F0 7D 4D 44 13 0n vv <32 × 18 bytes> cs F7` (585 bytes) |

- **The channel:** n is the MIDI channel, and the message reaches every TG on it, as a
  DX7 voice dump does. vv is the format version and cs a DX7-style checksum.
- **The order rule.** A DX7 voice dump resets the waves, and an extension message
  applies to the voice the TG has. So the rule is: **the DX7 dump first, then the
  extension.**
  - A librarian that records the stream and plays it back in order gets the full voice.
  - A plain DX7 dump that comes later rightly makes it a DX7 voice again.
- **Dumps out:** a voice dump request is answered with the DX7 dump. When the voice has
  an extension, a 10 follows it. Bank dumps work the same way, followed by a 13. Other
  gear ignores the 7D messages.
- **Dispatch:** `midi.lua` sends F0 7D 4D 44 to `scripts.lua` today. Commands 10–13 go
  to the waves code instead, even when `lua.script_sysex` is off. They change a voice,
  not the code that runs.
- **For editors**, `docs/` describes the format. Since it's our own, it's also offered
  as a small Lua table (`waves.sysex_spec`) that a host tool can read.

## 8. Performance: budgets and measurements

There are no measurements yet. These are estimates for planning, which the Pi will
replace (`tests/hw/load.sh`, 16 TGs × 32 voices; today's peak is 47% on a Pi 4).

| Operator kernel | Estimated cost against the sine's | Notes |
|---|---|---|
| W1 | 1× | today's kernel, unchanged |
| W2–W8 | about 1.1–1.3× | a few vector instructions |
| blends | about 1.5–2× | a second polynomial and the harmonics |
| tables | about 2–3× | lane loads with no gather, plus cache misses |

- **Only operators that use a wave pay for it**, and the operator kernels are part of a
  voice's cost, not all of it (the envelopes, LFO and mixing aren't affected).
- **The gate for each engine step:** the worst case is every operator of every voice on
  the dearest wave of that step. It must stay inside the Pi 4's budget at the default
  TG count. If it doesn't:
  - the docs state the polyphony it reaches;
  - `cpuguard.lua` stays the safety net (it halves voices when chunks run late);
  - the kernel gets optimised before the step is done. Nothing gets silently slower.
- **Code size:** each template kernel is a few hundred bytes. Ten or so of them are fine
  for the instruction cache. Avoid one kernel per (wave × feedback × add) combination
  where a runtime argument does the job.

## 9. Steps, each tested and committed

1. **Engine plumbing, msfa:** the extension in `Dexed`, `FmOpParams`, the native API,
   and the reset to W1 on a DX7 voice load. Every wave still plays the sine.
   - Every existing QEMU hash must be unchanged.
2. **W1–W8 on msfa:** the template kernels and the feedback tables.
   - **Host test**, like `tests/host/reverb`: build the kernels on the PC and render one
     cycle of each wave as a carrier, as a modulator and with feedback. Compare with a
     Python reference.
   - W1 must match today's kernel bit for bit, on both the NEON and C paths.
   - **On the Pi:** the load gate (§8), and by ear, a W3/W4 carrier's release (for the
     DC click).
3. **Lua storage and control:**
   - `waves.lua`, `patch.lua`, the voice paths, `synth.voice_load`'s extension;
   - performances and the `voice_data` fix (§6.2);
   - checkpoints and the menus.
   - **In-kernel tests:** round trips of a voice table, a performance and a checkpoint; a
     .syx program change returns to W1; out-of-range values are refused; old
     performances still match their expected output.
4. **Blends on msfa:** even, odd and rich, their scale table, and the amount as a
   modulation target.
   - The host test checks the harmonic content with an FFT: only harmonics 1–3, at the
     expected ratios.
   - The load gate.
5. **Harmonic tables on msfa:**
   - `md_wave_table`, the slot cache (§4.4), and the built-in tables in `waves.lua`;
   - `waves.define` and the bank sidecars (§6.3).
   - **Tests:** a table's harmonics with an FFT; a slot reused only after its block; a
     script's wave released with its script; a sidecar round trip.
   - The load gate, with many different tables at once (the cache).
6. **SysEx** (§7): the four messages and dumps out.
   - **Tests:** a DX7 dump followed by an extension, the reverse order (the waves are
     reset, as the rule says), the parameter change, and the request and reply.
7. **mki and opl:** W1–W8 in the log domain, including mki's 2- and 3-operator loops,
   and the sine fallback for the other waves.
8. **Docs:**
   - `docs/using_lua.md`: an example script that defines a wave and moves an amount
     with the mod wheel;
   - `docs/configuring.md`: the performance field;
   - the SysEx format.

**Estimates:**
- Step 1: half a day.
- Step 2: a day.
- Step 3: a day.
- Step 4: a day.
- Step 5: one to two days.
- Step 6: half a day.
- Step 7: half a day to a day.
- Step 8: half a day.

**Order and dependencies.**
- Steps 1–3 deliver the TX81Z waves end to end, and they're a natural point to stop and
  report.
- Steps 4 and 5 are independent of each other.
- Step 6 needs step 3's format, but not steps 4 and 5.

## 10. Questions to settle before step 3

- **Should a blend's amount also follow velocity or the key, like output level?** That
  could be done in Lua with `modmatrix`, so the plan leaves it to scripts, but a
  per-operator "amount velocity sensitivity" byte would be cheap to add to the format
  now.
- **Is 16 the right harmonic cap**, and 32 slots the right cache, on a Pi 3 at 8 TGs?
- **Should the even series include the fundamental** (proposed: yes), and should "all"
  use r^(k−1) or 1/k^r (a sawtooth-like slope)? Both are a line in `waves.lua`, so this
  only matters for the defaults.

## 11. Later, not in this plan

- **The TX81Z's other operator features**, each with its own value per operator, as
  format version 2 of the extension:
  - the fine frequency ratios (FINE, 0–15);
  - the fixed-frequency ranges;
  - EG shift.
- **Tables chosen per octave** (mipmaps), if aliasing turns out to matter.
- **Importing TX81Z voices** (VCED + ACED, 4 operators) into 6: possible for a few
  algorithms, as a converter in `tools/`.
- **FS1R-style formant ("frmt") operators** and their unvoiced noise: a different
  synthesis, not a wave.
