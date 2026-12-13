# Lua-defined algorithms: a plan

The goal is to let a Lua script define FM algorithms beyond the DX7's 32: how the
6 operators modulate each other and which ones are heard. It includes more held
signals than the engine has today, and feedback through more than one operator.
Algorithms 1–32 stay exactly as they are, so every DX7 voice sounds the same.

**Shelved.** The benefit is small for the work: the 32 algorithms already cover nearly
every useful shape of 6 operators; the new sounds would come mostly from feedback loops
through several operators, the costliest part, with no reference to tune them against;
and no patch library would use them. Operator waveforms (`waveforms-plan.md`) widen the
sound more for less. The range checks of §3 step 1 are done and stay.

Nothing else here is implemented.

## 1. What the engine does today

**The table.**
- `FmCore::algorithms[32]` (Synth_Dexed `fm_core.cpp`) holds one flag byte per operator.
- The bits of a flag byte:

  | Bits | Meaning |
  |---|---|
  | 0–1 | where the output goes: 0 the audio output, 1 or 2 a scratch signal |
  | 2 | add to that signal (rather than replace it) |
  | 4–5 | the scratch signal that modulates this operator (0: none) |
  | 6–7 | this operator feeds back onto itself |

- The engine renders 64 samples at a time (`_N_`, a block). In each block the operators
  run in a fixed order, OP6 first and OP1 last. A modulator must therefore have a higher
  number than the operator it modulates. That holds for all 32 DX7 algorithms.

**Limits.**
- **Two scratch signals** (`buf_[2]`, one per engine). This is enough for every DX7
  algorithm, but not for every shape. For example, three parallel pairs whose modulators
  all run before their carriers would need three signals held at once.
- **One feedback loop, on one operator.** The voice has one feedback level (0–7) and one
  feedback history per note (`Dx7Note::fb_buf_[2]`).
  - msfa and opl treat every loop as one operator feeding back onto itself. Their
    render loop has a "todo: more than one op in a feedback loop".
  - Algorithms 4 and 6 really loop through 3 and 2 operators. Only the mki engine plays
    them that way, with code written for those two algorithm numbers (`compute_fb3`,
    `compute_fb2`).
- **Carriers** come from the table (`get_carrier_operators`). Voice stealing, "notes
  playing" and the all-modulator rate and level helpers use them.
- **The voice keeps one algorithm byte**, offset 134:
  - In a single-voice dump it is a full byte, so 0–127 fits.
  - In a packed 32-voice bank it is 5 bits (`& 0x1f`), so 0–31 only.
- **Range checks.** Since this plan's first commit, `CMiniDexed::LoadVoice` and `WriteVoice`
  hold every voice byte to its range, and the algorithm to 0–31 (`VoiceByteMax`). This is
  the check that grows with the table (§3, step 2).

**Parameter scaling is not affected.**
- An operator's modulation depth depends only on its output level and its envelope,
  whatever the algorithm.
- Signals into one operator are summed, as on the DX7.
- Nothing scales for the number of carriers: algorithm 32 is simply louder than
  algorithm 1, as on a DX7.

A new algorithm therefore needs no new scaling. Feedback through several operators is the
one exception, in §4.

## 2. The design

The work splits between Lua and C++:
- **Lua** describes an algorithm as a graph, checks it, and compiles it into a short
  program.
- **C++** checks the program again and runs it in the render loop.

This follows the project's rule: what's configurable lives in Lua, and only the
per-sample work is C++.

### 2.1 How a script describes an algorithm

```lua
local alg = require "algorithms"

alg.define(33, {
	name = "3 pairs",
	-- op = { the operators that modulate it }
	mod = { [1] = { 4 }, [2] = { 5 }, [3] = { 6 } },
	out = { 1, 2, 3 },			-- the carriers
	feedback = { 6 },			-- one operator onto itself
	dx7 = 5,				-- the nearest classic algorithm (§2.5)
})

alg.define(34, {
	name = "loop 4-5-6",
	mod = { [1] = { 2 }, [2] = { 3 }, [4] = { 5 }, [5] = { 6 } },
	out = { 1, 4 },
	feedback = { { 4, 6 } },		-- OP4's output back into OP6: a loop of 3
	dx7 = 4,
})
```

The notation:
- `mod[i]` lists the operators whose outputs are summed to modulate operator i.
- `feedback` lists loops:
  - A plain number is an operator feeding back onto itself.
  - `{ from, to }` is from's output sent back into to. It closes the loop
    to → … → from, so to must already reach from through `mod`.
- Classic algorithms 1–32 are built in and can't be redefined.
- `alg.define` returns `true`, or `nil` and a message such as "OP3 modulates itself
  outside a feedback loop", "OP2 is heard and modulates nothing" or "no carrier".
- Definitions come from `SD:/lua/algorithms.lua`, which runs at boot, or from any script,
  including one sent by SysEx. A slot keeps its number, so a voice using algorithm 40
  finds it again after a reboot.

### 2.2 The compiled program (Lua)

