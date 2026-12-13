# Operator waveforms, TX81Z style: a plan

The goal is to give each of a voice's 6 operators one of the TX81Z's 8 waveforms
(W1–W8) instead of always a sine. W1 is the sine, and a voice with every operator on
W1 renders exactly as today, sample for sample. DX7 voices, banks and SysEx are
unchanged.

Nothing here is implemented yet. (It replaces `algorithms-plan.md`, which is shelved.)

## 1. The waveforms

The TX81Z (the YM2414, "OPZ") builds every waveform from its sine. The shapes below are
those of the ymfm emulator (`ymfm_opz.cpp`, BSD), which took them from the TX81Z manual's
pictures. They haven't been checked against a real chip.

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

- **W2 is a guess.** ymfm's comment says "suspecting waveform 1 … are sin^2". The shapes
  are kept as data, one entry per wave (§3.1), so a better reading can replace one later.
- Each wave is a sine with up to four steps applied: twice the phase rate (W5–W8), the
  absolute value (W7, W8), squaring with the sign kept (W2, W4, W6, W8) and silencing the
  second half (W3–W8).
- **Feedback works on every waveform**, as on the TX81Z: it offsets the phase before
  the wave is looked up.
- **The wave uses the modulated phase.** A modulator's output moves which part of the
  carrier's wave is read, including into and out of its silent half, as on the chip.

## 2. What it does to the sound and the levels

- **Output level keeps its meaning.** Every wave peaks at the same amplitude as the
  sine, so the DX7's output levels, scaling and envelopes act as they do today. No
  parameter is rescaled.
- **W2–W8 are quieter** for the same level, because they hold less energy than a full
  sine. That is the TX81Z's sound and is not compensated.
- **W3, W4, W7 and W8 have a DC offset**, since they are positive only:
  - **As a modulator** this adds a constant phase offset to its carrier, which is part of
    the character.
  - **As a carrier** it puts DC into the mix. It is small, but it shifts a voice's offset
    with its envelope, which can click on release. Step 4 measures this; if it's audible,
    add a DC-blocking filter to a TG only while one of its carriers uses such a wave.
- **Aliasing.** W3–W8 have corners, so they alias more than a sine. At 48 kHz it's less
  than on the TX81Z, and FM aliases anyway. The tests listen for it but nothing is
  filtered.

## 3. The engine (C++, a new `src/patches/synth-dexed-waves.diff`)

### 3.1 msfa, the default engine

On the Pi, msfa's `compute` and `compute_pure` call `neon_fm_kernel`, which computes the
sine with a polynomial; only `compute_fb` uses the sine table (`Sin::lookup`).

- **The NEON kernel.** One version of the kernel per wave, chosen by a C++ template with
  the four steps of §1 as template parameters:
  - each step is a few vector instructions on the phase or on the sine;
  - none of them branches per sample;
  - W1 keeps calling today's kernel unchanged, so every existing voice is bit-identical.
- **The feedback and plain C paths.** These use the table. Add one table per wave in the
  same format as `sintab` (2048 int32 with deltas, 8 KB each, 56 KB for W2–W8), built
  once at start-up from the same four steps. W1 uses `sintab` itself.
- **The engine's interface.**
  - `FmOpParams` gains `uint8_t wave`.
  - The render loop picks the kernel or table once per operator per block, from
    `params[op].wave`.

### 3.2 mki and opl

Both compute in logarithms (`sinLog`, then an exp table), as the TX81Z chip did. The
four steps there are:

| Step | In the log domain |
|---|---|
| Twice the rate | shift the phase index by one more bit |
| Absolute value | drop the sign bit |
| Squared | double the log value, clamped at silence |
| Second half silent | return silence when the phase's top bit is set |

This is ymfm's construction, so mki becomes the closest to the chip. It still costs one
templated `mkiSin`/`oplSin` per wave and no per-sample branch.

mki's special code for algorithms 4 and 6 (`compute_fb2`, `compute_fb3`) needs the wave
of each operator it computes.

### 3.3 Per note and per voice

- `Dx7Note` keeps the 6 waves of its voice and copies them into `params_[op].wave` at
  each render, as it does the levels.
