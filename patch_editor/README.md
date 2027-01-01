# The patch editor

Use the [patch editor guide](../docs/patch_editor.md) to hear the
browser demo, work on a sound or connect to a Pi. For offline use, open
the release's `minidexed-editor.html` in Chrome or Edge.

This directory contains the editor's source, the Live page and the test
and build tools. [Editor development notes](../notes/patch_editor.md)

| Part | What |
|---|---|
| [`site/`](site/) | the pages, complete: any web server can serve the folder. It is what a release ships and what is online, so nothing for developers goes in it |
| [`wasm/`](wasm/README.md) | makes the sound engine for the browser, from `src/` |
| [`tests/`](tests/README.md) | the tests, which need no browser |
| [`serve.py`](serve.py) | serves `site/` on this computer and opens it |
| `out/` (not committed) | the editor and the live page in one file each, to open with no server: [`tools/editor-single.py`](../tools/editor-single.py) makes them from `site/` as it is, packed, each time that [`wasm/build.sh`](wasm/build.sh) or [`tools/generate.lua`](../tools/generate.lua) has run; a release's editor zip has them |

There is no framework and no build step for the pages: edit a file and reload.

## In `site/`

| Files | What |
|---|---|
| [`index.html`](site/index.html), [`editor.js`](site/js/editor.js) | the editor's page |
| [`live.html`](site/live.html), [`live.js`](site/js/live.js), [`matrix.js`](site/js/matrix.js) | the live page, made of what the synth says it has; its modulation |
| [`js/core/`](site/js/core/) | the synths, reached only through [`core.js`](site/js/core/core.js), which says which a TG plays: any by its description ([`described.js`](site/js/core/described.js)); and the DX7, `dexed/`: [`dexed.js`](site/js/core/dexed/dexed.js), [`dx7.js`](site/js/core/dexed/dx7.js) (files), [`voice.js`](site/js/core/dexed/voice.js), [`waves.js`](site/js/core/dexed/waves.js), [`algorithm.js`](site/js/core/dexed/algorithm.js) |
| [`state.js`](site/js/state.js), [`schema.js`](site/js/schema.js), [`util.js`](site/js/util.js), [`saving.js`](site/js/saving.js) | the edit and its undo; what each value is; helpers; the edit kept by the browser |
| [`js/ui/`](site/js/ui/) | the page from the layout ([`render.js`](site/js/ui/render.js)), the one control ([`slider.js`](site/js/ui/slider.js), [`expr.js`](site/js/ui/expr.js), [`formats.js`](site/js/ui/formats.js), [`field.js`](site/js/ui/field.js), [`tip.js`](site/js/ui/tip.js), [`el.js`](site/js/ui/el.js)), a described synth's panel, made of its rows ([`rows.js`](site/js/ui/rows.js), [`panel.js`](site/js/ui/panel.js), [`shapes.js`](site/js/ui/shapes.js), with its envelopes [`adsr.js`](site/js/ui/adsr.js), the DX7's envelope [`rateslevels.js`](site/js/ui/rateslevels.js), which the pad has too, and its level by the key [`scaling.js`](site/js/ui/scaling.js), both by the engine's own sums ([`egmodel.js`](site/js/ui/egmodel.js)), LFOs [`lfo.js`](site/js/ui/lfo.js) and routes [`routes.js`](site/js/ui/routes.js), the live page's too ([`envelopes.js`](site/js/ui/envelopes.js) has the forms of envelope); a choice of bits as buttons, [`bits.js`](site/js/ui/bits.js); a filter's curve, [`curve.js`](site/js/ui/curve.js); what all drawings share, the DX7's too, [`graph.js`](site/js/ui/graph.js); and what its cards say, [`cardnote.js`](site/js/ui/cardnote.js)), the voice picker ([`patch.js`](site/js/ui/patch.js)), the dialogs ([`bankdialog.js`](site/js/ui/bankdialog.js), [`librarydialog.js`](site/js/ui/librarydialog.js), [`topidialog.js`](site/js/ui/topidialog.js), [`midiheader.js`](site/js/ui/midiheader.js)) |
| [`sound.js`](site/js/sound.js), [`audio.js`](site/js/audio.js), [`worklet.js`](site/js/worklet.js), [`timeline.js`](site/js/timeline.js), [`enginecall.js`](site/js/enginecall.js), [`prepare.js`](site/js/prepare.js) | the edit sent to the engine, and the engine run by the browser; what a voice only names, got ready beside it |
| [`midi.js`](site/js/midi.js), [`midiin.js`](site/js/midiin.js), [`player.js`](site/js/player.js), [`keys.js`](site/js/keys.js), [`layers.js`](site/js/layers.js) | notes: MIDI in, MIDI files, the PC keyboard, soft layers |
| [`topi.js`](site/js/topi.js), [`remote.js`](site/js/remote.js), [`names.js`](site/js/names.js), [`links.js`](site/js/links.js) | the Pi over MIDI: performances sent and fetched, values asked and set, their names there; and the ways to it that are no MIDI port |
| [`files.js`](site/js/files.js), [`drop.js`](site/js/drop.js), [`perffile.js`](site/js/perffile.js), [`kept.js`](site/js/kept.js), [`library.js`](site/js/library.js), [`bank.js`](site/js/bank.js), [`voicelibrary.js`](site/js/voicelibrary.js), [`loudness.js`](site/js/loudness.js) | files in and out, and what of them is not understood, what a pick replaced, a DX7 bank being made, a library of voices, loudness matched |
| [`css/`](site/css/) | the look: [`theme.css`](site/css/theme.css) and [`themes.css`](site/css/themes.css) (colours, sizes), [`layout.css`](site/css/layout.css) and [`phone.css`](site/css/phone.css) (what goes where), [`controls.css`](site/css/controls.css), [`envelope.css`](site/css/envelope.css), [`widgets.css`](site/css/widgets.css), [`live.css`](site/css/live.css) |
| [`fonts/`](site/fonts/) | [`Inter.woff2`](site/fonts/Inter.woff2) and [`Comfortaa.woff2`](site/fonts/Comfortaa.woff2), with their licences ([`Inter-OFL.txt`](site/fonts/Inter-OFL.txt), [`OFL.txt`](site/fonts/OFL.txt)) |
| [`layout.json`](site/layout.json) | which tab and group each value is in, written by hand |
| [`demo/performance.json`](site/demo/performance.json) | what a new visitor sees and hears |

