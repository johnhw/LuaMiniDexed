#!/bin/bash
#
# Package a release (notes/releasing.md): build every Pi model's kernel from
# the checked-out tag, and write to OUT:
#   MiniDexed-VERSION-image.zip  an SD card image (MiniDexed-VERSION.img),
#                                README.txt, docs/, lua-modules/, examples/,
#                                tools/
#   MiniDexed-VERSION-files.zip  the card's files (sdcard/), README.txt,
#                                docs/, lua-modules/, examples/, tools/,
#                                patch_editor/
#   MiniDexed-VERSION-editor.zip the patch editor alone (patch_editor/:
#                                site/, serve.py, README.txt, and the pages in
#                                one file each, tools/editor-single.py)
#   MiniDexed-VERSION-dx7-kernels.zip   the kernels with the DX7 alone, to copy
#                                over the card's (which have every synth of
#                                tools/synths.sh), with a README.txt
#   minidexed-editor.html, minidexed-live.html   those pages again, to download
#                                and open: what the README tells users
#   SHA256SUMS.txt
#
# Run from the repository (on a Windows drive, as tr -d '\r' < THIS | bash -s --
# ARGS), with the tag VERSION checked out and a clean working tree.
#
# Usage: tools/package-release.sh [-c CLONE] [-o OUT] [-k] [-f] VERSION
#   -c CLONE  the build clone (default ~/build/MiniDexed), set up as in
#             notes/build.md; the working tree is synced into it
#   -o OUT    where the zips go (default ~/build/release/VERSION). It is
#             emptied first: a folder with anything but an earlier package
#             in it is refused
#   -k        keep the kernels in CLONE/sdcard/ (built from this tree with
#             this VERSION by an earlier run) instead of building them
#   -f        a test package: any tree, tagged or not, clean or not; the
#             version gets the commit's hash
#
# Needs: the toolchains of notes/build.md, python3, dosfstools, mtools,
# sfdisk, zip; the network on first use (Circle's boot files, the Wi-Fi
# firmware, Soundplantage's performances are downloaded once).
#
set -e

CLONE=$HOME/build/MiniDexed
OUT=""
KEEP=""
FORCE=""
while getopts "c:o:kf" opt; do
	case $opt in
	c) CLONE=$OPTARG ;;
	o) OUT=$OPTARG ;;
	k) KEEP=1 ;;
	f) FORCE=1 ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "${BASH_SOURCE[0]}" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))
VERSION=$1
[ -n "$VERSION" ] || { echo "package-release.sh: give the VERSION (the tag)" >&2; exit 1; }

REPO=$(git rev-parse --show-toplevel)
COMMIT=$(git -C "$REPO" rev-parse --short HEAD)
if [ -z "$FORCE" ]; then
	[ "$(git -C "$REPO" describe --tags --exact-match HEAD 2>/dev/null)" = "$VERSION" ] ||
		{ echo "package-release.sh: HEAD is not tagged $VERSION (-f for a test package)" >&2; exit 1; }
	[ -z "$(git -C "$REPO" status --porcelain --untracked-files=no)" ] ||
		{ echo "package-release.sh: the working tree has changes (-f for a test package)" >&2; exit 1; }
else
	VERSION=$VERSION-$COMMIT
fi
OUT=${OUT:-$HOME/build/release/$VERSION}
# (stage/: a run cut short; SHA256SUMS.txt: a finished one)
if [ -e "$OUT" ] && [ -n "$(ls -A "$OUT")" ] && [ ! -d "$OUT/stage" ] && [ ! -f "$OUT/SHA256SUMS.txt" ]; then
	echo "package-release.sh: $OUT has other files in it: it would be emptied" >&2
	exit 1
fi
SOUNDPLANTAGE=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
CACHE=${HW_CACHE:-$HOME/build/hw-cache}
NAME=MiniDexed-$VERSION
export MTOOLS_SKIP_CHECK=1
for t in python3 mkfs.vfat mcopy sfdisk zip; do
	command -v $t >/dev/null || { echo "package-release.sh: needs $t" >&2; exit 1; }
