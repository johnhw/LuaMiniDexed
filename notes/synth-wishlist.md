# Synth engine: wishlist

These extensions keep to pure FM and the DX7's heritage (the filters of §6 apart).
**All are built** (1-4 before; 5-8 and §2's extended mode added and built 2026-12-22)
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

**Built, the extended mode** (2026-12-22; docs/using_lua.md, "Algorithms of your own";
patch `synth-dexed-extalg.diff`; tests/host/extalg, tests/lua/algorithms.lua):
- A definition that doesn't fit the flag table (or says `extended = true`) compiles to
  a program (`compile_ext`, `md_algorithm_set_ext`, `FmCore::set_extended`): steps in
  any operator order, up to six sums held, an operator heard and modulating at once,
  and one feedback loop through 1-6 operators (`feedback = { from, to, level, trim }`).
- The loop runs a sample at a time (`FmOpKernel::compute_loop`), each operator on its
  own wave; a loop of one operator with no input uses the classic feedback kernel.
- A mark in the table's OP6 flags (0x08, which `set_algorithm` refuses) sends a voice
  to `FmCore::render_ext`, checked once a block in each engine's render; the mki and
  opl engines play extended algorithms with the msfa engine's operators.
- **Checked:** the DX7's 32, compiled in extended mode, render sample for sample as the
  classic engine; a loop of three against a reference; a loop with its feedback off as
  algorithm 4 at feedback 0; 12 refusals (host). On QEMU, the extended algorithms play
  on all three engines.
- **Pi 4 (.233), unused:** synthbench 1865-1872 ns against the §6 kernel's 1870-1886
  (same session), hash 350aa0e4. Tight presets: 16x32 at 192 kHz 97%, passed; 32x32 at
  96 kHz 95%, passed; 64x32 at 48 kHz "all notes on" 92%, 100% and 103% in three runs (two over), at the
  edge as before: the baseline's 86-102%, one run of four over; §6 and §7 the same.
- **Pi 4, used** (16 x 32 at 48 kHz, every voice on it; the TGs' time a block, all
  notes on): classic algorithm 1 about 500-560 us (26% of the budget); algorithm 1 in
  extended mode 580-670 us (29%: about 1.2x, the sums in buffers of their own); a loop
  through three operators 1220-1430 us (58%: about 2.5x).

**Built, the loops cheaper and several loops** (2026-12-22, after the above):
- **Why a loop costs more:** the classic kernels do a block per operator in four
  interleaved chains; a loop is one chain of dependent steps a sample at a time.
- **Done ahead, four at once:** a loop of operators on the sine with no inputs from
  outside is computed before its note (`FmCore::loop_jobs`, `Dexed::getSamples`), the
  loops of a group of four notes interleaved (`FmOpKernel::compute_loop_many`, as the
  perf patch's `compute_fb_many`). Other loops (another wave, an input) stay note by
  note (`compute_loop`). The same samples either way (tests/host/extalg: 11 programs,
  ahead against not; a one-unit error in the kernel shows at once).
- **Several loops:** `feedback` takes a list (`{ 2, 4, { from = 6, to = 6, level = 4 } }`),
  each loop with its own level and trim (in its step: `md_algorithm_set_ext` is now 1 +
  18 bytes a step), no operator in two. The first loop's state is `fb_buf_`, as before;
  the others' in `Dx7Note::fb_more_`, after the cold fields (the note still 21 cache
  lines), found by `FmCore::fb_more_offset`.
- **No cost unused:** the loops' work buffers are the TG's (`Dexed::loop_work`, made
  once), not on `getSamples`' stack: the first version, with them there, cost every
  voice about 0.5% (1878-1880 ns against 1861-1870). Now synthbench 1867-1870 against
  1859-1870 for the kernel before (three boots each, the same session), hash 350aa0e4:
  a note on a DX7 algorithm pays one compare a block.
- **Pi 4, used** (16 x 32 at 48 kHz, every voice on it, all notes on, the TGs' time a
  block; plain DX7 voices 567-632 us, 28%, in the same run):
  - algorithm 1 in extended mode: 562-653 us, 28% (was 29%: its feedback operator is
    done ahead now too);
  - a loop through three operators: 915-1089 us, 45% (was 58%: about 1.7x a plain
    voice, was 2.5x);
  - two loops through three operators each: 1183-1407 us, 58%;
  - three operators each on itself: 824-918 us, 39%.
- **Tight presets** (the same kernel): 16x32 at 192 kHz 95-99%, 32x32 at 96 kHz 99%,
  64x32 at 48 kHz 90-91%: all passed.
- **Left:** the loop kernel is at the core's limit for scalar code (four chains of
  dependent steps); NEON across the four chains would need the sine table gathered a
  lane at a time. Loops on other waves, or with inputs, are still note by note.