`algorithms.compile(def)` does all the work except the render itself:
1. **Order the operators** (a topological sort), every modulator before the operators it
   modulates. Ignoring the feedback edges, the graph must have no cycles. The order no
   longer has to be OP6 → OP1, so a definition can number its operators freely. The sort
   works depth first from each carrier, so a modulator runs just before what it
   modulates and few signals are held at once.
2. **Allocate the scratch signals**, like registers:
   - A signal is taken when a modulator's output is first written, and freed once the
     last operator it modulates has run.
   - Several modulators of one operator share a signal: the first writes it and the rest
     add to it. This is how the DX7 table already works.
   - If more signals are needed than the engine has (§2.3), the definition is refused
     with a message saying so.
3. **Group feedback loops.** The operators of one loop run together, sample by sample
   (§2.4). Each loop is one step of the program.
4. **Emit the program**, up to 6 steps, each one of:
   - `{ op, in_signal, out_signal, add }`, or
   - `{ loop, ops[2..6], in_signal, out_signal, add, trim }`
5. **Note the carriers:** a 6-bit mask.

Classic algorithms 1–32 go through the same compiler in a test, and must produce exactly
today's table (§5). That checks the compiler against 32 known answers.

### 2.3 Extra signal buffers (C++)

- `FmCore::buf_[2]` becomes `buf_[MaxSignals]`. Four is enough: with 6 operators and at
  least one carrier, no shape needs more than 4 held at once.
- **Memory:** each signal is 64 × 4 bytes = 256 bytes per engine. Every TG has three
  engines (msfa, mki, opl), so 2 more signals cost 512 bytes per engine, about 25 KB for
  16 TGs.
- **CPU:** none. A step reads and writes one signal, whichever it is.
- `has_contents[3]` becomes `[1 + MaxSignals]`.
- The step format is new: 3 bits for the input signal, 3 for the output, an add bit and a
  loop index. It is a small struct per step rather than the packed byte, which stays for
  the classic table.

### 2.4 Feedback through more than one operator (C++)

**What one loop needs.**
- **Per-sample order.** Within a block, every operator of a loop must be computed one
  sample at a time. Processing them a block apiece would delay the feedback by a block
  (1.3 ms) and change the sound.
  - `EngineMkI::compute_fb3` already does this for algorithm 4, written for those three
    operators. The plan replaces it with one kernel for a chain of 1–6 operators:
    `compute_loop (out, ops[], n, in, gains, fb_hist, shift, add)`.
  - The kernel takes the engine's own sine and gain functions as template parameters,
    so msfa (`Sin::lookup`), mki (`mkiSin`) and opl (its log-sine table) share it.
  - Each sample: the last operator's averaged output (the two-sample average the
    1-operator loop uses) is scaled by the feedback level and added to the first
    operator's phase; then each operator in the chain modulates the next.
  - The loop's input signal, if any, modulates the first operator, as `compute` does.
- **History per loop.** `Dx7Note::fb_buf_[2]` becomes `fb_buf_[MaxLoops][2]`, cleared
  where it is cleared today. `MaxLoops = 3` costs 16 bytes more per note.
- **Feedback levels.**
  - The voice has one feedback byte, 0–7, and stays DX7-compatible. Every loop of an
    algorithm follows that byte.
  - Each loop's definition may add `trim = -k`, which shifts by k more and so makes the
    loop quieter.
  - Loops of 2–3 operators need the trim. mki already shifts its multi-operator loops by
    2 more (`feedback_shift + 2`), because a longer chain feeds back harder at the same
    level.
  - The compiler gives a loop of n operators a default trim of -(n-1). This is a starting
    point to tune by ear against mki's algorithms 4 and 6.
  - Separate per-loop levels would be new voice data outside the DX7's 156 bytes, so they
    are left for later (§6).
- **Cost.**
  - A per-sample chain is slower than block kernels, roughly as slow as mki's
    `compute_fb3` today.
  - Only algorithms with multi-operator loops pay it.
  - Measure with `tests/hw/load.sh`: 16 TGs × 32 voices on such an algorithm, against
    today's 47% peak.

**The classic algorithms keep their exact behaviour.**
- They keep their current code paths, including mki's special cases for algorithms 4, 6
  and 32 and msfa's single-operator approximation of 4 and 6.
- The new kernel runs only for slots 33 and up, so no existing voice changes by a sample.
- Playing classic 4 and 6 through the new kernel would be a separate, opt-in choice.

### 2.5 Storage and compatibility (Lua)

- **Single-voice dumps, performances and Lua patch tables** carry the algorithm byte
  (0–127) as it is.
  - `patch.lua` may also accept `algorithm = "3 pairs"` and look the name up, so a
    performance file stays readable.
- **Packed 32-voice banks** hold 0–31 only, and loading keeps masking with `0x1f`: some
  third-party banks have junk in the spare bits.
  - Saving a voice whose algorithm is 33 or above writes the definition's `dx7` fallback
    and logs it.
  - A DX7 plays the bank sensibly, and the exact voice lives on in single dumps and
    performances.
