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
for f in docs/quickstart.md docs/images/gpio-pinmap.svg docs/images/hdmi_fonts_more.png \
	examples/scripts/README.md examples/pictures/README.md \
	lua-modules/main.lua tools/schema.json; do
	[ -s "$f" ] || no "$f is not there"
done
# getsysex.sh on a computer with curl and no wget (a Mac): each bank once, none left in part; and with neither
mkdir "$T/bin" "$T/get"
for f in sh mkdir mv; do ln -s "$(command -v $f)" "$T/bin/$f"; done
(cd "$T/get" && PATH=$T/bin sh "$REPO/tools/getsysex.sh") > "$T/said" 2>&1 && no "getsysex.sh: no error with neither wget nor curl"
grep -q "needs wget or curl" "$T/said" || no "getsysex.sh with neither: $(tail -1 "$T/said")"
printf '#!%s\n[ "$1" = -fL ] && [ "$3" = -o ] || exit 2\ncase $2 in */rom4a.syx) echo half > "$4"; exit 22 ;; esac\necho "$2" > "$4"\n' "$(command -v sh)" > "$T/bin/curl"
chmod +x "$T/bin/curl"
(cd "$T/get" && PATH=$T/bin sh "$REPO/tools/getsysex.sh") > "$T/said" 2>&1
[ "$(ls "$T/get/sysex/voice"/*.syx | wc -l)" = $(($(grep -c '^get ' "$REPO/tools/getsysex.sh") - 1)) ] || no "getsysex.sh with curl: $(ls "$T/get/sysex/voice" | wc -l) files, $(tail -1 "$T/said")"
[ -e "$T/get/sysex/voice/000003_rom4a.syx" ] && no "getsysex.sh with curl: a bank that failed is there"
grep -q "/vrc/vrc112b.syx" "$T/get/sysex/voice/000027_vrc112b.syx" || no "getsysex.sh with curl: the last bank"
[ -e docs/README.md ] && no "docs/README.md is there"
echo "release: $(echo "$named" | wc -l) tools named, $bad wrong"
[ $bad = 0 ]