**Review (2026-12-23), fixed:** a program redefined while an audio core read it could be
read half old and half new (two copies swapped: two redefinitions within a block broke
it), and a step with no output then wrote out of bounds. Now one copy and a version
count: a reader copies it whole or tries again (8 times, then plays nothing for the
block), and each note keeps its copy for the block, so the loops done ahead, the
feedback job and the render agree; render_ext also passes by any step it could not play
safely. On the mki and opl engines a voice moving between its algorithm and an extended
one jumped in level for a block (their gains are kept in a scale of their own: now taken
across). Phase sums that wrap are now unsigned in the loop kernels and the tests (a
test's own signed one made GCC at -O2 turn its loop endless). A second review found:
a silent voice's gains survived an engine change (now every voice's are cleared), and
randomPhase took the extended path's gains on mki and opl for silence. Each TG's engine
keeps a copy of the program, read again only when its version changes, and the
extended path keeps its own gain (inverted) on mki and opl.
- Cost (2026-12-23): classic voices the same bit for bit on all three engines; synthbench
  on the Pi 1874-1883 ns against the pre-review kernel's 1872-1882 in the same session
  (hash 350aa0e4). Extended voices on the host: +0.6% instructions on msfa (the output
  the same bit for bit), +1.3% on mki and opl (their first block of a note now right).
  Loads (16x32, same session): extended algorithm 1 27-34% against 31-36% before, one
  loop 40-47% against 40-46%. The 32x32 at 96 kHz preset fails at 102-104% with both
  kernels: at the edge, as before.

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

## 5. Performance rule for everything from here (decided 2026-12-22)

- **The reference:** the basic 32 algorithms must run as fast as at lua-1.4.1 and
  lua-1.5 (tests/hw/synthbench.lua on the Pi, alternating kernels built from those tags
  and from the current tree, every hash the same). Phase D's cost when unused, 0.8% at
  first, is now about 0.5% (1870 against 1861 ns a note a block: e1b7b38, ac58c94,
  the per-block work cut to a word test and the cold fields moved out of the hot part).
- **Unextended voices:** the target is no cost at all from the extra filters, the extra
  algorithms and the waveshaping when a TG doesn't use them; under 5% is the limit.
- **The tight presets still fit:** after each feature, run the load test of the
  presets that sat close to 100% of the Pi 4's budget: 16 TGs x 32 notes at 192 kHz,
  32 x 32 at 96 kHz and 64 x 32 at 48 kHz. They should still fit at the same polyphony.
  Lowering polyphony a little to make room is possible, but the aim is that these
  basic, already optimised modes keep their speed.
