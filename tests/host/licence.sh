#!/bin/bash
#
# A kernel without the synths that are under the GPL version 3 only is under "version 3 or later": what is under
# version 3 only lies in the folder of a synth whose core.mk says so ("# GPL-3.0-only:", tools/synths.sh -o),
# nothing elsewhere in the sources takes a file of it, and of a build without it neither the C++'s list of synths
# nor the Lua modules have any.
#
# Usage: tests/host/licence.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
cd "$REPO" || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
bad() { echo "FAILED: $*"; STATUS=1; }
ONLY=$(grep -l '^# GPL-3.0-only:' src/cores/*/core.mk | cut -d/ -f3)
[ -n "$ONLY" ] || bad "no synth is marked: is the mark another now?"
REST=$(tools/synths.sh -o)
inside=$(echo "$ONLY" | sed 's|.*|:!src/cores/&|')
# shellcheck disable=SC2086
git grep -lE 'SPDX-License-Identifier: (GPL-[23]\.0-only|GPL-[23]\.0 *$|AGPL|CC-BY-NC)' -- src patch_editor $inside > "$T/only" && bad "under one version only, and not in a synth that is marked: $(tr '\n' ' ' < "$T/only")"
for c in $ONLY; do
	case " $REST " in *" $c "*) bad "tools/synths.sh -o has $c" ;; esac
	git grep -nE "(#include|require).*[\"'(/]$c(/|\.h|[\"'])" -- src patch_editor/wasm ":!src/cores/$c" > "$T/uses" && bad "$c is taken by others: $(head -3 "$T/uses")"
done
# shellcheck disable=SC2086
sh src/cores/cores.sh src/cores $REST > "$T/cores.h"
(cd src && SYNTH_CORE=$REST python3 lua/embed.py --sd "$T/lua" >/dev/null) || bad "the Lua modules"
[ -s "$T/lua/main.lua" ] || bad "no Lua modules were written"
for c in $ONLY; do
	grep -q "$c" "$T/cores.h" && bad "cores.h has $c"
	for f in $(cd "src/cores/$c/lua" && ls); do [ -e "$T/lua/$f" ] && bad "the Lua modules have $c's $f"; done
done
[ $STATUS = 0 ] && echo "without $(echo $ONLY): $REST: version 3 or later"
exit $STATUS
