#!/bin/bash
#
# The marks of what two contexts touch (notes/coding.md, Concurrency): tools/shared.py --check on the source; then on a
# copy with a mistake of each kind in it, which it has to find.
#
# Usage: tests/host/marks.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
python3 "$REPO/tools/shared.py" --check || exit 1

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
mkdir -p "$T/src/audio" "$T/tools"
cp "$REPO/tools/shared.py" "$T/tools/"
git -C "$T" init -q
# finds WHAT TEXT: a source with that text (after a mark that is right) gives one mistake, with WHAT in it
finds() {
	printf '%s\n' "class CThing" "{" "	// SHARED: core 0 sets, core 1 reads; guard: lock m_Lock" "	CSpinLock m_Lock;" "" "$2" "};" > "$T/src/audio/thing.h"
	local Said
	Said=$(python3 "$T/tools/shared.py" --check)
	if [ "$(echo "$Said" | grep -c "$1")" != 1 ] || ! echo "$Said" | grep -q ", 1 mistakes"; then
		echo "FAILED: not found, or not alone: $1"; echo "$Said" | sed 's/^/  /'
		STATUS=1
	fi
}
finds "has no mark" "	volatile bool m_bOther;"
finds "has no mark" "	CSpinLock m_Other;"
finds "there is no m_Gone" "	// SHARED: core 0, core 1; guard: lock m_Gone"
finds "no such guard" "	// SHARED: core 0, core 1; guard: luck"
finds "guard: ..." "	// SHARED: core 0, core 1"
finds "STEPS: 1" "	// STEPS: first this, then that"
finds "in capitals" "	// shared: core 0, core 1"
finds "held by" "	// CRITICAL (race): something"
finds "CRITICAL (race" "	// CRITICAL (danger): something; held by: luck"
printf '%s\n' "static int s_n;" "void Set (int n) { __atomic_store_n (&s_n, n, __ATOMIC_RELAXED); }" > "$T/src/audio/other.cpp"
finds "nothing here has a mark" ""
rm "$T/src/audio/other.cpp"
printf '%s\n' "class CThing" "{" "	// SHARED: core 0, core 1; guard: atomic" "	volatile int m_n;" "};" > "$T/src/audio/thing.h"
python3 "$T/tools/shared.py" --check || { echo "FAILED: a mistake where there is none"; STATUS=1; }
exit $STATUS
