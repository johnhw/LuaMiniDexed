#!/bin/bash
#
# Host test of our changes to Circle's FatFs (see fatfs-test.cpp), and of what is
# under it, support/diskio.cpp (card-test.cpp) and the card in RAM (ramcard-test.cpp). Needs g++ and Circle's git history.
#
# Usage: tests/host/fatfs/fatfs-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle
"$PATCHES" copy circle "$OUT/copy" addon/fatfs
FAT=$OUT/copy/addon/fatfs
mkdir "$OUT/fatfs"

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
for pi in 4 3; do
	g++ -DRASPPI=$pi -O2 -std=c++14 -Wall -I"$OUT" -I"$SRC/support" -o "$OUT/card-test" "$HERE/card-test.cpp" "$SRC"/support/{diskio,ramcard,arena}.cpp \
		"$OUT/ff.o" "$OUT/ffunicode.o"
	"$OUT/card-test"
done
g++ -O2 -g -std=c++14 -Wall -I"$OUT" -I"$SRC/support" -o "$OUT/ramcard-test" "$HERE/ramcard-test.cpp" \
	"$SRC"/support/{diskio,ramcard,arena}.cpp "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/ramcard-test"
