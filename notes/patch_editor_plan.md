# Patch editor: the plan (Stage 2)

The patch editor is a static web page. It edits MiniDexed's TGs, voices and
effects, plays them with the Pi's own engine compiled to WebAssembly, and
imports and exports files. `notes/patch_editor.md` holds the brief, the
decisions and the Stage 1 results; this file is the plan.

## 1. The principle: the Pi's tables drive the editor

The Pi's Lua may change a little where that helps the editor (a name in
place of a number, say), but never where it would make the Lua more complex
or less friendly to its users: the Pi comes first.

The editor holds as little knowledge of its own as it can. What a
parameter is (its name, range, step, default, choices, units, meaning)
comes from the tables the Pi already uses, never from code written again
for the editor:

| What | The Pi's table | How the editor gets it |
|---|---|---|
| DX7 voice fields | `patch.lua` (the voice table), `voices.lua` | generated `schema.json` |
| Operator extension (waves, TX81Z frequencies, EG shift) | `voices.ExtFields`, `waves.lua`, `tx81z.lua` | generated `schema.json` |
| TG settings | `perffile.lua`'s `tg_schema` (30 rows plus the controllers') | generated `schema.json` |
| Performance settings | `perffile.lua`'s `extra_schema` | generated `schema.json` |
| Response curves (names) | `response.lua` | generated `schema.json` |
| Effects: parameters, ranges, units, choices; buses | `effects.cpp` (C++) | asked of the engine at start-up (the wasm API) |
| TG parameters in the engine (ids, ranges) | `core/tgparam.h` | asked of the engine at start-up |

`tools/export-editor-schema.lua` writes `patch_editor/site/schema.json`
with the host LuaJIT, as `tools/export-schema.lua` writes
`tools/schema.json` now (the two share their JSON writer). A host test,
`tests/host/editor-schema.sh`, fails when the file is not what the Lua
makes now, as `tests/host/schema.sh` does for the settings. A setting
added on the Pi then appears in the editor with no JavaScript written: at
worst it lands in an "Other" group until the layout places it.

## 2. The UI: schema, layout, one renderer

- **`schema.json`** (generated, never edited): the parameters above.
- **`layout.json`** (hand-written, small): tabs, groups and their order. It
  names parameters by path, and says which control each takes if not the
  default for its kind. A group can repeat: the operator group once for
  each of OP1-OP6, in a 3 x 2 grid. A tab can repeat: the TG tab for each TG.
- **The renderer** (`js/ui/render.js`): reads both and builds the page. Each
  control's look and behaviour come from its kind:
  - a number: the slider (below);
  - a choice or a switch: the same slider with detents and the choices' labels;
  - text: a field (the voice name: 10 characters, the DX7's set).
- **The slider** (`js/ui/slider.js`), one control for every value, after
  Blender's:
  - drag to change it (Shift: finer, Ctrl: coarser);
  - click to type a number;
  - simple expressions: `+5`, `*2`, `64-12`. These are parsed with a small
    arithmetic parser, never `eval`;
  - the wheel steps it;
  - double-click restores the default;
  - a range of 64 or more steps slides as if continuous; a smaller one
    steps by detents.

  Decided at mock-up 1 (16 December 2026):
  - choices are shown, each as a button, when there are up to 8 and
    their names are short; otherwise a menu. Off and on are choices like
    any other ("Freeze | off | on");
  - the wheel needs Ctrl, so that it alone scrolls the page;
  - the pointer stays visible while dragging;
  - a mark at the left edge shows a value off its default;
  - a signed value has a mark at 0;
  - the drag's sensitivity (the whole range over the slider's width) and
    the 22 px rows stay.
- **Custom widgets**, the only UI logic written by hand, each a small module
  that the layout names:
  - the algorithm diagram (the 32 algorithms as data: a table of
    operators, links and feedback);
  - the envelope graphs: the operator EG and the pitch EG, which can be
    dragged and edit the same parameters;
  - the wave picker: a drawing of each wave from its formula;
  - the keyboard scaling curve;
  - the effects route;
  - the response curves.
- **Look:** gray, black and white; Comfortaa, served with the site so a
  local copy works offline (its licence, the OFL, allows this). All
  colours, fonts and spacing are CSS custom properties in one theme file;
  the layout is CSS grid, so groups can be rearranged in CSS without
  touching the layout file.

