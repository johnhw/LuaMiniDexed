#!/bin/bash
#
# Mistakes in Lua that show only when their line runs, found without running it (lualint.lua): globals
# by accident, natives and members of a module that are not there, and format strings with too few or too
# many values. Every Lua file of the kernel, the examples and the tests; and first a file of mistakes, each
# of which it must find.
#
# Usage: tests/host/lualint/lualint-test.sh [FILE...]   (default: all)
#
. "$(dirname "$0")/../luajit.sh"
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$HERE/../../.." || exit 1
JIT=$(dirname "$LUAJIT")		# (its jit/: the bytecode's names)
export LUA_PATH="$JIT/?.lua;$HERE/?.lua;;"
"$LUAJIT" "$HERE/lualint.lua" --self "$HERE/mistakes.lua" || exit 1
if [ $# -eq 0 ]; then
	mapfile -t FILES < <(git ls-files -- 'src/lua/*.lua' 'src/cores/*.lua' 'src/ble/*.lua' 'examples/*.lua' 'tests/*.lua' 'tools/*.lua' |
		grep -v '3rdparty\|^tests/data/\|lualint/mistakes\|^tests/expected')
	set -- "${FILES[@]}"
fi
"$LUAJIT" "$HERE/lualint.lua" "$@"
