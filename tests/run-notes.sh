#!/bin/bash
#
# Phase D0 equivalence test: runs tests/cmd/notes.cmd (C++ plays the notes)
# and tests/cmd/notes-lua.cmd (Lua plays them) in QEMU; their synth trace
# lines must be the same. Exit status 0 if they are.
#
# Usage: tests/run-notes.sh
#
set -e
TESTS=$(cd "$(dirname "$0")" && pwd)
OUT=$TESTS/../qemu/out
"$TESTS/run-qemu.sh" "$TESTS/cmd/notes.cmd"
"$TESTS/run-qemu.sh" "$TESTS/cmd/notes-lua.cmd" "$OUT/notes.trace"
