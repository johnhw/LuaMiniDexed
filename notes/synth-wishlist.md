# Synth engine: wishlist

These extensions keep to pure FM and the DX7's heritage. None of them is built yet. The
rule for each is the one the engine already follows: **with the feature unused, the
output is the DX7's, bit for bit.** Each new voice field goes in the operator extension
block (`notes/waves.md` §5), never in the DX7's 156 bytes.

## 1. From the DX7II and TX802 (small)

- **Random pitch.** Each note-on gets a small random detune, as the TX802's random
  pitch fluctuation does: one depth per voice, 0–7.
  - Synth_Dexed already has the hook: `dx7note.cpp` has `// TODO: pitch randomization`
    at note-on.
  - The per-note pitch offset (`synth-dexed-notes.diff`) can carry it, so the engine
    does no extra work per sample.
  - It livens up unison and pads. Lua could do it today through the per-note pitch
    offset, but in the engine it would travel with the voice.
- **Pitch EG range and velocity switch.**
  - The DX7II sets the pitch envelope's span to 8 octaves, 2, 1 or half an octave. The
    DX7 is fixed at about 4.
  - Its velocity switch scales the pitch envelope by velocity.
  - Both are a scale factor in `pitchenv.cpp`, plus a byte in the extension block.
- **Fractional level scaling.** The DX7II's per-key output-level scaling for each
  operator, in place of the DX7's two curves around one breakpoint.
  - It fits the curves system: Lua defines a curve over the keys, and C++ applies it as
    a 128-entry table per operator at note-on.
  - The cost is per note, not per sample.

## 2. User-defined algorithms (medium)

**Not implemented.** The engine has the DX7's 32 algorithms only, in a fixed table
(`FmCore::algorithms[32]`). A voice's algorithm byte is held to 0–31
(`synthengine.cpp`, `VoiceByteMax`).

- A full plan was written and shelved: `notes/algorithms-plan.md` at commit e7510f4.
  To read it: `git show e7510f4:notes/algorithms-plan.md`.
  - Lua describes an algorithm as a graph and compiles it to the engine's flag bytes.
  - It adds a third scratch buffer, and feedback through more than one operator.
  - Algorithms 1–32 stay exactly as they are.
- **Why it was shelved:**
  - The 32 cover nearly every useful 6-operator shape.
  - The new sounds would come mostly from multi-operator feedback loops, the costliest
    part, with no reference to tune them against.
  - The operator waves gave more sound for less work.
- **A cheaper first step:** routings without multi-operator feedback, as on the SY77,
  whose 45 algorithms are mostly new routings. That needs only the flag table, built
  from Lua, and perhaps the third buffer.

## 3. A second LFO, defined in Lua (small, mostly there)

Most of it exists:

- `modmatrix.lua` has 8 Lua-defined LFOs. Each has a shape (sine, triangle, saw, square,
  random, or smooth: a random drift), a rate in Hz or locked to the tempo, and a phase.
- A route sends an LFO to any numeric TG target through `curves.lua`. The curve runs
  in the audio loop, once per buffer, with levels smoothed within the buffer.
  - The targets include pitch bend, cutoff, volume, pan, detune and `opN.amount` (a
    wave's amount).
- A note-on hook that restarts the LFO gives key sync, which is what the DX7's LFO
  sync does: one LFO per voice, restarted at a note-on.

What's missing for a true "LFO 2":

- **Per-operator level at audio rate.** `op3.level` is a voice parameter, so a route
  sets it in steps at each update. The smallest addition is a per-TG,
  per-operator gain offset, like `synth.amount_offset`, exposed as an audio-rate target
  `opN.gain`.
  - That gives each operator its own tremolo or timbre movement from any Lua LFO,
    curve or controller.
  - It's one multiply per operator per block, in the place where the amplitude
    modulation is applied now.
- **Per-note phase.** All of a TG's notes share the curve, as all of a DX7 voice's notes
  share its LFO. A separate phase for each note would be a new engine feature, and it
  isn't DX7 heritage.

## Not wanted

- **8 operators (FM-X).** It would change the voice format, SysEx and editor, and
  roughly double the CPU per note.
- **FS1R formant operators.** A different synthesis (`notes/waves.md` §10).
