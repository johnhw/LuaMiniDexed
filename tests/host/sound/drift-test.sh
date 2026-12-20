#!/bin/bash
# The HDMI drift resampler's host test (drift-test.cpp)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${TMPDIR:-/tmp}/drift-test.$$
trap 'rm -f "$OUT"' EXIT
g++ -O2 -std=c++17 -Wall -o "$OUT" "$HERE/drift-test.cpp"
"$OUT"
