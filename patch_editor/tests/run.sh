#!/bin/bash
#
# The patch editor's tests, on the host (Node 20 or later): the engine's
# API and sound (engine.test.mjs), the site's modules that need no
# browser (ui.test.mjs), the schema, engine and layout agreeing
# (schema.test.mjs), the envelope's times against the engine's
# (eg.test.mjs), and the widgets' logic (widgets.test.mjs). The engine
# must be built first (patch_editor/wasm/build.sh). Exit status 0 if all
# pass.
#
# Usage: patch_editor/tests/run.sh
cd "$(dirname "$0")" && node --test ./*.test.mjs
