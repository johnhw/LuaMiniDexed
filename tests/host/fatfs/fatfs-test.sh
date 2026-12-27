#!/bin/bash
#
# Host test of our changes to Circle's FatFs (see fatfs-test.cpp, and
# card-test.cpp for its diskio.cpp). Needs g++ and Circle checked out and patched.
#
# Usage: tests/host/fatfs/fatfs-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
FAT=${FAT:-$REPO/circle-stdlib/libs/circle/addon/fatfs}
grep -q "f_replace" "$FAT/ff.h" 2>/dev/null || {
	echo "Circle is not checked out and patched (qemu/build.sh)"
	exit 77
}
OUT=${TMPDIR:-/tmp}/fatfs-test.$$
mkdir -p "$OUT/fatfs"
trap 'rm -rf "$OUT"' EXIT

# Circle's FatFs, with f_mkfs (its locks are the test's)
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
g++ -O2 -std=c++14 -Wall -I"$OUT" -o "$OUT/fatfs-test" "$HERE/fatfs-test.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/fatfs-test"

# (what diskio.cpp uses of Circle)
mkdir -p "$OUT/circle"
cat > "$OUT/circle/device.h" << 'EOF'
#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>
typedef uint8_t u8; typedef uint32_t u32; typedef uint64_t u64; typedef uintptr_t uintptr; typedef int boolean;
#define TRUE 1
#define FALSE 0
#define DEVICE_IOCTL_SYNC 0
class CDevice
{
public:
	int Read (void *p, size_t n);
	int Write (const void *p, size_t n);
	u64 Seek (u64 n)		{ return m_nOffset = n; }
	u64 GetSize (void) const;
	int IOCtl (int, void *)		{ return 0; }
	boolean RemoveDevice (void)	{ return TRUE; }
	void RegisterRemovedHandler (void (*) (CDevice *, void *), void *) {}
	u64 m_nOffset;
};
EOF
cat > "$OUT/circle/devicenameservice.h" << 'EOF'
#pragma once
#include <circle/device.h>
struct CDeviceNameService
{
	static CDeviceNameService *Get (void) { static CDeviceNameService s; return &s; }
	CDevice *GetDevice (const char *pName, int);
};
EOF
echo '#include <circle/device.h>' | tee "$OUT/circle/types.h" > "$OUT/circle/util.h"
cp "$FAT/diskio.cpp" "$OUT/fatfs/"
g++ -O2 -std=c++14 -w -I"$OUT" -I"$OUT/fatfs" -o "$OUT/card-test" "$HERE/card-test.cpp" "$OUT/fatfs/diskio.cpp" \
	"$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/card-test"
