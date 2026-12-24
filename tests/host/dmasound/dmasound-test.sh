#!/bin/bash
#
# Host test of circle-sound-unstuck.diff (notes/upstream_patches.md): Circle's
# sound DMA code, patched, against a simulated DMA (dmasound-test.cpp): in step
# again after chunk ends missed with the interrupts off, silent at a halt, and
# a sample rate HDMI has no code for. Needs g++ and Circle's git history.
#
# Usage: tests/host/dmasound/dmasound-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

FILES=(include/circle/sound/soundbasedevice.h include/circle/sound/dmasoundbuffers.h include/circle/sound/soundcontroller.h
	include/circle/dmachannel.h include/circle/dmacommon.h
	lib/sound/soundbasedevice.cpp lib/sound/dmasoundbuffers.cpp lib/dmachannel.cpp)
mkdir -p "$OUT/c" "$OUT/fake/circle"
for f in "${FILES[@]}"; do
	mkdir -p "$OUT/c/$(dirname "$f")"
	git -C "$CIRCLE" show "HEAD:$f" > "$OUT/c/$f"
done
for p in dma-source-stride sound-underruns sound-unstuck; do
	(cd "$OUT/c" && git apply "${FILES[@]/#/--include=}" "$SRC/patches/circle-$p.diff")
done
# Circle's other headers: all fake.h
cp "$HERE/inc/circle/fake.h" "$OUT/fake/circle/"
for h in device spinlock types interrupt machineinfo macros util synchronize \
	 bcm2835int bcm2835 memio timer new; do
	echo '#include <circle/fake.h>' > "$OUT/fake/circle/$h.h"
done
g++ -O1 -g -std=c++17 -w -DRASPPI=3 -fsanitize=address,undefined -fno-sanitize-recover=all \
	-I"$OUT/fake" -I"$OUT/c/include" -o "$OUT/dmasound-test" "$HERE/dmasound-test.cpp" \
	"$OUT"/c/lib/sound/*.cpp "$OUT/c/lib/dmachannel.cpp"
ASAN_OPTIONS=detect_leaks=0 "$OUT/dmasound-test"
