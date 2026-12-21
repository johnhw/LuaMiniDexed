#!/bin/bash
#
# Package a release (notes/releasing.md): build every Pi model's kernel from
# the checked-out tag, and write to OUT:
#   MiniDexed-VERSION-image.zip  an SD card image (MiniDexed-VERSION.img),
#                                README.txt, docs/, lua-modules/, examples/
#   MiniDexed-VERSION-files.zip  the card's files (sdcard/), README.txt,
#                                docs/, lua-modules/, examples/,
#                                patch_editor/
#   MiniDexed-VERSION-editor.zip the patch editor alone (patch_editor/:
#                                site/, serve.py, README.txt)
#   SHA256SUMS.txt
#
# Run from the repository (on a Windows drive, as tr -d '\r' < THIS | bash -s --
# ARGS), with the tag VERSION checked out and a clean working tree.
#
# Usage: tools/package-release.sh [-c CLONE] [-o OUT] [-k] [-f] VERSION
#   -c CLONE  the build clone (default ~/build/MiniDexed), set up as in
#             notes/build.md; the working tree is synced into it
#   -o OUT    where the zips go (default ~/build/release/VERSION)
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
	*) sed -n '2,29p' "${BASH_SOURCE[0]}" >&2; exit 1 ;;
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
STAMP=$VERSION
[ ${#STAMP} -le 16 ] || STAMP=${STAMP:0:16}		# one display line
OUT=${OUT:-$HOME/build/release/$VERSION}
TC=$HOME/toolchains/arm-gnu-toolchain-13.3.rel1-x86_64
SOUNDPLANTAGE=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
CACHE=${HW_CACHE:-$HOME/build/hw-cache}
BOOT=$CLONE/circle-stdlib/libs/circle/boot
NAME=MiniDexed-$VERSION
export MTOOLS_SKIP_CHECK=1
for t in python3 mkfs.vfat mcopy sfdisk zip; do
	command -v $t >/dev/null || { echo "package-release.sh: needs $t" >&2; exit 1; }
done
[ -d "$CLONE/.git" ] || { echo "package-release.sh: no build clone $CLONE (notes/build.md)" >&2; exit 1; }

sync() {
	(cd "$REPO" && tr -d '\r' < notes/sync-to-build-clone.sh | bash -s -- "$CLONE" >/dev/null)
}
step() { echo "== $*"; }

# 1-2. The tree, with the version on the boot screen (in the clone only)
step "sync to $CLONE, version $VERSION"
sync
trap 'sync' EXIT		# takes the stamp out again
sed -i "s/^M.BootText = .*/M.BootText = \"LuaMiniDexed\\\\n$STAMP\"/" "$CLONE/src/lua/display.lua"
sed -i "s/LuaMiniDexed\\\\nLoading\\.\\.\\./LuaMiniDexed\\\\n$STAMP/" "$CLONE/src/core/userinterface.cpp"
grep -qF "LuaMiniDexed\\n$STAMP\"" "$CLONE/src/lua/display.lua" || { echo "package-release.sh: display.lua not stamped" >&2; exit 1; }

# 3. The kernels
mkdir -p "$CLONE/sdcard"
if [ -z "$KEEP" ]; then
	rm -f "$CLONE"/sdcard/kernel*.img
	for RPI in 5 4 3 2 1; do
		if [ $RPI -gt 2 ]; then T=aarch64-none-elf; else T=arm-none-eabi; fi
		step "kernel for RPI=$RPI (log: $CLONE/build-rpi$RPI.log)"
		(cd "$CLONE" && PATH=$TC-$T/bin:$PATH RPI=$RPI bash -ex build.sh > "build-rpi$RPI.log" 2>&1) ||
			{ echo "package-release.sh: build failed: $CLONE/build-rpi$RPI.log" >&2; exit 1; }
		cp "$CLONE"/src/kernel*.img "$CLONE/sdcard/"
	done
fi
KERNELS=$(cd "$CLONE/sdcard" && ls kernel*.img)
[ "$(echo "$KERNELS" | wc -l)" -ge 5 ] || { echo "package-release.sh: kernels missing in $CLONE/sdcard: $KERNELS" >&2; exit 1; }

# 4. The card's files, as .github/workflows/build.yml puts them
step "card files"
rm -rf "$OUT" && mkdir -p "$OUT"
STAGE=$OUT/stage
CARD=$STAGE/sdcard
mkdir -p "$CARD"
[ -f "$BOOT/start4.elf" ] || (cd "$BOOT" && make)
[ -f "$BOOT/armstub8-rpi4.bin" ] || (cd "$BOOT" && PATH=$TC-aarch64-none-elf/bin:$PATH make armstub64)
cp -r "$BOOT"/* "$CARD/"
rm -rf "$CARD"/config*.txt "$CARD/README" "$CARD/Makefile" "$CARD/armstub" "$CARD/COPYING.linux"
cp "$CLONE"/sdcard/kernel*.img "$CARD/"
cp "$CLONE/src/config.txt" "$CLONE/src/config/minidexed.lua" "$CLONE/src/config/performance.lua" "$CARD/"
echo "usbspeed=full fast=true socmaxtemp=78" > "$CARD/cmdline.txt"
mkdir -p "$CARD/tools" "$CARD/lua" "$CARD/boards"
cp "$CLONE/tools/ini2lua.py" "$CLONE/tools/schema.json" "$CARD/tools/"
cp "$CLONE/getsysex.sh" "$CARD/"
cp "$CLONE"/hwconfig/*.lua "$CARD/boards/"
mkdir -p "$CARD/lua/library"		# for performances' load_scripts
cp "$CLONE"/examples/scripts/*.lua "$CARD/lua/library/"
mkdir -p "$CARD/pictures"		# screen.picture (the HDMI screen)
cp "$CLONE"/examples/pictures/*.lua "$CARD/pictures/"
[ -d "$SOUNDPLANTAGE/performance" ] ||
	git clone --depth 1 https://github.com/Banana71/Soundplantage "$SOUNDPLANTAGE"
cp -r "$SOUNDPLANTAGE/performance" "$SOUNDPLANTAGE"/*.pdf "$CARD/"
python3 "$CLONE/tools/ini2lua.py" performance "$CARD/performance" >/dev/null
find "$CARD/performance" -type f -iname '*.ini' -delete
# Circle's template, never a configured one ($CACHE has a real network's)
cp "$CLONE/circle-stdlib/libs/circle/addon/wlan/sample/hello_wlan/wpa_supplicant.conf" "$CARD/"
mkdir -p "$CACHE/firmware"
[ -f "$CACHE/firmware/brcmfmac43455-sdio.bin" ] ||
	(cd "$CACHE/firmware" && make -f "$CLONE/circle-stdlib/libs/circle/addon/wlan/firmware/Makefile")
mkdir -p "$CARD/firmware"
cp "$CACHE"/firmware/* "$CARD/firmware/"
# The release's hardware, as the README's pinout: a DAC on I2S, a 16x2 LCD
# on an I2C backpack at 0x27, two encoders (the menus on GPIO 5, 6, 13; the
# volume on 12, 16, 26); each line is changed in place, so the file reads as
# it plays
release_setting() {	# FROM TO: one line of the card's minidexed.lua
	[ "$(grep -c -F -- "$1" "$CARD/minidexed.lua")" = 1 ] ||
		{ echo "package-release.sh: not once in minidexed.lua: $1" >&2; exit 1; }
	FROM=$1 TO=$2 perl -0pi -e 's/\Q$ENV{FROM}\E/$ENV{TO}/' "$CARD/minidexed.lua"
}
release_setting '  device = "pwm",     ' '  device = "i2s",     '
release_setting '  type = "none",    ' '  type = "hd44780", '
release_setting '  i2c_address = nil,        -- nil: on GPIO pins' '  i2c_address = 0x27,       -- nil: on GPIO pins'
release_setting '    { clock = 10, data = 9, turn = "menu", switch = 11, press_turn' \
	'    { clock = 5, data = 6, switch = 13, turn = "menu", press_turn'
release_setting 'hold = "reboot", hold_time = 120000 },' 'hold = "reboot", hold_time = 120000 },
    { clock = 12, data = 16, switch = 26, turn = "volume:4", click = "mute" },'
# A Pi 4's TG preset, by name (one image serves every model)
printf '\n-- A Pi 4 plays 32 TGs at 48 kHz (lua/tgpresets.lua)\nif platform.Model == 4 then engine.preset = "TG32 48kHz" end\n' >> "$CARD/minidexed.lua"
grep -q '^\s*enabled = false,.*master switch' "$CARD/minidexed.lua" ||
	{ echo "package-release.sh: the default minidexed.lua has the network on" >&2; exit 1; }
grep -q '^if platform.Model == 4 then engine.preset = "TG32 48kHz" end$' "$CARD/minidexed.lua" ||
	{ echo "package-release.sh: the default minidexed.lua has no Pi 4 preset" >&2; exit 1; }

# 5. The Lua modules as card copies (BUILD matches the stamped kernels)
step "lua-modules"
(cd "$CLONE/src" && python3 lua/embed.py --sd "$STAGE/lua-modules" lua/*.lua lua/*/*.lua)
mkdir -p "$STAGE/examples"
cp -r "$CLONE/examples/scripts" "$STAGE/examples/"
cp -r "$CLONE/examples/pictures" "$STAGE/examples/"
mkdir -p "$STAGE/docs"			# the user documentation, to read offline
cp "$CLONE"/docs/*.md "$STAGE/docs/"

# 5b. The patch editor: the committed site (its engine built by
# patch_editor/wasm/build.sh), with its help up to date, and its launcher
step "patch editor"
python3 "$CLONE/tools/md2html.py" --check \
	"$CLONE/docs/patch_editor.md" "$CLONE/patch_editor/site/help.html" ||
	{ echo "package-release.sh: run tools/md2html.py and commit help.html" >&2; exit 1; }
for f in index.html engine.mjs engine.wasm schema.json layout.json help.html; do
	[ -s "$CLONE/patch_editor/site/$f" ] || { echo "package-release.sh: patch_editor/site/$f missing" >&2; exit 1; }
done
mkdir -p "$STAGE/patch_editor"
cp -r "$CLONE/patch_editor/site" "$STAGE/patch_editor/"
cp "$CLONE/patch_editor/serve.py" "$STAGE/patch_editor/"
ETITLE="MiniDexed $VERSION patch editor"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@UNDERLINE@/$(printf '%*s' ${#ETITLE} '' | tr ' ' =)/" \
	"$CLONE/tools/editor-readme.txt" > "$STAGE/patch_editor/README.txt"

# 6. The SD card image: one bootable FAT32 partition at 1 MiB
step "image"
IMG=$STAGE/$NAME.img
truncate -s 256M "$IMG"
echo 'start=2048, type=c, bootable' | sfdisk -q "$IMG"
SECTORS=$(( $(stat -c %s "$IMG") / 512 - 2048 ))
mkfs.vfat -F 32 -n MINIDEXED --offset 2048 "$IMG" $((SECTORS / 2)) >/dev/null
mcopy -s -i "$IMG@@1M" "$CARD"/* ::/

# 7. The readme
TITLE="MiniDexed $VERSION (Lua edition)"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@COMMIT@/$COMMIT/g" -e "s/@DATE@/$(date +%F)/g" \
	-e "s/@UNDERLINE@/$(printf '%*s' ${#TITLE} '' | tr ' ' =)/" \
	"$CLONE/tools/release-readme.txt" > "$STAGE/README.txt"

# 8. The zips
step "zips in $OUT"
(cd "$STAGE" && zip -qr "$OUT/$NAME-image.zip" "$NAME.img" README.txt docs lua-modules examples)
(cd "$STAGE" && zip -qr "$OUT/$NAME-files.zip" sdcard README.txt docs lua-modules examples patch_editor)
(cd "$STAGE" && zip -qr "$OUT/$NAME-editor.zip" patch_editor)
(cd "$OUT" && sha256sum "$NAME-image.zip" "$NAME-files.zip" "$NAME-editor.zip" > SHA256SUMS.txt)
ls -la "$OUT"
echo "Kernels: $(echo $KERNELS)"
