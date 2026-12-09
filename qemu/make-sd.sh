#!/bin/bash
#
# Create a FAT32 SD card image for running MiniDexed in QEMU: qemu/out/sd.img
#
# Contents: src/minidexed.ini (with SoundDevice=null, as QEMU has no audio
# hardware), src/performance.ini and empty sysex/voice and performance folders.
# Everything in qemu/extra/ (if it exists) is copied to the root of the image
# on top, e.g. qemu/extra/sysex/voice/*.syx or a custom minidexed.ini.
#
# Usage: qemu/make-sd.sh [key=value ...]
#   Each key=value overrides a setting in minidexed.ini, e.g.
#   qemu/make-sd.sh ProfileEnabled=1 MIDIDumpEnabled=1
#
# Needs dosfstools (mkfs.vfat) and mtools (mcopy, mmd); no root required.
#
set -e

QDIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$QDIR/.." && pwd)
OUT=$QDIR/out
IMG=$OUT/sd.img
export MTOOLS_SKIP_CHECK=1

mkdir -p "$OUT"
rm -f "$IMG"
truncate -s 64M "$IMG"			# QEMU requires a power-of-two SD size
mkfs.vfat -F 32 -n MINIDEXED "$IMG" >/dev/null

sed 's/^SoundDevice=.*/SoundDevice=null/' "$REPO/src/minidexed.ini" > "$OUT/minidexed.ini"
for kv in "$@"; do
	key=${kv%%=*}
	if grep -q "^#\?$key=" "$OUT/minidexed.ini"; then
		sed -i "s|^#\?$key=.*|$kv|" "$OUT/minidexed.ini"
	else
		echo "$kv" >> "$OUT/minidexed.ini"
	fi
done

mcopy -i "$IMG" "$OUT/minidexed.ini" "$REPO/src/performance.ini" ::/
mmd -i "$IMG" ::/sysex ::/sysex/voice ::/performance
rm -rf "$OUT/test" && python3 "$REPO/tests/gen-config-tests.py" "$OUT/test/config" >/dev/null
mcopy -s -i "$IMG" "$OUT/test" ::/	# config loader test cases (CConfig::VerifyLua)
if [ -d "$QDIR/extra" ] && [ -n "$(ls -A "$QDIR/extra")" ]; then
	mcopy -o -s -i "$IMG" "$QDIR"/extra/* ::/
fi

echo "Created $IMG"
mdir -/ -b -i "$IMG" ::/
