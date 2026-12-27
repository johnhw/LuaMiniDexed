#!/bin/bash
#
# Checks that every hook point the modules run by name (hooks.run("x.y")) is in
# hooks.Builtin (src/lua/hooks.lua), which the table in docs/using_lua.md is made
# of (tools/generate.lua; the host test generated checks that). A point
# nobody listed would be warned of as a misspelt name. Exit status 0 if so.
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
  for p in pairs(require("hooks").Points) do print(p) end') | sort > "$T/listed" || exit 1
grep -rhoE 'hooks\.(point|run)\("[a-z_]+(\.[a-z_]+)+"' "$REPO/src/lua" "$REPO/src/cores" | sed 's/.*("//; s/"$//' | sort -u > "$T/run"
[ -s "$T/listed" ] && [ -s "$T/run" ] || { echo "FAILED: no hook points found"; exit 1; }
MISSING=$(comm -13 "$T/listed" "$T/run")
[ -z "$MISSING" ] || { echo "FAILED: run, but not in hooks.Builtin: $MISSING"; exit 1; }
echo "hooks: $(wc -l < "$T/listed") hook points, each that is run is among them"
