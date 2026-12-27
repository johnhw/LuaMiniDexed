#!/bin/bash
#
# What tools/ini2lua.py makes of the old versions' ini files, against its
# output frozen in tests/expected/ini2lua-*.gz: every settings and
# performance test case (tests/gen-config-tests.py, gen-perf-tests.py) and
# the last shipped minidexed.ini and performance.ini (tests/data/). It was
# frozen when each setting converted was the same as the loader of the ini
# files read (commit 2830edb's; the change that froze it says how that was
# checked). The settings are frozen as those that differ from
# src/config/minidexed.lua, so a new setting changes nothing here.
#
# Then two checks with the code as it is now: each converted performance is
# what perffile.serialize writes for it, and each board preset
# (hwconfig/NAME.lua) loads with no warning on a Pi 5, which has all that
# any of them sets.
#
# Usage: tests/host/ini2lua.sh   (FREEZE=1 to accept the output: tests/lib.sh)
#
HOST=$(cd "$(dirname "$0")" && pwd)
. "$HOST/luajit.sh"
. "$HOST/../lib.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
mkdir -p "$T/config" "$T/perf"
cd "$T" || exit 1

python3 "$TESTS/gen-config-tests.py" config >/dev/null
cp "$TESTS/data/minidexed.ini" config/shipped.ini
for f in config/*.ini; do
	echo "== $f"
	python3 "$REPO/tools/ini2lua.py" config "$f" -o "${f%.ini}.lua" 2>&1 || STATUS=1
	"$LUAJIT" "$HOST/ini2lua.lua" "$REPO" settings "${f%.ini}.lua" || STATUS=1
done > ini2lua-config

python3 "$TESTS/gen-perf-tests.py" gen >/dev/null
cp -r gen/test/perf perf/cases
cp -r gen/performance perf/banks
cp "$TESTS/data/performance.ini" perf/
{
	python3 "$REPO/tools/ini2lua.py" performance perf 2>&1 || STATUS=1
	find perf -name '*.lua' | LC_ALL=C sort > list
	while read -r f; do echo "== $f"; cat "$f"; done < list
} > ini2lua-performance

for part in config performance; do
	expect "ini2lua-$part" "ini2lua-$part" "ini2lua: $part" || STATUS=1
done
"$LUAJIT" "$HOST/ini2lua.lua" "$REPO" performances list || STATUS=1
"$LUAJIT" "$HOST/ini2lua.lua" "$REPO" boards || STATUS=1

# The wrong folder, and a file that is not there: said, and no success
refused() {
	python3 "$REPO/tools/ini2lua.py" "$@" > said 2>&1
	local status=$?
	[ $status -ne 0 ] && grep -q "$Said" said && ! grep -q Traceback said ||
		{ echo "FAILED: ini2lua.py $*: exit $status, $(cat said)"; STATUS=1; }
}
mkdir -p empty card
Said="empty: no minidexed.ini" refused sd empty
Said="no such file" refused config none.ini
Said="no such file" refused performance none.ini
cp "$TESTS/data/minidexed.ini" card/
python3 "$REPO/tools/ini2lua.py" sd card > said 2>&1 && [ -s card/minidexed.lua ] ||
	{ echo "FAILED: ini2lua.py sd: $(cat said)"; STATUS=1; }
exit $STATUS
