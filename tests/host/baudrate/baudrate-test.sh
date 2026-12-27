#!/bin/bash
#
# Host test of the serial MIDI's baud rate (src/midi/baudrate.h): none that is
# asked for halts the Pi; see baudrate-test.cpp. Needs g++.
#
# Usage: tests/host/baudrate/baudrate-test.sh
#
. "$(dirname "$0")/../lib.sh"

g++ -O2 -std=c++14 -Wall -Werror -I"$SRC/midi" -o "$OUT/baudrate-test" "$HERE/baudrate-test.cpp"
"$OUT/baudrate-test"
