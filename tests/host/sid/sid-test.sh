#!/bin/bash
#
# The core sid's sound: our changes to reSID (src/patches/resid-*.diff) against reSID
# clocked every cycle, and the core on top of it (src/cores/sid). Its description's names
# are its C++'s. With RENDER=FILE.wav: also its factory voices, a few notes of each.
# Needs g++, a host LuaJIT and the submodule reSID.
#
# Usage: tests/host/sid/sid-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
[ -f "$REPO/reSID/src/sid.h" ] || { echo "the submodule reSID is not checked out"; exit 77; }
cd "$SRC" || exit 1
[ "$(sh patches/apply-patches.sh ../reSID "$PWD"/patches/resid-{tables,render,notes}.diff)" = yes ] ||
	{ echo "FAILED: patches/resid-*.diff do not apply"; exit 1; }
INC="-I$HERE/../tgqueue/inc -Icores/sid -I../reSID/src -I$REPO/tools/render/hostinc -Iaudio -Icore -Isupport"
RESID=$(ls ../reSID/src/*.cc | grep -v version)
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -Wall -Wno-parentheses -fsanitize=undefined,address -fno-sanitize-recover=all $INC \
	-o "$OUT/sid-test" "$HERE/sid-test.cpp" cores/sid/tonegenerator.cpp $RESID || exit 1
"$OUT/sid-test" || exit 1
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . sid $("$OUT/sid-test" names) || { echo "FAILED: its names"; exit 1; }
