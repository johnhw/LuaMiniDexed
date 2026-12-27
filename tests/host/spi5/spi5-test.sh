#!/bin/bash
#
# Host test of a Pi 5's SPI (an ST7789, spi.transfer): Circle's driver with
# circle-spi-rp1.diff on a made-up controller; see spi5-test.cpp. Needs g++
# and Circle's git history.
#
# Usage: tests/host/spi5/spi5-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

git -C "$CIRCLE" archive HEAD lib/spimaster-rp1.cpp include/circle/spimaster-rp1.h addon/display | tar x -C "$OUT"
git -C "$OUT" init -q
git -C "$OUT" apply "$REPO/src/patches/circle-spi-rp1.diff"

# Stand-ins for the headers it includes
mkdir -p "$OUT/inc/circle/sched"
cat > "$OUT/inc/circle/spimaster.h" <<'EOF'
#pragma once
#include <stddef.h>
#include <stdint.h>
#include <assert.h>
#define _circle_spimaster_h
#define NO_BUSY_WAIT
#define TRUE true
#define FALSE false
#define BIT(n) (1U << (n))
#define GPIO_PINS 28
#define LOGMODULE(name)
#define LOGWARN(...) (g_nWarnings++)
typedef uint8_t u8; typedef uint32_t u32; typedef uint64_t u64;
typedef unsigned long uintptr;
typedef bool boolean;
extern unsigned g_nWarnings;
u32 read32 (uintptr nAddress);
void write32 (uintptr nAddress, u32 nValue);
enum { GPIOModeAlternateFunction0, GPIOModeAlternateFunction8, GPIOModeNone, GPIOPullModeOff, GPIOPullModeUp,
       GPIODriveStrength12mA, GPIOSlewRateFast };
struct CGPIOPin
{
	void AssignPin (unsigned) {}
	void SetMode (int) {}
	void SetPullMode (int) {}
	void SetDriveStrength (int) {}
	void SetSlewRate (int) {}
};
struct CGenericLock { void Acquire (void) {} void Release (void) {} };
struct CScheduler
{
	static CScheduler *Get (void) { static CScheduler s; return &s; }
	void Yield (void);
};
#include "../../include/circle/spimaster-rp1.h"
EOF
for h in gpiopin genericlock types memio macros logger sysconfig synchronize sched/scheduler; do
	echo '#include <circle/spimaster.h>' > "$OUT/inc/circle/$h.h"
done
g++ -O2 -g -std=c++17 -w -fsanitize=address,undefined -fno-sanitize-recover=all -D__circle__ -DRASPPI=5 -DAARCH=64 \
	-I"$OUT/inc" -o "$OUT/spi5-test" "$HERE/spi5-test.cpp" "$OUT/lib/spimaster-rp1.cpp"
"$OUT/spi5-test"
