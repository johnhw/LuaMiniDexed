#!/bin/bash
#
# Host test of the rotary encoders (src/core/encoder.cpp), with Circle's own
# interrupt code (lib/gpiomanager.cpp), on pins that bounce; see
# encoder-test.cpp. Needs g++.
#
# Usage: tests/host/encoder/encoder-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

# Stand-ins for the headers: encoder-test.cpp has what they would give
mkdir -p "$OUT/inc/circle"
for h in luaapi trace gpio circle/gpiopin circle/interrupt circle/types circle/memio circle/bcm2835 \
	 circle/bcm2835int circle/synchronize circle/timer; do
	echo "#include \"$HERE/pins.h\"" > "$OUT/inc/$h.h"
done
git -C "$CIRCLE" show HEAD:include/circle/gpiomanager.h > "$OUT/inc/circle/gpiomanager.h"
git -C "$CIRCLE" show HEAD:lib/gpiomanager.cpp > "$OUT/gpiomanager.cpp"
cp "$SRC"/core/encoder.{h,cpp} "$OUT"		# (away from the real headers)

build() {
	g++ -O2 -g -std=c++14 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all \
		-I"$OUT" -I"$OUT/inc" -o "$OUT/encoder-test" \
		"$HERE/encoder-test.cpp" "$OUT/encoder.cpp" "$OUT/gpiomanager.cpp"
}
build
"$OUT/encoder-test"

# The fault put back: the acknowledge left to Circle
sed -i '/AcknowledgeInterrupt/d; s/, this, FALSE)/, this)/' "$OUT/encoder.cpp"
build
if "$OUT/encoder-test" > "$OUT/fault.txt"; then
	echo "FAILED: passes with the pins read before the acknowledge: it tests nothing"
	exit 1
fi
echo "with the pins read before the acknowledge: $(grep -c FAILED "$OUT/fault.txt") cases fail, as they should"