- **The baseline (2026-12-22, .233, main c0369ac; logs in ~/build/tgperf):**
  - synthbench: 1867 ns a note a block (lua-1.4.1 2236; lua-1.5 about 1861, by f1c484b:
    `releasing.md`'s table). Every hash 350aa0e4.
  - load.sh, the longest chunk of each step (it varies by several % from run to run):
    16 x 32 at 192 kHz (chunk 1024): 97% at most, passed. 32 x 32 at 96 kHz (chunk 256):
    100% at most (1328 of 1333 us), passed. 64 x 32 at 48 kHz (chunk 256): "all notes on"
    86-102% over four runs, one of them over; f1c484b, before the synth work, 98% in each
    of three. So the synth work changed nothing measurable, but none of the three has
    any room left: a feature that costs an unextended TG anything shows here first.
- **Extended mode, if needed:** if a feature can't be kept that cheap otherwise, it goes
  behind an extended mode set for each TG, chosen once a block, not tested per sample.
  Prefer not to need it. Extended modes may cost more CPU, within reason.

## 6. Two new TG filter modes (medium)

**Built** (2026-12-22, e50adbd and 122e4f3; docs/configuring.md, the `filter` row):
`filter.mode` (`classic`, `svf`, `ladder`), `filter.drive`, `filter.output` (the SVF's
lowpass, bandpass, highpass, notch) and `filter.poles` (the ladder's tap), TG settings
that curves and the mod matrix move too; TG menu: Filter.
- `src/patches/synth-dexed-filters.diff`: PluginFx keeps its layout (its new `Mode` byte
  sits in padding) and runs the classic filter as before; the nonlinear modes are
  PluginFxNL, last in Dexed, run after it when `Mode` is not 0. (A first version put
  their state in PluginFx, which moved every member of Dexed after it: synthbench 0.45%
  slower, filter off. Moved, it measured as the old kernel.)
- Resonance: the classic curve up to 85% of the range, then on past self-oscillation
  in the top few steps (about 97-99). Near and past it, a least drive holds the level,
  so drive 0 is linear only below. Coefficients glide over each block.
- Host tests (`tests/host/filters`): the classic output bit for bit as before; the
  linear responses within 0.02 dB of the transfer functions; self-oscillation held
  (0.06-0.4 rms at any drive); finite and bounded with settings at random.
- On the Pi (`tests/hw/filterbench.lua`, one TG, ns a sample): classic off 9.3,
  classic 136, svf 56, ladder 85. The new modes cost less than the classic filter.
- Unused, no cost: synthbench 1869-1871 ns against the old kernel's 1869-1872 (A/B,
  the same session), hash 350aa0e4. Load tests: 16x32 at 192 kHz 97%; 32x32 at
  96 kHz and 64x32 at 48 kHz at the budget's edge on both kernels (32x32, three runs
  each: the worst chunks' means within 0.7%, old 100-101%, new 100-103%).
- **Not yet done:** listening tests, to settle the drive and resonance mappings
  (NL_* in PluginFx.cpp); 2x oversampling only if the aliasing is objectionable.

The brief: `notes-local/NL-SVF-and-SSL.md` (local, not in git). Both are TPT
(trapezoidal) filters with zero-delay feedback solved in closed form: no iterative
solver, one square root a sample, no other transcendental functions per sample.

- **NL-SVF:** a two-pole state-variable filter whose damping grows with amplitude
  (`D(b) = k*b + alpha*b*|b|`). Negative `k` self-oscillates, held by the nonlinear term.
  Lowpass, bandpass, highpass and notch all at once.
- **SSL (single-saturator ladder):** four TPT one-pole lowpasses with one softsign
  saturator, `v / (1 + D*|v|)`, at the input inside the resonance loop. Self-oscillates
  above `k = 4`.
  - A new patch option for SSL's output tap: -6, -12, -18 or -24 dB/octave.
  - Consider partial bass gain compensation as resonance rises.
- **Per TG, as the existing filter** (decided 2026-12-22): one filter state for each
  TG, never one for each voice (that would cost about 16 times as much per TG).
- **Common controls:** cutoff, resonance, drive. Cutoff and resonance should roughly
  match the existing TG filter's, so a patch sounds similar when its mode changes.
  Zero drive gives the linear TPT filter.
- **Safety:** cutoff held below Nyquist, parameters smoothed, resonance bounded when the
  nonlinear limit is off; `alpha >= 0`, `A > 0` (NL-SVF); `D >= 0`, `k >= 0` (SSL).
  Native sample rate first; 2x oversampling only if the aliasing is objectionable.
- **Bench them**, and **the existing filter must not get slower** for adding them (the
  mode chosen once a block, a separate loop for each).
- **Test:** frequency response, modulation, self-oscillation, numerical stability, and
  by ear, before the parameter mappings are final.
- **Review (2026-12-22), fixed:** a mode change from Lua raced the audio core's block
  (the mode is now asked for, and taken at the start of the next block); going back to
  the classic mode played on its state from before (now cleared). **Unsettled:** the
  ladder's drive also raises the level (no make-up gain): decide by ear on the Pi
  whether drive should keep the loudness.

## 7. Waveshaping: morphing between two tables (medium)

- Custom operator waves from Lua already exist (table waves, `notes/waves.md`).
- **Wanted:** an operator that interpolates between a pair of tables, with the mix set
  by the mod matrix or a controller, at audio rate where needed (an interpolated curve,
  as the curves system does). The aim: something like the CZ-101's sounds.
- Same rules: unused, bit for bit as now and no slower.

**Built** (b2a9cd1; `notes/waves.md` §2.6):

- A table wave with a second table morphs between the two by the operator's amount,
  the mix gliding in a line across each block. The amount is the blends' amount, so
  velocity and the `opN.amount` routes (an envelope, an LFO, the mod wheel, a script)
  move it with nothing new; moving it never rebuilds a table.
- Built-in: `czsaw`, `czsquare`, `czpulse`, `czdouble` (the sine to the shape, `count`
  harmonics); scripts: `waves.define_morph(name, a, b, param2, label)`.
- Host: `tests/host/waves` (without a second table the table's kernel sample for
  sample; 0 the first table, 99 the second; the line across a block; feedback); a
  render of the mod wheel sweeping `czsaw`: a sine (harmonics at -66 dB) to a saw (-6,
  -10, -13 dB...).
- Pi, unused: synthbench 1867-1870 ns against the §6 kernel's 1869-1871 (same session,
  hash 350aa0e4). A first version passed the morph state as an extra kernel argument:
  1871-1877, so it was restructured. Tight presets: 16x32 at 192 kHz 98% (passed),
  32x32 at 96 kHz 99% (passed), 64x32 at 48 kHz 100% (failed), as at the edge before.
