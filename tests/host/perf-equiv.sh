#!/bin/bash
#
# Checks the porting script and the new performance loader against the
# loader they replace (Step 11): every performance test case
# (tests/gen-perf-tests.py), the last shipped performance.ini and, if
# found in $SOUNDPLANTAGE (default ~/build/Soundplantage), its performances
# are read by the old lua/perf.lua (from git, commit $OLD), converted by
# tools/ini2lua.py and read by the new lua/perffile.lua; every setting of all
# 16 TGs must be the same, except for the intended change (an empty number
# is not set). Each converted file must also be what perf.serialize writes
# for its settings. On the host, with the host LuaJIT ($LUAJIT). Exit
# status 0 if all are the same.
#
# Usage: tests/host/perf-equiv.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
OLD=${OLD:-2830edb}
SOUNDPLANTAGE=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/old" "$T/perf"
for m in perf properties; do
	git -C "$REPO" show "$OLD:src/lua/$m.lua" > "$T/old/$m.lua" || exit 1
done
python3 "$REPO/tests/gen-perf-tests.py" "$T/gen" >/dev/null
cp -r "$T/gen/test/perf" "$T/perf/cases"
cp -r "$T/gen/performance" "$T/perf/banks"
git -C "$REPO" show "$OLD:src/performance.ini" > "$T/perf/performance.ini"
if [ -d "$SOUNDPLANTAGE/performance" ]; then
	cp -r "$SOUNDPLANTAGE/performance" "$T/perf/soundplantage"
fi
python3 "$REPO/tools/ini2lua.py" performance "$T/perf" 2>/dev/null >/dev/null || exit 1
find "$T/perf" -type f -iname '*.ini' | sort > "$T/list"
cd "$T" && "$LUAJIT" "$HOST/perf-equiv.lua" "$REPO" "$T"