## 3. State, undo and redo

The whole edit is one state object:

```
{ performance settings, effects, tg: [ { settings, voice_data (a voice table, with each operator's extension) }, ... ] }
```

It has the same shape as the file format (section 5). Every change goes
through one function, `set(path, value)`. That function:

1. clamps the value with the schema;
2. writes it;
3. records `{ path, old, new }` on the undo stack;
4. tells the engine (section 4) and the controls showing that path.

A gesture (a drag, a drag on an envelope graph, an import) is one undo
step: changes between `begin()` and `end()` are grouped. Redo is the same
records applied forward. Nothing else changes the state, so undo covers
everything by construction, imports included. The history lives in memory,
with a limit of 1000 steps. The current state is also kept in the browser's
local storage, so a reload loses nothing.

## 4. The engine in the browser

`patch_editor/wasm/` (Stage 1), grown into a small C API:

- **TGs:**
  - load a voice (156 bytes) and each operator's extension;
  - set one voice byte while notes play (`setVoiceDataElement`, as a SysEx
    parameter change does);
  - set a TG parameter by its `tgparam.h` id;
  - responses (128 values);
  - note limits;
  - wave tables;
  - key down and up, pitch bend, controllers, panic.
- **Effects:**
  - the parameters' table (name, range, default, step, unit, choices,
    flags), read by the editor at start-up;
  - set a parameter;
  - the route;
  - the sends.
- **Mixing:** master volume.

**Shared C++, not copied.** `CSynthEngine` (`src/core/synthengine.cpp`)
is the synthesizer without the hardware, moved unchanged out of
`CMiniDexed`:

- the TGs and their parameters (`SetTGParam`, `ApplyTGParam`);
- voices, operator extensions and wave tables;
- tunings, note limits and responses;
- curves and effects;
- the TGs' delays, the mixing and the master gain.

The Pi and the browser both compile it. `CMiniDexed` keeps the sound
device, the cores, the MIDI devices, the UI and the network. (The plan
first moved only the TG settings and the mixing, as `CTGMixer`. The
browser needs the rest too, and it was all as free of Circle.) The QEMU
suite's outputs were unchanged by the move.

**What stays in JavaScript.** Four things the Pi does in Lua become small
JavaScript functions:

- the velocity response and velocity range (`midi.lua`);
- the note filter (`synth.lua`);
- the response curves' 128 values (`response.lua`);
- the table waves' harmonics (`waves.lua`'s four formulas).

Each is checked against vectors the Pi's own Lua writes on the host
(section 7).

**Audio.** The engine runs inside an AudioWorklet: the wasm bytes are
fetched by the page and passed to the worklet, which instantiates them, so
no cross-origin isolation is needed. The page sends events (notes,
parameter changes) by message; the worklet applies them at the next
128-frame quantum.

**Playing.** All are routed by MIDI channel to the TGs, as the Pi routes
them, so a layered performance plays as it does on the Pi:

- the PC keyboard: two rows as a piano, Z and X for octaves, velocity
  fixed or by row;
- Web MIDI input where the browser has it (Chrome, Edge);
- a MIDI file (.mid, types 0 and 1), played through a small SMF parser
  with play, stop and loop.

Each TG's tab label has mute and solo toggles (solo on several TGs plays
those alone), to hear a TG of a layer by itself. They belong to the
session, not the edit: they are not in the files and not in the undo
history.

## 5. The file format: JSON, an exchange format

JSON is an interface between the editor and the Pi, not a second
reference format: the Pi's own format stays `performance.lua`, and the Pi
only imports and exports JSON.

