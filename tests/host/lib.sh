# tests/host/lib.sh: sourced by the host tests in folders
# (tests/host/NAME/NAME-test.sh). Turns on set -e and sets:
#   HERE   the test's folder
#   REPO, SRC (REPO/src), DEXED (the Synth_Dexed submodule), CIRCLE
#   OUT    a work folder, removed at the end
#   HostFlags   g++'s for code that needs Circle's headers: the render tool's
#               (tools/render/hostinc) stand in for them; and Synth_Dexed's
# Then:
#   need_upstream CORE   that core's submodule, src/cores/CORE/upstream, patched as the build does;
#                 the test is skipped (77) if it is not checked out. need_dexed: the DX7's
#   need_cores NAME...   cores/cores.h for a build with these synth cores, in OUT, which goes
#                 before SRC among g++'s -I
#   need_circle   the same for Circle, whose committed files a test reads
#                 (its working tree is not touched)

set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SRC=$REPO/src
DEXED=$REPO/src/cores/dexed/upstream
CIRCLE=$REPO/circle-stdlib/libs/circle
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
HostFlags=(-O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$REPO/tools/render/hostinc" -I"$SRC/audio/dsp/compat" -I"$DEXED/src")

skip() { echo "skipped: $1"; exit 77; }

need_dexed() {
	need_upstream dexed
}

need_upstream() {
	[ -e "$SRC/cores/$1/upstream/.git" ] || skip "the submodule src/cores/$1/upstream is not checked out"
	[ "$(sh "$SRC/cores/apply-patches.sh" "$1")" = yes ] || {
		echo "FAILED: src/cores/$1: the diffs do not go on its upstream/"
		exit 1
	}
}

need_cores() {
	mkdir -p "$OUT/cores"
	sh "$SRC/cores/cores.sh" "$SRC/cores" "$@" > "$OUT/cores/cores.h"
}

need_circle() {
	git -C "$CIRCLE" cat-file -e HEAD:addon/display/chardevice.cpp 2>/dev/null ||
		skip "the Circle submodule is not checked out"
}