done
[ -d "$CLONE/.git" ] || { echo "package-release.sh: no build clone $CLONE (notes/build.md)" >&2; exit 1; }

sync() {
	(cd "$REPO" && tr -d '\r' < tools/sync-to-build-clone.sh | bash -s -- "$CLONE" >/dev/null)
}
step() { echo "== $*"; }

# 1-2. The tree. The version on the boot screen is buildinfo's stamp
# (tools/buildinfo.py, at build time): the tag, as the tree is clean and at
# it (that the kernels are of it is checked below)
step "sync to $CLONE, version $VERSION"
sync

# 3. The kernels: each model's with all the synths, for the card, and with the DX7 alone
SYNTHS=$("$CLONE/tools/synths.sh")
mkdir -p "$CLONE/sdcard"
if [ -z "$KEEP" ]; then
	rm -f "$CLONE"/sdcard/kernel*.img "$CLONE"/sdcard/dx7/kernel*.img
	step "kernels for every model (log: $CLONE/build-hw-all.log)"
	SYNTH_CORE=$SYNTHS DX7_TOO=1 bash "$CLONE/tools/build-hw-all.sh" "$CLONE" > "$CLONE/build-hw-all.log" 2>&1 ||
		{ echo "package-release.sh: build failed: $CLONE/build-hw-all.log" >&2; exit 1; }
fi
KERNELS=$(cd "$CLONE/sdcard" && ls kernel*.img)
[ "$(echo "$KERNELS" | wc -l)" -ge 5 ] || { echo "package-release.sh: kernels missing in $CLONE/sdcard: $KERNELS" >&2; exit 1; }
# (each image says which build it is: tools/buildinfo.py's describe, and its synth cores)
BUILD=$(git -C "$REPO" describe --tags --dirty --always)
for k in $KERNELS; do
	for kind in "$k: $BUILD ($SYNTHS)" "dx7/$k: $BUILD (dexed)"; do
		is=$(python3 -B "$CLONE/tools/deploy.py" build "$CLONE/sdcard/${kind%%: *}" || true)
		[ "$is" = "$CLONE/sdcard/$kind" ] ||
			{ echo "package-release.sh: not the kernel $kind: $is" >&2; exit 1; }
	done
done

# 4. The card's files (tools/stage-card.sh, as CI's), with the release's
# hardware named in its minidexed.lua (the board preset hwconfig/luaminidexed.lua:
# README.md's pinout)
step "card files"
rm -rf "$OUT" && mkdir -p "$OUT"
STAGE=$OUT/stage
CARD=$STAGE/sdcard
SYNTH_CORE=$SYNTHS HW_CACHE=$CACHE SOUNDPLANTAGE=$SOUNDPLANTAGE CMDLINE_EXTRA= \
	bash "$CLONE/tools/stage-card.sh" -b luaminidexed "$CLONE" "$CARD"
cp "$CLONE"/sdcard/kernel*.img "$CARD/"
grep -q '^network.enabled = true ' "$CARD/minidexed.lua" &&
grep -q '^record.mode = "loop" ' "$CARD/minidexed.lua" ||
	{ echo "package-release.sh: the card's minidexed.lua lacks a new user's settings (tools/stage-card.sh)" >&2; exit 1; }
grep -q 'ssid="my-ssid"' "$CARD/wpa_supplicant.conf" ||
	{ echo "package-release.sh: the card's wpa_supplicant.conf is not the template" >&2; exit 1; }
grep -q '^board = "luaminidexed" ' "$CARD/minidexed.lua" && cmp -s "$REPO/hwconfig/luaminidexed.lua" "$CARD/boards/luaminidexed.lua" ||
	{ echo "package-release.sh: the card lacks the release's hardware (board, hwconfig/luaminidexed.lua)" >&2; exit 1; }

