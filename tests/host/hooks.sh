#!/bin/bash
#
# Checks that the table of hook points in docs/using_lua.md (Hook points:
# the one list the other docs link to) has every point the code has
# (hooks.Points in src/lua/hooks.lua, as the host LuaJIT loads it, and the
# points the modules declare or run by name: hooks.point("x"),
# hooks.run("x")), and no other, and says what true means at the points that
# can be used up (hooks.Points: "used") and at no other. Exit status 0 if it does.
#
# Usage: tests/host/hooks.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
(cd "$REPO/src" && "$LUAJIT" -e '
  package.path = "lua/?.lua;cores/dexed/lua/?.lua;" .. package.path
  for p in pairs(require("hooks").Points) do print(p) end') > "$T/code" || exit 1
grep -rhoE 'hooks\.(point|run)\("[a-z_]+(\.[a-z_]+)+"' "$REPO/src/lua" "$REPO/src/cores" | sed 's/.*("//; s/"$//' >> "$T/code"
sort -u -o "$T/code" "$T/code"
# The table: from "## Hook points" to the next heading, each row's first
# cell's `names`
sed -n '/^## Hook points/,/^## /p' "$REPO/docs/using_lua.md" | grep '^| `' | cut -d'|' -f2 |
	grep -o '`[^`]*`' | tr -d '`' | sort -u > "$T/doc"
[ -s "$T/doc" ] || { echo "FAILED: no Hook points table in docs/using_lua.md"; exit 1; }
STATUS=0
for p in $(comm -23 "$T/code" "$T/doc"); do
	echo "FAILED: $p is a hook point, but not in docs/using_lua.md's table"; STATUS=1
done
for p in $(comm -13 "$T/code" "$T/doc"); do
	echo "FAILED: docs/using_lua.md lists $p, which nothing runs or declares (hooks.Points)"; STATUS=1
done
# The last column: what true means, at the "used" points only
(cd "$REPO/src" && "$LUAJIT" -e '
  package.path = "lua/?.lua;cores/dexed/lua/?.lua;" .. package.path
  for p, kind in pairs(require("hooks").Points) do if kind == "used" then print(p) end end') | sort > "$T/used"
sed -n '/^## Hook points/,/^## /p' "$REPO/docs/using_lua.md" | grep '^| `' | awk -F'|' '$4 !~ /^ *$/ { print $2 }' |
	grep -o '`[^`]*`' | tr -d '`' | sort > "$T/doc-used"
if ! diff "$T/used" "$T/doc-used" > "$T/diff"; then
	echo "FAILED: what true means, in hooks.Points (<) and the table (>):"; cat "$T/diff"; STATUS=1
fi
[ $STATUS = 0 ] && echo "hooks: $(wc -l < "$T/doc") hook points, the table and the code agree"
exit $STATUS