**No new structure.** The JSON is the performance file's own table, written
as JSON. Its fields, names, units and nesting are those of
`performance.lua` (`perffile.lua`, `fx.lua`, `patch.lua`'s voice table).
So the format is already documented (`docs/configuring.md`), and the Pi
reads it with the code it has.

```json
{
  "format": "minidexed", "kind": "performance", "version": 1,
  "name": "Layered Pad",
  "tempo": 120,
  "effects": { "reverb": { "size": 0.8 }, "delay": { "level": 0.3 } },
  "tg": [
    { "channel": 1, "pan": 40, "volume": 100,
      "voice_data": { "name": "E.PIANO 1", "algorithm": 5, "ops": [ { "rates": [96, 25, 25, 67], "wave": "W5" }, {}, {}, {}, {}, {} ] } }
  ],
  "mod": { },
  "scripts": { }
}
```

- **Kinds:** `"performance"` (all the TGs and the effects) or `"tg"` (one
  TG: its settings and voice, and no effects).
- **The voice is always carried.** `voice_data` is always the voice table,
  never a bank and number, which the editor cannot resolve: the Pi's
  export writes the voice that the bank and number give.
- **Operators.** Each operator's extension is in its voice table (`wave`,
  `tx81z`, `eg_shift`, ...), and `ops_on` is in each operator's `on` flag,
  as `patch.lua` takes them. Operators are a list of six, never a table
  with gaps.
- **Kept, not edited.** The sections the editor does not edit (`mod`, the
  modulation matrix; `scripts`, what scripts save) are read and written
  back unchanged, so a round trip through the editor loses nothing. The
  modulation matrix is really a Lua matter; the editor *might* edit it one
  day, and nothing here is to be built for it now.
- **What a file may leave out.** As in `performance.lua`, a field left out
  has its default. The editor writes every field of a TG, so files are
  plain to read and to compare.
- **Versions.** `version` starts at 1. A field added later is optional, so
  version 1 readers keep working. A change that breaks readers raises the
  version, and both readers refuse a version newer than they know.

**On the Pi** (`src/lua/perfjson.lua`, small):

- **JSON in and out:** a JSON reader and writer in Lua, about 150 lines,
  sharing `export-schema.lua`'s writer.
- **Loading:** `perffile.load` reads `.json` as well as `.lua`, wherever
  performances are read (banks, the default, a SysEx-loaded file). The
  table then goes through the existing `perffile.parse`, so the checks,
  warnings and defaults are the same.
- **TG files:** `performance.load_tg(tg, path)` puts one TG file into a TG
  of the current performance.
- **Exporting:** `perfjson.export(path)` writes the current performance
  (or a TG) as JSON, voices included. A console command and a menu item
  call it.

**DX7 files in the editor.** Single voice dumps (163 bytes) and 32-voice
banks (4104 bytes, or 4096 bare) load into a TG; a bank opens a list to
pick from. A TG's voice exports as a single voice dump, and the TGs' voices
as a bank. The operator extension is not in a DX7 file, so the editor says
when an export leaves it out. The packing (`patch.lua`'s `to_sysex`,
`from_sysex`, `bank`, `to_bank`) is written again in JavaScript, about 200
lines, and tested against `patch.lua`'s own output (section 7).

**Opening `performance.lua` directly** is not in this plan: it needs a Lua
reader in the browser. The Pi's export to JSON covers it. To be looked at
again only if the export proves a nuisance.

## 6. Keeping the editor and the Pi in step

| Risk | Guard |
|---|---|
| A setting added on the Pi, missing in the editor | `schema.json` generated; host test fails until it is remade |
| An effect parameter added | read from the engine at start-up: nothing to do |
| The engine's code drifts | the same sources compiled; `build.sh` applies `src/patches/synth-dexed-*.diff` itself |
| The TG settings applied differently | `CSynthEngine` shared (section 4) |
| The JSON read differently | both readers tested against the same files (section 7); the Pi parses through `perffile.parse` |
| JavaScript copies of Lua logic (packing, responses, waves, velocity) | golden vectors from the Pi's Lua; tests fail on a difference |
| The sound differs | render test: the same notes through the browser build and QEMU, compared (section 7) |

The interfaces are documented in the main notes, where Pi-side work sees them:

- `notes/patch_editor_plan.md` (this file);
- `docs/editor_format.md`: the JSON, written up from section 5 when it is
  built. It is user-facing, since people will write these files.

## 7. Tests

All run from `patch_editor/tests/run.sh`, on the host (Node and the host LuaJIT),
no browser needed:

- **Schema:** `schema.json` is current.
- **Golden vectors:** `tools/editor-vectors.lua` runs `patch.lua`,
  `response.lua`, `waves.lua` and the velocity code on the host and writes:
  - voices to and from tables and SysEx;
  - the four responses and some point tables;
  - each table wave's harmonics at several settings.

  Node tests check that the JavaScript gives the same.