**Made, not written:**

| File | By | From |
|---|---|---|
| [`schema.json`](site/schema.json), [`demo/rom.json`](site/demo/rom.json), [`demo/performances.json`](site/demo/performances.json) (the card's showcase) | [`tools/export-editor-schema.lua`](../tools/export-editor-schema.lua) | the Pi's Lua |
| [`cores/`](site/cores/) | [`tools/generate.lua`](../tools/generate.lua) | each synth's description, layout and `code.js`, and what its `files.txt` names (the sampler's font), [`src/cores/`](../src/cores/) |
| [`help.html`](site/help.html) | [`tools/md2html.py`](../tools/md2html.py) | [`docs/patch_editor.md`](../docs/patch_editor.md) |
| [`engine.wasm`](site/engine.wasm), [`engine.mjs`](site/engine.mjs) | [`wasm/build.sh`](wasm/build.sh) | the sound code in `src/` |

They are committed, and tests fail when one is older than what it comes from: [`engine-built-from.sh`](tests/engine-built-from.sh) says so of the engine (in
[`tests/test.sh`](../tests/test.sh)'s light tranche and CI, a failure only where there is Emscripten to make it again; elsewhere a warning). Make it again after a change to the sound, and commit it.

A new module gets its preload link in `index.html` or `live.html` (a test checks). What the Pi does in Lua is written again here in
JavaScript, and held to the Pi's by golden vectors: change both.
