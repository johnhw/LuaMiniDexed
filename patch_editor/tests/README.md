# The patch editor's tests

[`run.sh`](run.sh) runs them all with Node 20 or later, no browser and no packages. The browser's parts (audio, Web MIDI) are faked where a test needs them.

| File | Checks |
|---|---|
| [`engine.test.mjs`](engine.test.mjs), [`eg.test.mjs`](eg.test.mjs) | the compiled engine: its functions, that what is set is heard; the drawn envelope against the sound |
| [`sound.test.mjs`](sound.test.mjs), [`idle.test.mjs`](idle.test.mjs) | the edit as the engine plays it; that an idle page costs nothing |
| [`schema.test.mjs`](schema.test.mjs), [`names.test.mjs`](names.test.mjs), [`help.test.mjs`](help.test.mjs) | that the schema, the engine and the layout agree; the values' names on the Pi; that the Help tab and the preload links are current |
| [`dx7.test.mjs`](dx7.test.mjs), [`perffile.test.mjs`](perffile.test.mjs), [`voicelibrary.test.mjs`](voicelibrary.test.mjs) | files: the DX7's, the editor's, zips of banks; loudness |
| [`midi.test.mjs`](midi.test.mjs), [`topi.test.mjs`](topi.test.mjs), [`remote.test.mjs`](remote.test.mjs), [`matrix.test.mjs`](matrix.test.mjs) | MIDI in and MIDI files; the Pi over MIDI; the live page's values and its modulation |
| [`ui.test.mjs`](ui.test.mjs), [`widgets.test.mjs`](widgets.test.mjs), [`saving.test.mjs`](saving.test.mjs) | what typed text means, undo; the widgets' logic; what the browser keeps |

| Beside them | What |
|---|---|
| [`engine-built-from.sh`](engine-built-from.sh) | whether the engine is of the sources as they are; [`run.sh`](run.sh) runs it |
| [`vectors/dx7.json`](vectors/dx7.json) | **golden vectors:** what the Pi's own Lua gives, written by [`make-vectors.sh`](make-vectors.sh). Make them again when that Lua changes, never by hand |
| [`vectors/responses.json`](vectors/responses.json) | response curves as a real Pi made them |
| [`engine-api.mjs`](engine-api.mjs) | the engine's functions wrapped for the tests |
| [`bench.mjs`](bench.mjs) | how many times faster than real time the engine is here |
| [`live-pi.mjs`](live-pi.mjs) | the live page's side against a real kernel: not one of `run.sh`'s, but of [`tests/run-remote.sh`](../../tests/run-remote.sh) |

A new test is a `NAME.test.mjs`: `run.sh` finds it. How each kind of drift from the Pi is caught is in
[`notes/patch_editor.md`](../../notes/patch_editor.md).
