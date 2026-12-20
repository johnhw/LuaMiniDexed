#!/bin/bash
#
# The pictures here (.lua) from their ANSI art (.ans), each with the options
# it needs (tools/ansi2lua.py; README.md). title.ans and logo.ans are UTF-8
# with lines as wide as the picture: --width 130 keeps a full line from
# wrapping. banner.ans is code page 437 with a SAUCE record (its width).
# tests/host/ansi checks that this makes the files committed.
#
# Usage: examples/pictures/make.sh [OUTDIR]   (default: here)
#
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:-$HERE}
TOOL=$HERE/../../tools/ansi2lua.py
set -e
python3 "$TOOL" "$HERE/banner.ans" -o "$OUT/banner.lua"
python3 "$TOOL" "$HERE/title.ans" -o "$OUT/title.lua" --utf8 --width 130
python3 "$TOOL" "$HERE/logo.ans" -o "$OUT/logo.lua" --utf8 --width 130