- Pi, used everywhere (16x32 at 48 kHz, all six operators): `czsaw` 83% peak against
  `all` (one table) 61%.
- Not yet done: listening on the Pi; a morph through more than two tables (closer to
  the CZ's DCW, which brings the higher harmonics in later rather than all at once).
- **Review (2026-12-22), fixed:** a glide stopped short of its amount (within a block's
  step: it now lands on it); the change counter's write and read were not ordered (now
  release and acquire: patch `serial`); operators on a wave with no second parameter
  took a table slot each for leftover values (now keyed as 0). **Left as is:** the mix
  starts again from the amount at a legato note or a voice refresh, as a blend does.

## 8. Lua demos (small)

**Built** (4393844): `examples/scripts/dx7eg.lua` and `examples/scripts/lfos.lua`.

- **The DX7 EG in Lua.** The model ports Synth_Dexed's `env.cpp` (ACCURATE_ENVELOPE,
  `levellut`, the statics, `sr_multiplier`, the attack's jump to 1716) and gives the
  engine's level at every 64-sample block.
  - **Bit-exact:** `tests/host/dx7eg` checks it against `env.cpp` itself for 300 random
    EGs of 3000 blocks (rates, levels, output levels, rate scaling, 44.1-192 kHz, key ups
    at random), with no difference.
  - **How it drives the sound:** each operator's own EG is opened up (levels 1-3 at 99,
    rates 2-3 at 99, rate 1 kept so that the attacks rise together). The script moves
    `opN.gain` by the difference, as a linear curve, starting half a buffer early. At a key
    up both EGs are taken to the moment and released.
  - **Cost:** an EG is a few straight runs (a decay is one; an attack is one per 2^24 of
    level, about 6 dB), so a curve is 2-25 points. On the Pi 4 a note-on for six
    operators takes 0.7-0.9 ms, and a key-up about the same. Stepping block by block took
    85 ms.
  - **As heard** (`tools/render/dx7eg-compare.lua`: a sine carrier on two TGs, the gain
    read once per 256-frame block, coarser than the Pi's 128):
    - mean difference 0.02-0.18 dB over ten EGs (E.PIANO, brass, pad, slow attack,
      percussive, an L1-0 wait, rate scaling 7, velocity 30 with KVS 7, output level 60,
      a release level of 50);
    - past the first 30 ms, worst 0.16-0.55 dB;
    - inside the first block of an attack, up to 2.8 dB (a block's gain cannot follow it
      within the block).
    - The limits are the gain's 0.75 dB steps and the once-a-buffer reading.
  - **Not covered:** the DX7II's EG shift, and the amplitude modulation's depth (it scales
    with the operator's own EG level, now the top). A curve moves a whole TG, so the
    script plays each note on a TG of its own (Voices 1-8). The script takes its channel's
    notes itself: they go without the velocity curves.
- **Several LFOs** (`lfos.lua`): LFOs 4-8 on one TG.
  - Two operators' gains move against each other (a sine and a triangle half a cycle on).
  - A smooth random LFO drifts the detune and pan.
  - A key-synced 5.5 Hz vibrato goes through a source of the script's own (LFO 8 times
    the mod wheel).
  - A triangle in time with the tempo moves the cutoff.
  - Menu: TG, Depth, Speed, On. The performance's LFOs 4-8 are given back when it is off.
- **Checked:** both run on the Pi 4 (.233), loaded from the console:
  - the gains follow the curves;
  - three TGs share the notes, and a fourth note takes the oldest;
  - op2 and op4 move as 8 × LFO 5 and 8 × LFO 6;
  - off restores the voices and the matrix.
- **QEMU:** `test examples` passes, 198 checks, re-frozen for the new checks.

- **DX7 envelopes in Lua:** show that a script can reproduce the DX7's EG pretty much
  exactly (rates, levels, the curve shapes and timing) driving a level through the
  curves system. Mostly a demo script, but check that it's possible, and measure how
  close it comes to the engine's own EG.
- **Several LFOs:** a demo script that uses several LFOs at once, effectively (the
  matrix LFOs, key sync, op gains and so on).

## Not wanted

- **8 operators (FM-X).** It would change the voice format, SysEx and editor, and
  roughly double the CPU per note.
- **FS1R formant operators.** A different synthesis (`notes/waves.md` §10).
