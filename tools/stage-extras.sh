#!/bin/bash
#
# Writes what a release's zips have beside the card's files into DEST (tools/package-release.sh):
#   lua-modules/  the built-in Lua modules as card copies
#   examples/     the example scripts, pictures and performances
#   docs/         the user documentation, to read with no network, and the pin map it shows
#   src/cores/    each synth's guide, a README.md, which docs/ has links to
#   tools/        the tools that docs/ tells users to run, with what those need. (The host test
#                 release checks that none is missing, and that each starts there.)
#
# Usage: tools/stage-extras.sh CLONE DEST     (needs python3)
#
set -e
CLONE=$(cd "$1" && pwd) && DEST=$2
[ -n "$DEST" ] || { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1; }
mkdir -p "$DEST" && DEST=$(cd "$DEST" && pwd)
Tools="live.py lua-sysex.py osc.py syslogserver.py deploy.py hwconsole.py
	ini2lua.py schema.json ansi2lua.py fetch-ansi-font.py ans2png.py cp437.py pngfile.py"

(cd "$CLONE/src" && SYNTH_CORE=$("$CLONE/tools/synths.sh") python3 lua/embed.py --sd "$DEST/lua-modules" >/dev/null)
mkdir -p "$DEST/examples" "$DEST/docs/images" "$DEST/tools"
cp -r "$CLONE/examples/scripts" "$CLONE/examples/startup" "$CLONE/examples/pictures" "$CLONE/examples/performances" "$DEST/examples/"
cp "$CLONE"/docs/*.md "$DEST/docs/"
# (the synths' guides where the docs' links look for them, who reads them has no network)
for c in $("$CLONE/tools/synths.sh"); do
	mkdir -p "$DEST/src/cores/$c" && cp "$CLONE/src/cores/$c/README.md" "$DEST/src/cores/$c/"
done
cp "$CLONE"/docs/images/{gpio-pinmap.svg,dashboard.png,patch_editor.png,hdmi_stage.png,hdmi_fonts.png,hdmi_fonts_more.png} "$DEST/docs/images/"
for f in $Tools; do cp "$CLONE/tools/$f" "$DEST/tools/"; done
