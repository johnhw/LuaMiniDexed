# The patch editor

> **Read it** before you change the patch editor or its live page. The user's side is [`docs/patch_editor.md`](../docs/patch_editor.md), the file format [`docs/editor_format.md`](../docs/editor_format.md), its files [`patch_editor/README.md`](../patch_editor/README.md).
> **State:** built. The editor for every synth core: [`editor-cores.md`](editor-cores.md).
> **In short:** a static page that edits a whole performance, plays it with the Pi's own C++ compiled to WebAssembly, and sends it to a Pi. No second synthesizer, no framework, no build step for the site.
> What a parameter is comes from the Pi's own tables, never typed again. What had to be written twice is held to the Pi's by tests.

## What was decided

- **No second synthesizer.** The engine is the Pi's C++, compiled. Had that not been
  possible there would be no editor.
- **The Pi comes first.** Its Lua may change a little to help the editor, never to become
  more complex or less friendly.
- **JSON is an exchange format**, not a second reference: `performance.lua` stays the Pi's
  own. The editor does not open `performance.lua`, which would need a Lua reader.
- **No Lua in the editor**, so what scripts define (algorithms 33-128, key curves, their
  own waves) is kept in the files, but not played as the Pi plays it.
- **No framework, no npm, no build step** for the site. Emscripten is the only build tool.
  The built [`engine.wasm`](../patch_editor/site/engine.wasm) and [`engine.mjs`](../patch_editor/site/engine.mjs) are committed, so the site runs from a checkout,
  a release or any static host. Each commit that changes a source of theirs has them built anew (25 s; the test `editor` says so if not).
  Two branches that both did clash there at the merge: take either side's, merge the rest, and run `patch_editor/wasm/build.sh`.
- **Eight TGs** are edited; a file's others are carried through unedited.

## The Pi's tables drive it

What a parameter is (name, range, step, default, choices, units) is never written again for
the editor:

| What | From | How it arrives |
|---|---|---|
| voice fields, operator extension, TG and performance settings, response curves | [`patch.lua`](../src/cores/dexed/lua/patch.lua), [`voices.lua`](../src/cores/dexed/lua/voices.lua), [`waves.lua`](../src/cores/dexed/lua/waves.lua), [`perffile.lua`](../src/lua/perffile.lua), [`response.lua`](../src/lua/response.lua) | [`site/schema.json`](../patch_editor/site/schema.json), written by [`tools/export-editor-schema.lua`](../tools/export-editor-schema.lua) |
| effects, buses, algorithms, TG parameter ids | C++ | asked of the engine at start-up |

[`site/layout.json`](../patch_editor/site/layout.json), written by hand, says which tab and group each goes in. A setting added
on the Pi appears by itself, in "Other" at worst.

## The page

- **[`js/ui/render.js`](../patch_editor/site/js/ui/render.js)** builds the page from the schema and the layout.
- **One control for every value** ([`js/ui/slider.js`](../patch_editor/site/js/ui/slider.js)), after Blender's: drag, type a number
  or simple arithmetic, step with Ctrl and the wheel, double-click for the default. The
  wheel alone scrolls the page. Up to 8 short choices show as buttons, more as a menu.
  - By touch, a drag up or down scrolls, a tap types at once, an emptied field is the
    default, and a cancelled drag is put back.
