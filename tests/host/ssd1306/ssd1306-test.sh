#!/bin/bash
#
# Host test of circle-ssd1306-changes.diff and circle-ssd1306-sh1106.diff (notes/upstream_patches.md):
# Circle's SSD1306 driver as released and as patched, each driven with the
# same random screen writes at each size (ssd1306-test.cpp). The patched one
# must leave the simulated display showing the same after every step, with at
# least 4 times fewer bytes on the bus. At 132x64 (an SSD1305), which
# overran the released driver's frame, the patched one is compared with
# itself made to send the whole frame at each write. The patched one runs
# under the address and undefined behaviour sanitizers. An SH1106, simulated, must show what an
# SSD1306 does. Needs g++ and
# Circle's git history.
#
# Usage: tests/host/ssd1306/ssd1306-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

mkdir -p "$OUT/old/addon/display" "$OUT/new/addon/display" "$OUT/whole"

for f in ssd1306device.h ssd1306device.cpp chardevice.h chardevice.cpp font6x8.h; do
	git -C "$CIRCLE" show "HEAD:addon/display/$f" > "$OUT/old/addon/display/$f"
	cp "$OUT/old/addon/display/$f" "$OUT/new/addon/display/$f"
done
for p in display-failed ssd1306-changes ssd1306-sh1106; do
	patch -s -p1 -d "$OUT/new" < "$REPO/src/patches/circle-$p.diff"
done
# (Circle's has 2 rows whatever the height: as many as the patched one's here)
sed -i 's/SSD1306_ROWS)/nHeight \/ 16)/' "$OUT/old/addon/display/ssd1306device.cpp"
cp -r "$OUT/new/addon" "$OUT/whole/"
sed -i 's/if (!m_bShownValid)/if (true)/' "$OUT/whole/addon/display/ssd1306device.cpp"
cmp -s "$OUT/new/addon/display/ssd1306device.cpp" "$OUT/whole/addon/display/ssd1306device.cpp" &&
	{ echo "FAILED: no m_bShownValid in the patched driver to change"; exit 1; }
for v in old new whole; do
	D=$OUT/$v/addon/display
	San=; [ $v = old ] || San="-DPATCHED -fsanitize=address,undefined -fno-sanitize-recover=all"
	g++ -O2 -std=c++17 -w $San -I"$HERE/inc" -I"$D" -o "$OUT/$v-test" \
		"$HERE/ssd1306-test.cpp" "$D/ssd1306device.cpp" "$D/chardevice.cpp"
done

failed=0
for size in "128 32" "128 64" "132 32"; do
	for seed in 1 2 3; do
		"$OUT/old-test" $size 3000 $seed > "$OUT/old.txt"
		"$OUT/new-test" $size 3000 $seed > "$OUT/new.txt"
		if ! cmp -s <(grep -v '^bytes' "$OUT/old.txt") <(grep -v '^bytes' "$OUT/new.txt"); then
			echo "FAILED ${size/ /x} seed $seed: the display differs from step" \
				"$(diff <(grep -v '^bytes' "$OUT/old.txt") <(grep -v '^bytes' "$OUT/new.txt") | head -1)"
			failed=1
			continue
		fi
		read -r _ old_bytes < <(grep '^bytes' "$OUT/old.txt")
		read -r _ new_bytes < <(grep '^bytes' "$OUT/new.txt")
		if [ $((new_bytes * 4)) -gt "$old_bytes" ]; then
			echo "FAILED ${size/ /x} seed $seed: $new_bytes bytes a write (was $old_bytes)"
			failed=1
		elif [ "$seed" = 1 ]; then
			echo "ok ${size/ /x}: the same display; $new_bytes bytes a write (was $old_bytes)"
		fi
	done
done
if "$OUT/whole-test" 132 64 3000 1 > "$OUT/old.txt" && "$OUT/new-test" 132 64 3000 1 > "$OUT/new.txt" &&
   cmp -s <(grep -v '^bytes' "$OUT/old.txt") <(grep -v '^bytes' "$OUT/new.txt"); then
	echo "ok 132x64: as with the whole frame sent" \
		"($(grep '^bytes' "$OUT/new.txt" | cut -d' ' -f2) bytes a write, was $(grep '^bytes' "$OUT/old.txt" | cut -d' ' -f2))"
else
	echo "FAILED 132x64"
	failed=1
fi
if "$OUT/new-test" 128 64 3000 1 lossy > "$OUT/new.txt"; then
	echo "ok transfers lost: put right by the next write"
else
	echo "FAILED transfers lost: $(cat "$OUT/new.txt")"
	failed=1
fi
for size in "128 32" "128 64" "132 64"; do
	if "$OUT/new-test" $size 300 1 restart > "$OUT/new.txt"; then
		echo "ok ${size/ /x}: every row and character code; on and right again after its power went"
	else
		echo "FAILED ${size/ /x} started again: $(cat "$OUT/new.txt")"
		failed=1
	fi
done
if "$OUT/new-test" 128 64 3000 1 sh1106 > "$OUT/new.txt"; then
	echo "ok an SH1106: as an SSD1306 shows it ($(cut -d' ' -f2 "$OUT/new.txt") bytes a write)"
else
	echo "FAILED an SH1106: $(cat "$OUT/new.txt")"
	failed=1
fi
[ $failed = 0 ] && echo "ssd1306: all passed"
exit $failed