- `Dexed` keeps the TG's 6 waves, outside the DX7's 156 bytes (`data[]` is unchanged).
- Notes take the waves when they start. A change reaches notes already playing at their
  next block, as a level edit does.
- **The native API:**

  | Function | What it does |
  |---|---|
  | `md_op_waves (tg, packed)` | sets the 6 waves, 3 bits each (W1 = 0) |
  | `md_op_waves_get (tg)` | returns them |

  Values are masked to 0–7 in C++.
- **A DX7 voice loaded into a TG sets its waves back to W1** (`CMiniDexed::LoadVoice`).
  This covers a program change from a .syx bank, a voice dump and a performance's DX7
  voice data. Lua then applies waves if the source carries them (§4).

## 4. Storage and control (Lua)

- **Lua voice tables** (`patch.lua`): `ops[i].wave = "W3"` (or `3`). Missing means W1, so
  every existing Lua voice stays valid. `to_table` writes `wave` only when it isn't W1.
- **Performances:** a TG's entry gains `waves = { 1, 1, 3, 1, 1, 1 }` (OP1 first),
  written only when a wave isn't W1. Old performances load unchanged. The C++-era .ini
  converter needs nothing.
- **Banks of DX7 voices** (.syx) can't carry waves, so a program change from one sets
  W1. A bank of Lua voice tables carries them.
  - Saving a voice with waves into a .syx bank drops the waves and logs it, like any
    DX7.
- **Voice dumps out** (single-voice SysEx) are DX7 format and carry no waves. A
  MiniDexed SysEx for waves is left for later (§6).
- **The menus:** the operator page gets "Wave" W1–W8 after "Level", and the
  `show_midi_edits` display covers it. A hook point lets scripts react to wave edits,
  as for other voice edits.
- **Scripts:** `synth.set_waves(tg, { ... })` and `synth.waves(tg)`, plus an action for
  bindings, so a button or CC can step one operator's wave.
- **Checkpoints and the full reset** keep or restore the waves with the voice. `reset`
  returns to W1.

## 5. Steps, each tested and committed

1. **Engine, msfa only:** the templated NEON kernel and tables, the waves per note, and
   `md_op_waves`. Default W1 everywhere.
   - Every existing QEMU hash must be unchanged.
   - **Host test** (like `tests/host/reverb`): build the kernels on the PC and render one
     cycle of each wave. Compare it with a Python reference of the table in §1, as a
     carrier, as a modulator and with feedback. W1 against today's kernel must match bit
     for bit, on both the NEON and C paths.
2. **mki and opl:** the same steps in the log domain, including mki's 2- and 3-operator
   loops. The host test compares their shapes with the same reference, allowing their
   coarser resolution.
3. **Lua:** `patch.lua`, performances, `synth.set_waves`, the reset to W1 on a DX7 voice,
   checkpoints. In-kernel tests:
   - round trips of a Lua voice, a performance and a checkpoint;
   - a .syx program change returns to W1;
   - out-of-range waves are refused.
4. **On the Pi:**
   - **Load:** `tests/hw/load.sh` at 16 TGs × 32 voices with all-W5 voices (the dearest:
     twice the rate plus a mask), against today's 47% peak.
   - **By ear:** a pad on each wave, a W3/W4 carrier's release (for the DC click), and
     one high, bright note per wave (for aliasing).
5. **The menus and docs:** the menu item, `docs/using_lua.md` (an example script), and
   `docs/configuring.md` for the performance field.

Estimates:
- Step 1: about a day, most of it the NEON kernel and its host test.
- Step 2: half a day to a day.
- Steps 3–5: about a day together.

## 6. Later, not in this plan

- **The TX81Z's other operator features**, each with its own value per operator, also
  kept outside the 156 bytes:
  - the fine frequency ratios (FINE, 0–15);
  - the fixed-frequency ranges;
  - EG shift.
- **A MiniDexed SysEx** for the waves (and those features), so an editor can set them;
  until then, scripts and the menus do.
- **Importing TX81Z voices** (VCED + ACED, 4 operators) into 6: possible for a few
  algorithms, a converter in `tools/`.
