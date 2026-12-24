#!/bin/bash
#
# Host test of circle-hd44780-fast.diff (notes/upstream_patches.md): Circle's
# HD44780 driver as released and as patched, each driven with the same random
# screen writes at several sizes (hd44780-test.cpp). The patched one must
# leave the simulated display showing the same after every step, at least 3
# times quicker, with the HD44780's times between instructions kept (37 us;
# 1.52 ms after a clear), and must start a display left in any state (a
# restart that leaves it its power). Needs g++ and Circle's git history.
#
# Usage: tests/host/hd44780/hd44780-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

mkdir -p "$OUT/old/addon/display" "$OUT/new/addon/display"

for f in hd44780device.h hd44780device.cpp chardevice.h chardevice.cpp; do
	git -C "$CIRCLE" show "HEAD:addon/display/$f" > "$OUT/old/addon/display/$f"
	cp "$OUT/old/addon/display/$f" "$OUT/new/addon/display/$f"
done
for p in display-failed hd44780-fast; do
	patch -s -p1 -d "$OUT/new" < "$REPO/src/patches/circle-$p.diff"
done
for v in old new; do
	D=$OUT/$v/addon/display
	Def=; [ $v = old ] || Def=-DPATCHED
	g++ -O2 -std=c++17 -w $Def -I"$HERE/inc" -I"$D" -o "$OUT/$v-test" \
		"$HERE/hd44780-test.cpp" "$D/hd44780device.cpp" "$D/chardevice.cpp"
done

failed=0
for size in "16 2" "20 4" "16 4" "40 2" "16 1" "8 2" "20 2" "24 2"; do
	for seed in 1 2 3; do
		"$OUT/old-test" $size 3000 $seed > "$OUT/old.txt"
		"$OUT/new-test" $size 3000 $seed > "$OUT/new.txt"
		if ! cmp -s <(grep -v '^timing' "$OUT/old.txt") <(grep -v '^timing' "$OUT/new.txt"); then
			echo "FAILED ${size/ /x} seed $seed: the display differs from step" \
				"$(diff <(grep -v '^timing' "$OUT/old.txt") <(grep -v '^timing' "$OUT/new.txt") | head -1)"
			failed=1
			continue
		fi
		read -r _ old_us _ _ < <(grep '^timing' "$OUT/old.txt")
		read -r _ new_us gap clear < <(grep '^timing' "$OUT/new.txt")
		if ! awk -v o="$old_us" -v n="$new_us" -v g="$gap" -v c="$clear" \
			'BEGIN { exit !(n * 3 <= o && g >= 37 && c >= 1520) }'; then
			echo "FAILED ${size/ /x} seed $seed: $new_us us a character (was $old_us)," \
				"$gap us between instructions, $clear after a clear"
			failed=1
		elif [ "$seed" = 1 ]; then
			echo "ok ${size/ /x}: the same display; $new_us us a character (was $old_us)," \
				"at least $gap us between instructions, $clear after a clear"
		fi
	done
done
if "$OUT/new-test" 20 4 3000 1 lossy > "$OUT/new.txt"; then
	echo "ok transfers lost: put right by the next write"
else
	echo "FAILED transfers lost: $(cat "$OUT/new.txt")"
	failed=1
fi
for size in "16 2" "20 4" "16 1"; do
	if "$OUT/new-test" $size 2000 1 restart > "$OUT/new.txt"; then
		echo "ok ${size/ /x} started again from any state: what is written shows"
	else
		echo "FAILED ${size/ /x} started again: $(cat "$OUT/new.txt")"
		failed=1
	fi
done
[ $failed = 0 ] && echo "hd44780: all passed"
exit $failed