- **Widgets by hand** only where a slider will not do: the envelopes ([`js/ui/rateslevels.js`](../patch_editor/site/js/ui/rateslevels.js), the pad's too, with
  [`egmodel.js`](../patch_editor/site/js/ui/egmodel.js), a port of the engine's envelope code that the tests hold to its sound), the
  algorithm's diagram, the voice picker.
- **Layouts and themes are CSS** ([`site/css/`](../patch_editor/site/css/)): Wide, Standard, and Phone ([`phone.css`](../patch_editor/site/css/phone.css): one
  part of a TG at a time, picked in a foot bar, with the header as a Menu page; swiping strips
  were tried and dropped). Until one is picked, the window's size picks it as the page opens
  (`LayoutFor`, [`editor.js`](../patch_editor/site/js/editor.js)), not as it is resized: a tablet's keyboard would.

## State and undo

The edit is one object, shaped as the file is. Every change goes through one function,
which clamps it, writes it, records it and tells the engine and the controls. So undo covers
everything, imports included. A gesture is one step, and the browser keeps the edit between
visits.

**What the browser keeps** ([`js/saving.js`](../patch_editor/site/js/saving.js)) is written 0.3 s after a change and as the page goes, but not while a step is
open: the library puts each voice in the edit as it is come to, and a reload then has the edit from before. One page keeps
it: another that finds something newer there stops, and says so. Merging two pages' lists was thought of and left, as
nobody could tell which edit wins. What cannot be used of it is left out and put aside, so the page always starts.

**Nothing picked over is lost** ([`js/library.js`](../patch_editor/site/js/library.js)): a voice or performance that another
replaces is kept and listed.

**Nothing not understood is lost** ([`js/kept.js`](../patch_editor/site/js/kept.js)), as on the Pi ([`kept.lua`](../src/lua/kept.lua)): beside what plays the edit has what the file had, and an
export has that again where the value was not changed since. A wave that is not there goes with its parameters, all or none.

## The engine in the browser

- **Shared, not copied:** `CSynthEngine` ([`src/core/synthengine.cpp`](../src/core/synthengine.cpp)) is the synth without
  the hardware: TGs, voices, waves, curves, effects, mixing. The Pi and the browser compile
  the same file. [`wasm/shim/`](../patch_editor/wasm/shim/) stands in for Circle;
  [`wasm/engine.cpp`](../patch_editor/wasm/engine.cpp) is a small C API.
- **It runs in an AudioWorklet** ([`worklet.js`](../patch_editor/site/js/worklet.js)), which the page hands the wasm bytes, so no
  cross-origin isolation is needed. It sleeps when silent.
- **[`js/sound.js`](../patch_editor/site/js/sound.js) keeps it in step:** after a change it works out what each part should be,
  as the Pi's Lua does, and sends only what differs.
- **Written again in JavaScript**, because the Pi does it in Lua: DX7 packing ([`dx7.js`](../patch_editor/site/js/core/dexed/dx7.js)), the
  file's checks ([`perffile.js`](../patch_editor/site/js/perffile.js)), routing and controllers ([`midi.js`](../patch_editor/site/js/midi.js), [`sound.js`](../patch_editor/site/js/sound.js)), the waves'
  harmonics and slots ([`waves.js`](../patch_editor/site/js/core/dexed/waves.js)). Golden vectors from the Pi's own Lua test each.
- **Loudness** ([`js/loudness.js`](../patch_editor/site/js/loudness.js)) is measured by a third instance of the engine, on the page's own thread, in no time that is
  heard: four notes of 1 s in the TG's range, BS.1770's filters, the loudest 0.4 s of each: 40 ms a measure. A TG's volume goes to a
  new one by steps at its zero crossings, so a high note is played first; without it a measure was up to 6 dB out. A match
  tries each volume again, up to six times, as the TG's compressor comes after it.
- **The library** ([`js/voicelibrary.js`](../patch_editor/site/js/voicelibrary.js)) has every voice unpacked in memory and its files in IndexedDB, as local storage
  holds 5 MB at most. Its rules are the Pi's ([`src/lua/library.lua`](../src/lua/library.lua)), written again; sidecars are not read.
- **A DX7 bank being made** ([`js/bank.js`](../patch_editor/site/js/bank.js)) is beside the edit, with undo of its own: a bank is of no performance. Its voices are the
  editor's own tables, whole, so what a `.syx` cannot hold is lost, and said, only as it is saved. What a TG adds to its voice is noted as it is put in.
- **A DX7 file has an operator that is off at level 0,** with no key depths or velocity ([`dx7.js`](../patch_editor/site/js/core/dexed/dx7.js)'s `silenced`): scaling is added to the level, so level 0 alone is heard on some
  keys. The Pi's own dumps (`voice_dump`, `bank_dump`, `patch.to_sysex`) do not do this: such an operator sounds on what receives them.
- **Speed** (one thread of a 4 GHz i7-6700K, 16 voices a TG, every effect): 4 TGs at 17
  times real time on msfa and 8 on opl; 16 TGs at 4.9 and 2.8.

## The live page

[`live.html`](../patch_editor/site/live.html) is the synth on a Pi as it is now, over MIDI: [`js/live.js`](../patch_editor/site/js/live.js) makes it of what the Pi says it has
([`js/remote.js`](../patch_editor/site/js/remote.js); the Pi's side is [`src/lua/remote.lua`](../src/lua/remote.lua)), so it is right for any synth core and knows no parameter.
It has the editor's controls and themes, and none of its engine, schema or layout.

- **A MIDI port is one way of four:** [`js/links.js`](../patch_editor/site/js/links.js) makes a port of the network, Bluetooth or a serial cable, which `topi.js`'s sender takes beside Web MIDI's ([what came out of it](plan-1.8.md#the-live-pages-ways-to-a-pi)).
- **A change goes at once,** the last value of each parameter, one request at a time: the link sets the pace.
- **What the Pi answers is the state.** Its texts are shown for the values they were made for; until one
  comes, the number.
- **Only the tab shown is watched,** with the TGs' voice names. The Pi ends a watch that is not renewed.
- **The modulation** ([`js/matrix.js`](../patch_editor/site/js/matrix.js)): a route, an LFO or an envelope is one value, a table (`mod.route3`), so a
  change of one is one message, one step to undo, and checked by the Pi, which has the only checker. A route
  taken out leaves its number free (false), so the others keep theirs.
- **A control waits for its value.** Until the Pi has told it, or has told all it will, it is pale and takes nothing: it
  would start from its default, and the sound would jump. One that is taken away (another range, another synth) ends its
  watches and the step it has open (`scope`, [`js/state.js`](../patch_editor/site/js/state.js)).
- **A set that is not answered** is followed by a get, so that the page never shows what the Pi has not.
- **Undo is the page's own,** of what was changed here, and ends with another voice.

## Kept in step by tests

| Risk | Guard |
|---|---|
| a setting added on the Pi | [`tests/host/generated.sh`](../tests/host/generated.sh) fails until the schema is made again |
| JavaScript drifting from the Lua | [`tests/make-vectors.sh`](../patch_editor/tests/make-vectors.sh), written by [`tools/editor-vectors.lua`](../tools/editor-vectors.lua) from the Pi's modules |
| another synth's voices, files, sound or panel | [`tests/cores.test.mjs`](../patch_editor/tests/cores.test.mjs), over every synth there is: vectors from the Pi's Lua, and the wasm against the same code built by this computer |
| the page itself | [`tests/page.test.mjs`](../patch_editor/tests/page.test.mjs), in a headless Chromium where there is one; with a Pi (simulated) at the end of its MIDI, [`tests/run-editor.sh`](../tests/run-editor.sh) |
| a file read differently | the same files through both readers; [`tests/lua/perfjson.lua`](../tests/lua/perfjson.lua) on the Pi's side |
| the library and the measure of loudness | [`tests/voicelibrary.test.mjs`](../patch_editor/tests/voicelibrary.test.mjs): files and zips made there, a sine of known loudness, volumes that match |
| the live page and the Pi's answers | [`tests/matrix.test.mjs`](../patch_editor/tests/matrix.test.mjs), [`tests/remote.test.mjs`](../patch_editor/tests/remote.test.mjs) with a small fake Pi; [`tests/live-pi.mjs`](../patch_editor/tests/live-pi.mjs) with a real kernel in QEMU over USB MIDI ([`tests/run-remote.sh`](../tests/run-remote.sh)) |
| the engine's code changing | the same sources, but **the built engine must be made again**: [`tests/engine-built-from.sh`](../patch_editor/tests/engine-built-from.sh) fails when a file it was built from is another ([`wasm/built-from`](../patch_editor/wasm/built-from)). [`tests/test.sh`](../tests/test.sh)'s light and CI fail too where Emscripten is there to make it again, and only say so where it is not (not everyone has it); full fails (its row `editor-engine`), so a release has the engine of its sources |
| the help out of date | [`help.html`](../patch_editor/site/help.html) is made from [`docs/patch_editor.md`](../docs/patch_editor.md), and a test compares them |

Run them with [`patch_editor/tests/run.sh`](../patch_editor/tests/run.sh) (Node 20 or later; the host LuaJIT for the
vectors). Looks are checked by eye, in headless Chromium at 1440 and 393 px.

## For another synth

A synth core has an editor here with nothing written for it: its panel, files and sound are made of its description. How, which there are, and what
is still to do: [`editor-cores.md`](editor-cores.md). Which one a TG plays is chosen from the dropdown over its panel.

The DX7 is the exception, with files, widgets and an engine's interface of its own. What is the DX7's is in
[`patch_editor/site/js/core/dexed/`](../patch_editor/site/js/core/dexed/) ([`core.js`](../patch_editor/site/js/core/core.js) says what the rest uses) and [`wasm/core_dexed.cpp`](../patch_editor/wasm/core_dexed.cpp); besides:

- [`tools/export-editor-schema.lua`](../tools/export-editor-schema.lua) writes the DX7's voice fields, waves and extension in `schema.json`.
- [`layout.json`](../patch_editor/site/layout.json) names its groups. Another synth's are made of its rows ([`panel.js`](../patch_editor/site/js/ui/panel.js)); the TG's own settings are laid out by the file for all.
- [`names.js`](../patch_editor/site/js/names.js) gives the Lua and OSC names of operators.
- The library, `.syx` files and DX7 bank… are for its voices alone.

A TG that plays a synth that is not here is kept as the file has it, silent ([`perffile.js`](../patch_editor/site/js/perffile.js)), and its tab says so.

## The Pi's side

[`json.lua`](../src/lua/json.lua) reads and writes JSON; [`perfjson.lua`](../src/lua/perfjson.lua) turns a TG or a performance into the file
and back. Loading goes through `perffile.parse`, as a `performance.lua` does, so the checks,
warnings and defaults are the same. The voice is always carried whole, never as a bank and
number, which an editor could not resolve.
