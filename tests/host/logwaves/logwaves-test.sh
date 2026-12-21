#!/bin/bash
#
# Host test of the TX81Z's waves in Synth_Dexed's log-domain engines, mki and
# opl (see logwaves-test.cpp). Builds from the Synth_Dexed submodule with
# MiniDexed's patches applied (as the build applies them). Needs g++.
#
# Usage: tests/host/logwaves/logwaves-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
DEXED=$(cd "$SRC/.." && pwd)/Synth_Dexed
OUT=${TMPDIR:-/tmp}/logwaves-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

if [ ! -f "$DEXED/src/fm_op_kernel.cpp" ]; then
	echo "skipped: the Synth_Dexed submodule is not checked out"
	exit 77
fi

# MiniDexed's patches, as the build applies them (src/Synth_Dexed.mk)
[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED")" = yes ] || {
	echo "FAILED: the Synth_Dexed patches do not apply"
	exit 1
}

g++ -O2 -Wall -std=c++11 -I"$DEXED/src" -o "$OUT/logwaves-test" \
	"$HERE/logwaves-test.cpp" "$DEXED/src/EngineMkI.cpp" "$DEXED/src/EngineOpl.cpp" \
	"$DEXED/src/fm_core.cpp" "$DEXED/src/fm_op_kernel.cpp" "$DEXED/src/sin.cpp" "$DEXED/src/exp2.cpp"
"$OUT/logwaves-test"
