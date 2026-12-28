#!/bin/bash
#
# The patch editor's tests, on the host (Node 20 or later): the engine's
# API and sound (engine.test.mjs), the site's modules that need no
# browser (ui.test.mjs), the schema, engine and layout agreeing
# (schema.test.mjs), the envelope's times against the engine's
# (eg.test.mjs), the widgets' logic (widgets.test.mjs), the sound
# (sound.test.mjs: the edit as the engine plays it), and DX7 files
# against patch.lua's golden vectors (dx7.test.mjs, vectors/dx7.json:
# make-vectors.sh writes them), and the Help tab up to date with
# docs/patch_editor.md (help.test.mjs), and MIDI in and the MIDI file
# player (midi.test.mjs: files read, messages played, the sources, the
# timeline, the lookahead and loop, Web MIDI faked), and the Pi's names
# for the values in the tooltips (names.test.mjs). The engine
# must be built first (patch_editor/wasm/build.sh). First, with a host
# LuaJIT, that the golden vectors are what the Pi's Lua gives now; and that
# the engine was built from the sources as they are (engine-built-from.sh). Exit
# status 0 if all pass.
#
# Usage: patch_editor/tests/run.sh
cd "$(dirname "$0")" || exit 1
RESULT=0
if (. ../../tests/host/luajit.sh) 2>/dev/null; then
	bash ./make-vectors.sh --check || RESULT=1
else
	echo "golden vectors: not checked (no host LuaJIT)"
fi
# (EDITOR_ENGINE=warn: only said. Light's row sets it, as who changes a line of C++ may have no Emscripten;
# full's row editor-engine does not: a release has the engine of its sources)
bash ./engine-built-from.sh || [ "$EDITOR_ENGINE" = warn ] || RESULT=1
node --test ./*.test.mjs || RESULT=1
exit $RESULT
