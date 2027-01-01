# The patch editor's tests

[`run.sh`](run.sh) runs them all with Node 20 or later and no packages. Only the page's own test uses a browser, if there is one; else the browser's parts (audio, Web MIDI) are faked where a test needs them.

| File | Checks |
|---|---|
| [`engine.test.mjs`](engine.test.mjs), [`eg.test.mjs`](eg.test.mjs) | the compiled engine: its functions, that what is set is heard; the drawn envelope against the sound |
| [`sound.test.mjs`](sound.test.mjs), [`idle.test.mjs`](idle.test.mjs) | the edit as the engine plays it; that an idle page costs nothing, and that too much for the browser is said |
| [`schema.test.mjs`](schema.test.mjs), [`names.test.mjs`](names.test.mjs), [`help.test.mjs`](help.test.mjs) | that the schema, the engine and the layout agree; the values' names on the Pi; that the Help tab and the preload links are current |
| [`cores.test.mjs`](cores.test.mjs) | the synths that the editor has by their descriptions, each by the same tests: voices and files as the Pi has them, the sound as this computer makes it, a TG that changes synth, undo, the panel; that none is named outside its folder |
| [`sid.test.mjs`](sid.test.mjs) | the SID's filter as it is drawn against its sound |
| [`prepare.test.mjs`](prepare.test.mjs) | what a voice only names, got ready in steps: with an engine made up, and in the worklet |
| [`single.test.mjs`](single.test.mjs) | the editor in one file a page ([`tools/editor-single.py`](../../tools/editor-single.py)): its loader on a made-up page, each module as it changes it parsing and its imports there, the worklet's too; and the page opened from its file in the browser, if there is one |
| [`page.test.mjs`](page.test.mjs) | the page itself in a headless Chromium, if there is one (else said, and left out): the synth's dropdown, its controls and voices, undo, the kept edit; no error anywhere |
| [`dx7.test.mjs`](dx7.test.mjs), [`perffile.test.mjs`](perffile.test.mjs), [`voicelibrary.test.mjs`](voicelibrary.test.mjs) | files: the DX7's, the editor's, zips of banks; loudness |
| [`bank.test.mjs`](bank.test.mjs) | a DX7 bank put together, and its file read by the Pi's own Lua |
| [`midi.test.mjs`](midi.test.mjs), [`topi.test.mjs`](topi.test.mjs), [`links.test.mjs`](links.test.mjs), [`remote.test.mjs`](remote.test.mjs), [`matrix.test.mjs`](matrix.test.mjs) | MIDI in and MIDI files; the Pi over MIDI, and by the network, Bluetooth and a serial cable (stand-ins); the live page's values and its modulation |
| [`ui.test.mjs`](ui.test.mjs), [`widgets.test.mjs`](widgets.test.mjs), [`saving.test.mjs`](saving.test.mjs) | what typed text means, undo; the widgets' logic; what the browser keeps |

| Beside them | What |
|---|---|
| [`engine-built-from.sh`](engine-built-from.sh) | whether the engine is of the sources as they are; [`run.sh`](run.sh) runs it |
| [`vectors/dx7.json`](vectors/dx7.json) | **golden vectors:** what the Pi's own Lua gives, written by [`make-vectors.sh`](make-vectors.sh). Make them again when that Lua changes, never by hand |
| [`vectors/cores/`](vectors/cores/) | the same for each described synth, by [`tools/editor-core-vectors.lua`](../../tools/editor-core-vectors.lua) |
| [`native/`](native/) | the engine with one synth built by this computer's `g++`, for its samples ([`native.sh`](native/native.sh), [`native.cpp`](native/native.cpp)) |
| [`site.mjs`](site.mjs) | the site's modules on a started engine, as the page has them, and an engine that plays: for the tests that need them |
| [`browser.mjs`](browser.mjs) | the browser found, started and driven, for `page.test.mjs` |
| [`vectors/responses.json`](vectors/responses.json) | response curves as a real Pi made them |
| [`engine-api.mjs`](engine-api.mjs) | the engine's functions wrapped for the tests |
| [`bench.mjs`](bench.mjs) | how many times faster than real time the engine is here |
| [`browser.mjs`](browser.mjs) | a headless Chromium, found, started and driven with no packages |
| [`pistandin.js`](pistandin.js) | a Pi for the live page, in place of Web MIDI, for `page.test.mjs` |
| [`hands.mjs`](hands.mjs) | a person's hands and eyes on the page, by a command: what can be seen, as text; click, set, type, play. Joined to the simulated Pi by MIDI. For [`tests/run-editor.sh`](../../tests/run-editor.sh), the whole way from the editor to the Pi and back (`tests/run-all.sh --host editor`), and the [sock puppets](../../tests/personas/README.md) |
| [`live-pi.mjs`](live-pi.mjs) | the live page's side against a real kernel: not one of `run.sh`'s, but of [`tests/run-remote.sh`](../../tests/run-remote.sh) |

A new test is a `NAME.test.mjs`: `run.sh` finds it. How each kind of drift from the Pi is caught is in
[`notes/patch_editor.md`](../../notes/patch_editor.md).
