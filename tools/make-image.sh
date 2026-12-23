#!/bin/bash
#
# Makes an empty SD card image with a FAT32 file system labelled MINIDEXED,
# and prints how mtools names its file system (IMG, or IMG@@1M).
#
# Usage: tools/make-image.sh [-p] [-c KB] IMG SIZE
#   -p    an MBR partition table with one bootable FAT32 partition at 1 MiB,
#         as the Pi's firmware needs (notes/make-hw-sd.sh, the release's
#         image); without, a bare file system (QEMU's: qemu/make-sd.sh)
#   -c KB the cluster size (e.g. 32: recordings are written fast, notes/
#         recording.md); FAT32 needs 65525 clusters, so SIZE / KB must be
#         more (7G at 32 KB: 229376). Default: mkfs.vfat's (512 bytes up
#         to 260 MB)
#   SIZE  as truncate takes it (64M, 256M, 7G; QEMU needs a power of two).
#         The file is sparse: a large one takes no room until written
#
# Needs dosfstools (mkfs.vfat), and sfdisk for -p. An IMG there already is
# replaced.
#
set -e
PART= CLUSTER=()
[ "$1" = -p ] && { PART=1; shift; }
[ "$1" = -c ] && { CLUSTER=(-s $(( $2 * 2 ))); shift 2; }
IMG=$1 SIZE=$2
[ -n "$IMG" ] && [ -n "$SIZE" ] || { sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1; }
rm -f "$IMG"
truncate -s "$SIZE" "$IMG"
if [ -n "$PART" ]; then
	echo 'start=2048, type=c, bootable' | sfdisk -q "$IMG"
	SECTORS=$(( $(stat -c %s "$IMG") / 512 - 2048 ))
	mkfs.vfat -F 32 "${CLUSTER[@]}" -n MINIDEXED --offset 2048 "$IMG" $((SECTORS / 2)) >/dev/null
	echo "$IMG@@1M"
else
	mkfs.vfat -F 32 "${CLUSTER[@]}" -n MINIDEXED "$IMG" >/dev/null
	echo "$IMG"
fi
