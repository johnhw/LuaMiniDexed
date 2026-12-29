#!/bin/bash
#
# Host test of Bluetooth LE MIDI (src/ble, notes/ble.md): NimBLE's host with our porting layer, HCI reader and services, on
# a made-up controller with a made-up phone, honest and hostile, under the address and undefined-behaviour sanitizers; and first
# what the Lua side does (src/ble/lua/bluetooth.lua, bluetooth.lua here).
#
# Usage: tests/host/ble/ble-test.sh [LINKS]   (hostile links; default 300: medium's ble-long has 10,000)
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
"$LUAJIT" "$HERE/bluetooth.lua" "$REPO"
N=${NIMBLE:-$SRC/ble/upstream}
[ -e "$N/nimble/host/src/ble_hs.c" ] || skip "the submodule src/ble/upstream is not checked out"
mkdir -p "$OUT/circle"
printf '%s\n' '#include <stdint.h>' '#include <stddef.h>' 'typedef uint8_t u8;' 'typedef uint16_t u16;' \
	'typedef uint32_t u32;' > "$OUT/circle/types.h"
FLAGS=(-O1 -g -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$OUT")
[ -n "$NIMBLE" ] || [ "$(sh "$SRC/cores/apply-patches.sh" ../ble)" = yes ] || { echo "FAILED: the diffs do not go on"; exit 1; }
mapfile -t NIMBLE_SOURCES < <(sh "$SRC/ble/nimble.sh" "$N" sources)
mapfile -t NIMBLE_INCLUDE < <(sh "$SRC/ble/nimble.sh" "$N" include | sed 's/^/-I/')
i=0
for f in "${NIMBLE_SOURCES[@]}" "$SRC/ble/npl.c" "$SRC/ble/service.c"; do
	# (it copies 0 bytes from NULL here and there: undefined by the letter, harmless)
	gcc -std=gnu11 "${FLAGS[@]}" -fno-sanitize=nonnull-attribute -I"$SRC/ble/port" "${NIMBLE_INCLUDE[@]}" -c "$f" -o "$OUT/$((++i)).o"
done
g++ -std=gnu++17 "${FLAGS[@]}" -I"$SRC" -I"$SRC/midi" -I"$SRC/ble/port" "${NIMBLE_INCLUDE[@]}" -o "$OUT/ble-test" \
	"$HERE/ble-test.cpp" "$SRC/ble/h4.cpp" "$SRC/ble/blemidi.cpp" "$SRC/midi/midiparser.cpp" "$OUT"/*.o
# (what an assert jumps out of is not freed)
ASAN_OPTIONS=detect_leaks=0 "$REPO/tests/limit.sh" 300 "$OUT/ble-test" "$@"
