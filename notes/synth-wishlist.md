# Synth engine: wishlist

These extensions keep to pure FM and the DX7's heritage. **Sections 1-4 are built**
(December 2026: the plan's Phases B and D, notes/plan-2026-12.md); each says what was
built and what was left, and the rest of the text is the wish as written. The
rule for each is the one the engine already follows: **with the feature unused, the
output is the DX7's, bit for bit.** Each new voice field goes in the operator extension
block (`notes/waves.md` §5), never in the DX7's 156 bytes.

## 1. From the DX7II and TX802 (small)

**Built** (4e25d51; docs/configuring.md, "Beyond the DX7"): the extension's format 2,
13 bytes an operator. `random_pitch` (0-7, up to 1.2 cents x N), `pitch_eg_range` (8,
2, 1, 1/2 octaves: the DX7's span is already 8, so there is no wider setting) and
`pitch_eg_velocity` are the voice's (in OP1's block); `key_curve` (1-16) an operator's,
the curves set by scripts (`synth.key_curve`).
Decided (2026-12-22): curves stay defined by scripts. A script may load them from a
file; `synth.key_curve` takes effect at once (the next note on), so curves can change
at runtime. The pitch EG range without a x2 setting, and the patch editor playing key
curves flat and algorithms 33-64 as 1, are accepted as they are. Unused, bit for bit the DX7's
(tests/host/dx7ii).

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

**Built, the cheaper first step** (docs/using_lua.md, "Algorithms of your own"):
algorithms 33-64 from Lua (`algorithms.define`), compiled to the engine's flag table
and checked again in C++; the voice byte goes to 63; a packed bank keeps the
definition's `dx7` fallback. No third buffer and no multi-operator loops: three
separate pairs are refused. All 32 DX7 algorithms compile back to their own bytes, and
a copy of 5 as 33 renders as 5 on every engine (tests/lua/algorithms.lua). What
follows was the state before.

**Was not implemented.** The engine has the DX7's 32 algorithms only, in a fixed table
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

**Decided (2026-12-22): wanted next, in an "extended mode".**
- Feedback loops through several operators, the third scratch buffer, and the means
  to customise both from Lua (which operators the loop runs through, its level).
- No cost unless enabled: algorithms 1-32, and 33-64 as built, must render exactly as
  now and as fast as now (synthbench on the Pi, against a kernel without it). Only a
  voice (or TG) that turns extended mode on pays for the loop and the extra buffer,
  e.g. a separate render path chosen once a block, not a test per sample.

## 3. A second LFO, defined in Lua (small, mostly there)

**Built** (b70a8ee): the `op1.gain`-`op6.gain` audio-rate targets (0.75 dB steps,
`synth.op_gain`) and `key_sync` for the matrix LFOs. Per-note phase was not.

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

## 4. Game controllers over USB (small to medium)

**Built** (merged at 2332f1a; docs/configuring.md, "Game controllers"): `upad1`-`upad4`,
`gamepad.lua`, the `gamepad` hook, bindings in the settings and performances, and the
pads as modulation sources.

Not strictly the synth engine, but a controller for it. Circle already has the
drivers, and they are compiled into our build (`lib/usb/usbgamepad*.cpp`): generic
HID pads, wired Xbox 360 and Xbox One, PS3, PS4 and Switch Pro.

- **Each pad is a device**, `upad1`, `upad2` and so on. A status callback receives
  a `TGamePadState`:
  - the axes: both sticks, and the triggers as analog values;
  - the buttons, as a bitmask. A known pad has one mapping (`TGamePadButton`),
    so A is Cross on a PS4 pad.
  - Some pads also have rumble and LEDs.
- **C++ (a shim, about 100 lines, on the pattern of `src/midi/pckeyboard.cpp`):**
  - find each `upadN` when the USB devices change, and install the status callback;
  - copy each state into a snapshot, because the callback runs in USB interrupt
    context;
  - a native, `md_gamepad_state(n)`, reads the snapshot: the axes, the buttons,
    the properties (known mapping, LED, rumble), and a count of changes;
  - natives for rumble and LEDs, as feedback for a script.
- **Lua (`gamepad.lua`, on the pattern of `pckeyboard.lua`):** it polls the
  snapshot from the main loop, and a script can override every part of it.
  - **A script sees each change first:** `hooks.on("gamepad", fn(state, pad))`, and
    returning true uses the change up. `M.Enabled = false` turns the module off.
  - **The default interface, with no settings:**
    - the D-pad drives the menus as the PC keyboard's arrows do: up and down turn,
      right selects, left goes back;
    - A selects, B goes back, and Back/Select goes home;
    - LB and RB step the TG, and LT and RT step the program;
    - **Start runs `panic`**, the same action as everywhere else. With the menus
      on the HDMI screen, menukeys.lua has each button first, as it does the keys.
  - **User-defined mappings in the settings** (`input.gamepad`), as `M.Bindings`
    does for the keyboard:
    - any button to any action (`actions.lua`), by the buttons held with it;
    - each analog axis (sticks, triggers) as a mod matrix source
      (`modmatrix.source`): `pad1.left_x`, `pad1.lt` and so on, from 0 to 1 (a
      stick from −1 to 1), with a dead zone and a response curve (`response.lua`).
      A route sends it anywhere: cutoff, pitch bend, `opN.amount`, a mix of
      two TGs (a vector stick, as on a Wavestation).
    - a button as a note, or as a CC sent on (a sustain from a shoulder button).
  - **A performance can carry its own mapping**, as it carries its mod matrix.
- **Limits:**
  - Wired only: Circle has no Xbox wireless adapter, and no Bluetooth HID.
  - Xbox Series X|S pads speak the Xbox One's protocol, but Circle knows pads by
    USB vendor and product ID: test before claiming them.
  - A generic HID pad has no known mapping, only its raw axes and buttons in order:
    a small table per pad (by vendor and product ID) maps them, in Lua.
- **Tests:** a host test of the mapping from recorded states. A QEMU test can't
  plug in a pad, so a native would push a state into the snapshot, as
  `md_fs_note` does for FTP.

## Not wanted

- **8 operators (FM-X).** It would change the voice format, SysEx and editor, and
  roughly double the CPU per note.
- **FS1R formant operators.** A different synthesis (`notes/waves.md` §10).
