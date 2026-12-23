#!/bin/bash
# The HDMI drift resampler's host test (drift-test.cpp)
. "$(dirname "$0")/../lib.sh"

g++ -O2 -std=c++17 -Wall -o "$OUT/drift-test" "$HERE/drift-test.cpp"
"$OUT/drift-test"