- **An undefined slot**, such as a voice using algorithm 40 on a card without its
  definition, plays as algorithm 1 and logs once. It never plays silence or garbage. C++
  enforces this, not just Lua.
- **SysEx parameter changes** can only send 0–127 for byte 134, so the slots are 0–127.

### 2.6 Safety across cores (C++)

The render runs on cores 1–3 and reads the algorithm every block. Lua defines algorithms
on core 0.

- **C++ checks every program it is given**, whatever Lua checked:
  - every signal number is in range, and every input is written earlier in the program
    (or within the loop);
  - each operator appears exactly once;
  - loop operators are consecutive and loop indices are below `MaxLoops`;
  - at least one step writes the output.

  A bad program is refused (`md_algorithm_define` returns -1), so the bug class fixed in
  this plan's first commit can't come back through a definition.
- **Slots are double-buffered.** Each slot has two program copies and an index:
  1. Lua's write fills the idle copy.
  2. It then flips the index with a release store.
  3. The render loads the index (acquire) once per block.

  A block sees either the old or the new program, never half of each. A note that is
  playing when its algorithm is redefined continues on the new program from its next
  block.
- **The carrier masks** (`get_carrier_operators`) are read from the same slot.

### 2.7 The native API (C++)

| Function | What it does |
|---|---|
| `md_algorithm_define (slot, steps, n, carriers)` | 0, or -1 if the program is refused; slots 32–127 only |
| `md_algorithm_clear (slot)` | the slot plays as algorithm 1 again |
| `md_algorithm_max ()` | the highest defined slot, for the range checks |

Lua's `algorithms.lua` wraps them. The engine side is a new patch in `src/patches/`,
`synth-dexed-algorithms.diff`, applied like the others by `apply-synth-dexed.sh`.

## 3. Steps, each tested and committed

1. **The range checks: done.** Every voice byte is held to its range in `LoadVoice` and
   `WriteVoice`, with the test `tests/lua/voicerange.lua`.
2. **The engine reads a program, not the flag table.** Only the 32 classic programs
   exist, and the signals become 4.
   - No sound changes. Every QEMU hash must be unchanged, which is the test.
   - `VoiceByteMax` reads `md_algorithm_max` for byte 134.
3. **Defining a slot from C++ and Lua.** Add `md_algorithm_define`/`clear`/`max`,
   `algorithms.lua` (single-operator feedback only) and the C++ checks. Tests:
   - the compiler reproduces all 32 classic tables;
   - bad definitions are refused with their messages (Lua), and bad programs too
     (calling the native function directly);
   - a 3-signal shape renders and hashes;
   - redefining a slot during a note is safe.
4. **Multi-operator loops.** Add the `compute_loop` kernel for msfa, mki and opl, the
   loop history per note and the trims.
   - Test a 2- and a 3-operator loop: hash, stability at feedback 7, and silence at 0.
   - Load test on the Pi.
5. **Storage.** Covers names in `patch.lua`, the bank-save fallback, undefined slots and
   `SD:/lua/algorithms.lua` at boot.
   - Test round trips through a single dump, a performance and a bank (the fallback is
     written).
6. **The UI.** The menu's algorithm range comes from `md_algorithm_max`, and a defined
   slot shows its name. Update `docs/using_lua.md` with an example script.

Estimates:
- Steps 2–3: a day or two.
- Step 4: a day or two, most of it tuning loop levels by ear.
- Steps 5–6: half a day each.

## 4. Risks

- **Loop levels.** Without a reference instrument there is no "right" sound for a
  3-operator loop at level 7. The trim defaults are a judgement call; making the trim
  part of the definition lets a script override them.
- **CPU with long loops.** A 6-operator loop is run sample by sample. It is a worst case
  to measure, and it could be refused if it costs too much.
- **Interchange.** Voices using slots 33 and up are portable only between MiniDexeds that
  load the same definitions. The `dx7` fallback keeps them playable elsewhere.
- **Engine opl.** Its gain scale differs. Loops there need their own trim check, or
  multi-operator loops could be refused on opl at first.

## 5. Equivalence tests

- Compile algorithms 1–32 from graph descriptions written out in a test, and compare
  them byte for byte with the classic table's meaning (order, signals, add flags,
  feedback operator).
- Every existing QEMU hash stays unchanged after steps 2 and 3, before any slot is
  defined.
- Define slot 33 as an exact copy of a classic algorithm with single-operator feedback
  (e.g. 5). A note played on 33 and on 5 must give the same audio hash on msfa, mki and
  opl.
- **Not yet covered:** a multi-operator loop that copies classic 4 or 6 against mki's
  hand-written versions. They should match if the kernel is written to their order.
  That would be the first check of the loop kernel; any difference is to be explained
  before tuning.

## 6. Later, not in this plan

- Per-loop feedback levels as TG parameters stored with the performance, outside the
  DX7's 156 bytes.
- Operators other than sine, such as FS1R or TX81Z waveforms. That is a kernel change
  per waveform and new voice data.
- 8 operators (FS1R-style): a new voice format and note engine, a project in its own
  right.