# 5. What is beside the card's files: lua-modules/ (BUILD matches the
# kernels), examples/, docs/, tools/
step "lua-modules, examples, docs, tools"
bash "$CLONE/tools/stage-extras.sh" "$CLONE" "$STAGE"

# 5b. The patch editor: the committed site (its engine built by
# patch_editor/wasm/build.sh), with its help up to date, and its launcher
step "patch editor"
python3 "$CLONE/tools/md2html.py" --check \
	"$CLONE/docs/patch_editor.md" "$CLONE/patch_editor/site/help.html" ||
	{ echo "package-release.sh: run tools/md2html.py and commit help.html" >&2; exit 1; }
for f in index.html live.html engine.mjs engine.wasm schema.json layout.json help.html; do
	[ -s "$CLONE/patch_editor/site/$f" ] || { echo "package-release.sh: patch_editor/site/$f missing" >&2; exit 1; }
done
mkdir -p "$STAGE/patch_editor"
cp -r "$CLONE/patch_editor/site" "$STAGE/patch_editor/"
cp "$CLONE/patch_editor/serve.py" "$STAGE/patch_editor/"
python3 "$CLONE/tools/editor-single.py" "$CLONE/patch_editor/site" "$STAGE/patch_editor" >/dev/null	# (the same in one file a page)
ETITLE="MiniDexed $VERSION patch editor"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@UNDERLINE@/$(printf '%*s' ${#ETITLE} '' | tr ' ' =)/" \
	"$CLONE/tools/editor-readme.txt" > "$STAGE/patch_editor/README.txt"

# 6. The SD card image: one bootable FAT32 partition at 1 MiB, 7 GiB (it
# fits any card sold as 8 GB, which hold 7.4-7.9 GB), 32 KB clusters (a
# recording is saved fast, and there is room for hours of them:
# notes/recording.md). Sparse: it takes no room here, and zips small.
step "image"
IMG=$STAGE/$NAME.img
MT=$(bash "$CLONE/tools/make-image.sh" -p -c 32 "$IMG" 7G)
mcopy -s -i "$MT" "$CARD"/* ::/

# 7. The readmes
readme() {	# TEMPLATE TITLE
	sed -e "s/@VERSION@/$VERSION/g" -e "s/@COMMIT@/$COMMIT/g" -e "s/@DATE@/$(date +%F)/g" \
		-e "s/@UNDERLINE@/$(printf '%*s' ${#2} '' | tr ' ' =)/" "$CLONE/tools/$1"
}
readme release-readme.txt "MiniDexed $VERSION (Lua edition)" > "$STAGE/README.txt"
mkdir -p "$STAGE/dx7-kernels"
cp "$CLONE"/sdcard/dx7/kernel*.img "$STAGE/dx7-kernels/"
readme dx7-kernels-readme.txt "MiniDexed $VERSION: kernels with the DX7 alone" > "$STAGE/dx7-kernels/README.txt"

# 8. The zips
step "zips in $OUT"
(cd "$STAGE" && zip -qr "$OUT/$NAME-image.zip" "$NAME.img" README.txt docs lua-modules examples tools)
(cd "$STAGE" && zip -qr "$OUT/$NAME-files.zip" sdcard README.txt docs lua-modules examples tools patch_editor)
(cd "$STAGE" && zip -qr "$OUT/$NAME-editor.zip" patch_editor)
(cd "$STAGE" && zip -qr "$OUT/$NAME-dx7-kernels.zip" dx7-kernels)
cp "$STAGE"/patch_editor/minidexed-*.html "$OUT/"	# (downloads of their own: the way that users are told)
(cd "$OUT" && sha256sum "$NAME-image.zip" "$NAME-files.zip" "$NAME-editor.zip" "$NAME-dx7-kernels.zip" minidexed-*.html > SHA256SUMS.txt)
ls -la "$OUT"
echo "Kernels: $(echo $KERNELS)"
