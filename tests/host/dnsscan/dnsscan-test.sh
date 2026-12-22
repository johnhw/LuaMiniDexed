#!/bin/bash
#
# Host test of src/net/dnsscan.cpp: what an mDNS message says about a name
# (the mDNS name's conflicts, NET-8), from messages built here, and 200000
# mutated ones under the address and undefined-behaviour sanitizers (a
# message is the network's: nothing in it may read out of bounds). Needs g++.
#
# Usage: tests/host/dnsscan/dnsscan-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/dnsscan-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
g++ -O1 -g -std=c++14 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$SRC/net" \
	-o "$OUT/dnsscan-test" "$HERE/dnsscan-test.cpp" "$SRC/net/dnsscan.cpp"
"$OUT/dnsscan-test"