- **Formats:**
  - DX7 import then export is byte-for-byte for the ROM bank and the test
    banks that `tests/gen-voice-tests.py` makes;
  - JSON export, import, export again gives the same text;
  - a JSON file loads on the Pi (QEMU, then the real Pi), and the Pi's
    export loads in the editor with the same state.
- **Undo:** random edits, then undo all, gives the first state; redo all
  gives the last.
- **Engine:** the bench (speed), and a render test: a fixed performance
  and notes through the browser build and through QEMU, compared. If the
  results are the same, record bit-exactness. If not, measure the
  difference and report it.
- **UI:** checked by hand at each mock-up review. A headless browser test
  (Playwright) only if the UI tests by hand prove too slow.

## 8. Layout of the code

```
patch_editor/
  wasm/        the engine: shims, engine.cpp (the C API), build.sh
  site/        what is served: index.html, css/theme.css, css/layout.css,
               js/ (ES modules, no build step), layout.json, schema.json
               (generated), fonts/, engine.wasm and engine.mjs (built, and
               committed: the site runs from a checkout or the release zip)
  tests/       Node tests (run.sh), their vectors, bench.mjs
tools/export-editor-schema.lua, tools/editor-vectors.lua
src/core/synthengine.cpp, src/lua/perfjson.lua    the Pi's part
```

Plain JavaScript modules, with no framework and no npm dependencies for the
site. Emscripten is the only build tool, and only for the engine.

## 9. Stage 3, in order (from the brief, with what this plan adds)

