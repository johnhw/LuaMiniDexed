# Synth engine: wishlist

These extensions keep to pure FM and the DX7's heritage, with exceptions: the filters of
§6, and the CZ-styled waves of §7 and §9 (phase distortion is Casio's, dynamic
waveshaping not Yamaha's either).
**1-8 are built** (1-4 before; 5-8 and §2's extended mode added and built 2026-12-22;
§9, the table modes, is planned, not built)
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

**Now one way of playing them** (2026-12-23, the user's decision after the code review):
every algorithm of a script's is a program of the extended mode's
(`algorithms.compile`, `md_algorithm_set`, `FmCore::set_extended`). The flag-table
compiler below, its rules of what fits, the native and the 96 rows of table are gone,
and `synth-dexed-algorithms.diff` with them. A definition that fitted before sounds the
same on msfa; on mki and opl it now has msfa's operators. The DX7's 32 are the engine's
own table, as ever; the test for a script's is the algorithm's number.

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

**Widened to 33-128 (2026-12-23):** the script slots now run to 128, the most a voice
byte's 7 bits hold (`FmCore::Algorithms` = 128; `algorithms.Last`). The cost is static
memory only, about 7.6 KB (96 slots of table, extended program and version, against 32):
nothing per TG or per note, and the classic path reads the table as before. An
undefined slot still plays as algorithm 1; a packed bank still keeps the `dx7` fallback.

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
  the CZ's DCW, which brings the higher harmonics in later rather than all at once). Planned in §9.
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

## 9. Table modes: wavetable, phase distortion, waveshaper (medium)

**Planned (2026-12-23), not built; revised the same day** (WS built from WT tables, no
kernel of its own). An operator's tables can be used in three distinct ways, each a
sequence of up to 8 tables swept by the operator's amount. It
grows out of §7 (a morph is a wavetable of two) and the CZ-101 question: a crossfade
brings every harmonic in at once, but the CZ's DCW brings the higher ones in later.
Both new modes do that.

### The three modes

φ is the operator's phase after its FM input is added, so every mode takes FM as the
sine does. `S(x)` is the table at sequence position x (below). The output is scaled
by the operator's gain as every wave's is.

| Mode | Output | A table holds |
|---|---|---|
| **WT**, wavetable | `S(x)(φ)` | a waveform, read by phase (as today's tables) |
| **PD**, phase distortion | `sin(2π (φ + S(x)(φ)))` | a phase displacement, read by phase |
| **WS**, waveshaper | `S(x)(sin 2πφ)` | a transfer curve over -1..1 (built as WT tables, below) |

- **WT** is today's morph with more tables: a spectrum that moves through up to 8
  shapes (a PPG or Waldorf style scan).
- **PD** bends the phase before the sine, as the CZ does. A displacement D(φ) is
  `f(φ) - φ` for the CZ's bending function f (its knee at d: `φ/(2d)` below d,
  `½ + (φ-d)/(2(1-d))` above, the sine at d = ½). A smooth D scaled by a depth m is
  phase modulation by D's shape with index m, so the harmonics come in progressively.
  It is FM by a modulator of any shape, inside one operator.
- **WS** shapes the sine after it. A sum of Chebyshev polynomials gives exact harmonic
  amounts at full drive, and `T(a x) / a` grows the k-th harmonic about as aᵏ, so a
  rising drive brings the higher harmonics in later (dynamic waveshaping, as Le Brun
  describes it). The operator's sine is always full scale before its envelope, so the
  drive has to be in the curve, not in the input level.
- **WS needs no kernel of its own.** With the drive in each table, a WS operator plays
  `T_k(sin 2πφ)`, neighbouring curves mixed; each `T_k(sin 2πφ)` is a fixed waveform of
  φ, and mixing curves after the sine is mixing those waveforms. FM input only moves φ,
  so that holds with it too. WS is therefore WT with tables Lua builds: the same
  output, no engine work. And a Chebyshev curve of order n on a sine has exactly n
  harmonics, so the tables are built from harmonic amounts, band-limited from the start
  (a shaper kernel reading a curve by amplitude would alias more).
- **PD keeps its kernel.** Mixing two displacements and then taking the sine is not
  mixing the two waveforms: mixing the phase moves the CZ's sharp edge from one place
  to the next, while mixing waveforms fades one edge out as another fades in, which at
  8 steps would be heard as two edges. The moving edge is phase distortion's point.
- **Why here:** the TG filter is one a TG, shared by its notes. WS and PD give each
  note a smooth brightening on its own envelope, with no filter a voice. And their
  sweeps brighten steadily, as an analogue filter does, where FM's harmonics wax and
  wane as the index rises (its "wobble"): a new kind of sound here, not one the six
  operators already make. One operator does a sweep an FM pair would.
- **The 8-table WT itself** matters most as the base the others build on: as a scan
  through spectra it is less use in FM than in a PPG, since most operators are
  modulators, and a modulator scanning through spectra is a messy one.

### The sequence: up to 8 tables, swept by the amount

- An operator on one of these waves has a list of 1 to 8 table slots. The amount (p1,
  0-99, as 0 to 1) is the position: with N tables, x runs from table 1 to table N, and
  between two neighbours the kernel interpolates linearly: `S(x) = T_i + (T_{i+1} - T_i) f`.
  N = 1 is a fixed table: the amount does nothing.
- **Depth and drive go in the sequence, not in the kernel.** Lua builds the tables
  from a parametric definition sampled at N points: PD's tables are the CZ's
  displacement at N knees (d from ½ down to the definition's least), so the knee moves
  as the CZ's does, piecewise; WS's are `T(a_k x) / a_k` at N drives, the first the
  sine itself. So no mode needs a depth multiply or a 1/a divide per sample: WT and WS
  mix two neighbouring tables, PD mixes two displacements and takes the sine.
- At any moment a note's operator reads two tables, as today's morph does, so the cost
  a sample does not grow with N.
- The amount is the blends' and morph's amount, so velocity (`amount_velocity`), the
  `opN.amount` routes (a matrix EG as the DCW envelope, an LFO, the mod wheel, a
  script) and key scaling of the amount (the CZ's DCW key follow, which also holds the
  aliasing down on high notes) move it with nothing new. Moving it never rebuilds a
  table. The built-in PD waves and the docs show key scaling, not leave it optional.
- **The glide:** the position glides a step a sample across each block, as the morph's
  mix does (Q16, per note's operator). A glide that crosses from one pair to the next
  within a block splits the block at the crossing: two kernel calls, at most N - 1. At
  each table's own position the output is exactly that table.
- **Compatibility:** today's morph waves are WT sequences of 2 and render bit for bit
  as now; `md_tg_op_table2_set` stays as the 2-table form of the new call.

### The engine (`synth-dexed-morph.diff`, `synth-dexed-waves.diff`)

1. **A table list per TG operator** (in `Dexed`, after everything else in its class):
   up to 8 slot pointers and N. A note's `FmOpTables` holds a pointer to its
   operator's list in place of its two table pointers, so a note does not grow (8
   pointers a note would be about 400 KB over 1024 notes, and the cache's).
2. **Once a block, per note's operator on such a wave:** the pair and the fraction
   from the position, and the split point if the glide crosses into the next pair.
   A few instructions, on these operators only.
3. **Two kernels,** chosen by the wave (WS plays through WT's):
   - WT: today's `Morph` loop, unchanged;
   - PD, a template variant of the table kernel: wrap the phase sum, read and
     interpolate D from the two tables (two lane loads each, as now), add, then the
     existing sine (`neon_fm_kernel`'s polynomial).
   PD costs about what the table kernel costs (the dearest today); WT and WS as morph.
4. **Wave ids** choose the mode, as the morph waves' do: the voice format and the
   operator extension block do not change.
5. **Slots:** the 64 slots of 8 KB (512 KB) are shared by key as now (`id:gen:k:p2`,
   k = 1..N). Eight tables on six operators with different p2 would take 48. Doubling
   the pool to 128 (1 MB; the patch editor's engine grows the same) is the first
   answer; measure how full it gets with the built-ins first. A table slot an
   operator plays is still refused for a rebuild (stop the operator first, as now).
6. **The mki and opl engines** play these waves with the msfa's operators, as they do
   blends, tables and extended algorithms.

### Lua (`waves.lua`)

- `waves.define_wt(name, tables, param2, label)`: a list of 1-8 tables, each a list of
  harmonic amplitudes or a function of p2. `define_morph` stays, as a WT of 2.
- `waves.define_pd(name, def, param2, label)`: a list of 1-8 displacement tables
  (values or functions of φ), or `{ curve = f(φ, x), steps = N }`, sampled at N
  positions (f the bending function at sequence position x).
- `waves.define_ws(name, def, param2, label)`: `{ chebyshev = { h1, h2, ... }, drives = N }`
  (or a curve as a function, with an order to cut its harmonics at): the curve at N
  drives from 0 to 1, each `T(a_k sin) / a_k` turned into harmonic amounts and built as
  an ordinary WT table. Only Lua: the engine sees a WT sequence.
- One native in place of `md_tg_op_table2_set`: an operator's slot list (1-8).
- **Built-ins:**
  - WT: `czsaw` and the others stay (2 tables); `wtscan`, a few 8-table sweeps (sine
    to saw by octaves, odd harmonics in turn).
  - PD: `pdsaw`, `pdsquare`, `pdpulse`, `pddouble`, `pdsawpulse`: the CZ's bending
    functions at 8 knees, the first the sine.
  - WS: `wsodd`, `wseven`, `wstilt` and a full Chebyshev set: the sine at drive 0.
  The CZ's resonance waves (a fast cosine restarted each cycle under a window) are
  none of these: a kernel of their own, later, if wanted.

### The patch editor

- `waves.js`: the same definitions as `waves.lua` (the tests compare the tables with
  the Pi's, `tests/vectors`), `tableSlots` assigning a list of up to 8 slots.
- `engine.cpp`: one call for an operator's slot list; the engine rebuilt.
- The Extension group: the mode's waves in the wave menu, the amount labelled as
  Mix, Depth or Drive by mode. Help and `docs/patch_editor.md` to match.

### Cost (§5's rule)

- Unused: no cost. Voices on DX7 waves, shaped sines, blends, single tables and today's
  morph take the same paths as now. synthbench on the Pi against the kernel before,
  same session, hash unchanged.
- Used: the tight presets' load test with every operator on PD, then on an 8-table WT
  moving (the glide splitting blocks); WS costs what WT does. Report the cost against a DX7 voice,
  as the extended algorithms' table does.

### Tests

- **Host** (`tests/host/waves`):
  - each mode at each table's position is that table exactly;
  - a glide across a boundary within a block is continuous;
  - a WT of 2 is today's morph bit for bit;
  - PD with a zero table is the sine, and the CZ saw at its knees against a reference
    computed in double;
  - FM input and feedback through WT and PD.
- **Lua, WS:** the identity curve gives the sine; a Chebyshev curve's tables hold its
  harmonics at full drive, and drive 0 the sine; the tables against `T(a sin) / a`
  computed in double.
- **Lua:** definitions, their refusals (more than 8 tables, a curve that is not a
  number), slot sharing and release.
- **Editor:** its tables against the Pi's, slot lists, each mode heard.
- **QEMU:** the examples' checks; on the Pi, listening, and the aliasing at high
  positions and high notes.

### Open questions

- **How close to the CZ.** Casio never published the exact bending functions or the
  DCW-to-knee mapping: they are reconstructions from the patent and from recordings,
  so the aim is the CZ's character, not its exact output (as with the TX81Z).
- **Linear between neighbours.** With 8 tables, PD's moving knee and WS's drive are
  piecewise approximations; listen whether 8 is enough, or whether a step needs
  shaping.
- **Aliasing.** A sharp PD knee, with FM input on top, aliases at high positions and
  high notes (WS is band-limited by its order; FM input still adds sidebands). Key scaling of the amount is the first answer, 2x
  oversampling of these kernels only if that is not enough.
- **WS's level.** `T(a x) / a` keeps small drives at the sine's level, if the curve's
  slope at 0 is 1; built-ins keep to that, a script's need not.

### Order of work

1. The table list and the split glide, with WT up to 8 (today's morph bit for bit).
2. WS: `define_ws` building WT tables, its built-ins and tests. No engine work.
3. PD: kernel, `define_pd`, the CZ built-ins, tests, Pi cost.
4. The slot pool (measure, then 128 if needed).
5. The patch editor and the docs (`using_lua.md`, `notes/waves.md`, README).

One new kernel, not two: smaller in all than §7's morph work was.

## Not wanted

- **8 operators (FM-X).** It would change the voice format, SysEx and editor, and
  roughly double the CPU per note.
- **FS1R formant operators.** A different synthesis (`notes/waves.md` §10).
