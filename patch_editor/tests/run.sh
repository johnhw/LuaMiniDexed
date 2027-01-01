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
	echo "skipped: the golden vectors were not checked (no host LuaJIT)"	# (tests/test.sh: NOT TESTED, not passed)
fi
# (EDITOR_ENGINE=warn: only said where there is no Emscripten to make it again, as who changes a line of
# C++ may have none; light's row sets it. With Emscripten, an engine older than its sources fails: a
# commit has the engine of its sources. Full's row editor-engine fails either way: a release has it too)
EMSDK=${EMSDK:-$HOME/build/emsdk}
can_build() { command -v emcc > /dev/null || [ -f "$EMSDK/emsdk_env.sh" ]; }
if ! bash ./engine-built-from.sh; then
	if [ "$EDITOR_ENGINE" = warn ] && ! can_build; then
		echo "engine: only said, as there is no Emscripten here to make it again"
	else
		RESULT=1
	fi
fi
node --test ./*.test.mjs || RESULT=1
exit $RESULT
