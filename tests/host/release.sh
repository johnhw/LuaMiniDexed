#!/bin/bash
#
# Checks what a release's zips have beside the card (tools/stage-extras.sh): each tool that the
# documentation and the examples there tell a user to run is among them, and starts with
# nothing but what is there; the images and modules are too. On the host. Exit status 0 if so.
#
# Usage: tests/host/release.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
bad=0
no() { echo "  FAILED: $*"; bad=$((bad + 1)); }
"$REPO/tools/stage-extras.sh" "$REPO" "$T/zip" || exit 1
cd "$T/zip" || exit 1
named=$(grep -rhoE 'tools/[A-Za-z0-9_-]+\.(py|sh)' docs examples "$REPO/tools/release-readme.txt" | sort -u)
[ "$(echo "$named" | wc -l)" -ge 8 ] || no "the tools that the docs name: $named"
for f in $named; do
	# (getsysex.sh is on the card)
	[ -f "$f" ] || [ "$f" = tools/getsysex.sh ] || no "$f is named, and is not there: $(grep -rl "$f" docs examples | tr '\n' ' ')"
done
for f in tools/*.py; do
	case $f in tools/cp437.py|tools/pngfile.py) continue ;; esac	# (modules)
	timeout 20 env -u PYTHONPATH python3 -B "$f" --help > "$T/help" 2>&1 || no "$f does not start: $(tail -1 "$T/help")"
done
for f in docs/quickstart.md docs/images/gpio-pinmap.svg examples/scripts/README.md examples/pictures/README.md \
	lua-modules/main.lua lua-modules/BUILD lua-modules/MANIFEST tools/schema.json; do
	[ -s "$f" ] || no "$f is not there"
done
[ -e docs/README.md ] && no "docs/README.md is there"
echo "release: $(echo "$named" | wc -l) tools named, $bad wrong"
[ $bad = 0 ]