1. **Engine API** (autonomous). *Done, 16 December 2026:*
   - the C API of section 4 (`ed_*` in `wasm/engine.cpp`);
   - `build.sh` applies the Synth_Dexed patches itself (to a clone at the
     submodule's commit);
   - `CSynthEngine` moved out of `minidexed.cpp`, with the QEMU suite
     passing;
   - `tests/run.sh`: 10 tests of the API and the sound. 16 TGs of 16
     voices with every effect run at 3.7x real time.

   Found on the way:
   - **Fixed** (a Pi bug): a note struck between a voice load and the next
     render skipped its attack, so a program change and a note together
     could be silent. The fix is in `dexedadapter.h`; the Pi's test is
     `tests/lua/voiceload.lua`.
   - **Fixed** (a Pi bug): the Pi panned backwards (pan 0 sounded right),
     against the performance file's "0 left". `effect_mixer.hpp` now
     gives the left channel cos and the right sin. The QEMU suite has not
     been rerun on it yet (some expected outputs may change).
2. **UI mock-up 1:** the slider, with every kind of value, on a test page.
   *Your feedback.*
3. **UI mock-up 2:** one TG tab, built from `schema.json` and `layout.json`.
   *Your feedback.* Done (`site/mockup2.html`). Review: the envelopes,
   as sliders, are too much: they need a widget of their own. Responses
   and EG shift fit one slider with short names, not a menu.
   - **The envelope** (`site/envelope.html`, `js/ui/envelope.js`), alone
     first: a graph with a handle at the end of each segment, and the
     eight sliders under it. It draws the engine's envelopes, from a port
     of Synth_Dexed's `env.cpp` and `pitchenv.cpp` (`js/ui/egmodel.js`),
     each segment as wide as the log of its time. `tests/eg.test.mjs`
     holds the port to the engine's sound. Review: a drag locks to one
     axis and steps as a slider does (the free drag was jittery); a
     handle shows its log ruler.
   - **Into the TG tab:** the envelopes take the place of the EG sliders
     (a layout item, `{ "envelope": "amp" }`); Responses and EG shift
     show short names (`"names"`: the state keeps the schema's values),
     and a group can span its area (`"wide"`).
4. **UI mock-up 3:** the whole UI: every TG tab, the effects tab, the
   performance settings, undo and redo. *Your feedback.* Done
   (`site/mockup3.html`, now the editor itself: `site/index.html`,
   `js/editor.js`; mock-ups 1 and 2 and the envelope's page are gone, in
   git's history): eight TG tabs, labelled with their voices, with
   mute and solo; a Performance tab (its settings and the effects, whose
   fields `schema.js` takes from the engine); undo and redo across the
   tabs, going to the tab of the change; the edit kept in local storage.
   The state's TGs are `tg`, as the file has them. Not yet: the effects
   route (a setting, `sound.effects_route`, not the performance's).
   Review: every group an operator's width, in fixed columns (ragged,
   not stretched), each block of groups outlined; a patch selector (a
   bank and its voice; the ROM now, DX7 banks at step 5); the algorithm's
   diagram over its slider, from the engine's own table
   (`ed_algorithm_flags`); MIDI thru left out of the editor (kept in
   files); a tempo of 0 shown as "not set".
   Then: nothing picked over is lost (`site/js/library.js`): a voice a
   pick or an import replaces is kept, and listed under the bank's voices
   as its name, or "NAME (edited)" if one listed has it; the performance
   another replaces is kept the same way, and listed with the demo and
   those imported. The header picks, names, imports and exports the
   performance; each TG's tab imports and exports the TG (JSON files of
   section 5; DX7 files at step 5).
5. **DX7 import and export,** with the golden vectors (autonomous). *Done:*
   `site/js/dx7.js` (patch.lua's and voices.lua's packing again, its
   fields and bytes from the schema), checked against golden vectors that
   `tools/editor-vectors.lua` writes from patch.lua itself
   (`tests/make-vectors.sh`, `tests/vectors/dx7.json`): the ROM to tables
   and back, single voice dumps, banks (the ROM's byte for byte; the
   voice tests' banks with junk in spare bits, bare data, wrong headers),
   tables that leave fields out or are not valid, broken dumps, and
   tx81z.lua's nearest DX7 frequency (the frequency itself the engine's:
   `ed_tx81z_freq`). In the editor: a TG imports a voice (into the TG) or
   a bank (into the bank list, kept in the browser, removable); it exports
   its voice as a single voice dump, and the header the TGs' voices as a
   bank, saying first what of the operator extension a DX7 file leaves
   out. Found on the way, and fixed: reading the state made empty tables
   (`tx81z: {}`, which patch.lua takes as the TX81Z's ratios); a file
   leaves out empty tables, and a tx81z that is not ratio or fixed
   (patch.lua refuses mode "dx7", the editor's "off").
6. **The JSON format:**
   - the editor's side and `perfjson.lua`;
   - round trips;
   - a performance and a TG loaded in QEMU and on the Pi (autonomous).

   *Done:* `docs/editor_format.md` is the format. On the Pi:
   `src/lua/json.lua` (JSON in and out; `tools/jsonout.lua` now uses it,
   and the schemas it writes are unchanged); `src/lua/perfjson.lua` (the
   file's checks, a TG or performance as a file has it, each voice a
   table); `perffile.run` reads `.json`, and banks list `.json`
   performances, which save as JSON again; `performance.export`,
   `export_text`, `load_tg`, `export_current` (Save → Export JSON, to
   `SD:/export`); console `perf export PATH [TG]` and `perf import PATH
   [TG]`; `patch.lua` takes `tx81z.mode = "dx7"` (the DX7's frequency).
   In the editor: `site/js/perffile.js` reads files as the Pi does (each
   value checked as `perffile.lua` checks it, warnings worded the same,
   shown on import) and writes them (no `bank`/`voice`/`ops`/`ops_on`:
   the voice table holds them; no stale wave parameters; no `tx81z` of
   the DX7's); `dx7.js` `normalize` is a voice as the Pi keeps it. Tests:
   the golden vectors gained voice tables after a Pi round trip, TG tables
   as the Pi reads them (settings and warnings), and the demo as the Pi
   exports it; the editor reads each the same (`perffile.test.mjs`);
   export, import, export gives the same text; in QEMU, `tests/lua/perfjson.lua`
   (JSON, a voice with an extension exported, applied and exported again
   unchanged, a TG file into another TG, a bank's `.json` listed and
   loaded). The vector tool now gets the engine's TX81Z frequencies from
   `make-vectors.sh` (it had none, and its nearest DX7 frequencies were
   wrong). Found on the way: a mode-less `tx81z` is ratio to the Pi but
   "dx7" to the editor (its schema default); the editor keeps its meaning
   inside, and reads files with the Pi's. On the real Pi, a performance
   from the editor loaded from a bank, a TG file imported into TG 3 and
   Save → Export JSON all read back as sent (only `scripts`, which a
   script keeps only when it is loaded, was not). Also found there: the
   console ran every queued line in one pass, so a `perf export` sent
   after a `perf import` exported before the import was applied; it now
   stops after a line that leaves the performance busy.
7. **Audio with the PC keyboard.** *Your feedback.* *Round 1 done:*
   `site/js/sound.js` keeps the engine in step with the edit: after each
   change (or many: one sync) it works out each part as the Pi does and
   sends only what differs from what the engine was last sent:
   - TG settings by `synth.lua`'s bindings: engine parameters by name,
     delay in hundredths of a ms, note limits, controller responses;
   - the voice: a few bytes written while notes play, more loaded;
   - the operators' extension, and a table wave's table, from
     `site/js/waves.js` (waves.lua's four formulas and its slot cache);
   - the effects, by `fx.lua`'s `to_number`.

   Notes go as `midi.lua` routes them: by channel, omni, the note
   filter, the velocity range, the velocity response. Mute and solo
   silence TGs.

   The engine runs in an AudioWorklet (`worklet.js`, started by
   `audio.js`; the page passes the wasm bytes, so no cross-origin
   isolation is needed). The PC keyboard (`keys.js`) plays two octaves
   and more, as trackers do: the Z row and the row above it are the lower
   octave, the Q row and the digits the upper. Left and Right change the
   octave, Down and Up the velocity (not while a slider has the focus),
   and Esc is all notes off. It plays on the channel of the TG
   shown, and a TG whose channel is off plays alone. The header has
   Sound on/off and Notes off.

   Response curves use the engine's own curves (`ed_curve_eval`, new;
   the named shapes' points are now in `schema.json`, and the wave
   parameters' slots too).

   Tests: `sound.test.mjs`. It checks what each change sends, the shared
   tables, the routing, mute, and that the demo sounds. The harmonics
   are checked against waves.lua's (the vectors) and the responses
   against the real Pi's (`vectors/responses.json`). In headless
   Chromium, the worklet starts, a key sounds, mute silences it, a live
   edit reaches the engine, and typing in a text box plays nothing.

   *Round 2 done:* the controllers and the master volume. Space is the
   sustain pedal; the header has Volume (the Pi's master volume, 0-127,
   the gain its square, kept by the browser), Mod (the mod wheel) and Bend
   (springs back when let go); Shift+Left and Shift+Right bend while held,
   Shift+Down and Shift+Up step the mod wheel. A controller goes where a
   note goes (muted TGs too, as on the Pi), to a TG a note goes to later,
   and back at rest to every TG that had it (a pedal let go after another
   TG was shown); `ed_panic` (Esc, Notes off) puts them at rest, in the
   header too. Tests: what each control sends, a sustained note still
   sounding after its key is let go, the volume's square law; in headless
   Chromium, the pedal, the volume (64: 0.25 of 127), the keys, the bend
   slider springing back, the volume after a reload.

   Not done, by decision or with nothing to hear: the modulation matrix,
   the performance's own settings (tempo, MIDI thru), foot, breath and
   aftertouch from the PC (Web MIDI, step 8, brings them).
8. **The rest,** each reviewed:
   - Web MIDI: done (17 December 2026). `midiin.js` listens to every input;
     `midi.js` plays the messages as `midi.lua` does (notes, the
     performance controls by CC, aftertouch, bend, the channel modes);
     what would change the edit (program change, the CCs mapped to TG
     settings) is left out. By channel, or to the TG shown;
   - the MIDI file player: done (17 December 2026). `midi.js` reads types
     0 and 1 (tempo map, SMPTE time, running status); `player.js` hands
     messages over 0.25 s ahead, stamped, and the worklet runs each at its
     128-frame quantum (`timeline.js`). Each channel of MIDI in and of the
     file is a source of its own in `sound.js`, with its own notes and
     controllers;
   - the custom widgets not yet done;
   - the render comparison;
   - the hosting.

## 10. Decided (16 December 2026)

1. **Hosting:** the built `engine.wasm` and `engine.mjs` are committed. The
   site runs from a checkout, a local copy or a host, and the release zip
   carries it.
2. **JSON on the Pi:** import and export only (section 5).
3. **The modulation matrix:** ignored for now; it is kept through round
   trips.
4. **Playing:** by MIDI channel, as the Pi does, with mute and solo on the
   TG tabs (section 4).
