#!/bin/bash
#
# Every Lua file in the repository parses as LuaJIT's Lua (5.1): src/lua
# (also compiled by the build), and what the build does not compile: the
# tests (tests/lua, tests/data, tests/hw), the examples, the card's settings
# and the tools' scripts. Lua 5.3's // and bitwise operators (& | ~ << >>)
# are syntax errors in LuaJIT: math.floor(a / b) and bit.* instead.
#
# Usage: tests/host/luasyntax.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
. "$REPO/tests/host/luajit.sh"
cd "$REPO" || exit 1
N=0 BAD=0
while IFS= read -r -d '' f; do
	N=$((N + 1))
	if ! out=$(F="$f" "$LUAJIT" -e "local f, e = loadfile(os.getenv(\"F\")) if not f then print(e) os.exit(1) end" 2>&1 </dev/null); then
		echo "$out"
		BAD=$((BAD + 1))
	fi
done < <(git ls-files -z -- '*.lua')
echo "luasyntax: $N files, $BAD that do not parse"
[ $BAD -eq 0 ]
