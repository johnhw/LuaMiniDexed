#!/bin/bash
#
# The engine, the recorder and the USB output's queue with a thread for each core, under ThreadSanitizer
# (races-test.cpp says what each does, model.cpp what is told of the kernel's barriers). Needs g++ 11 or later, Synth_Dexed.
#
# Usage: tests/host/races/races-test.sh [SECONDS [SEED]]	(4 s, of a seed of its own)
#
. "$(dirname "$0")/../lib.sh"
need_cores dexed square pad retro sampler analog epiano piano grain drums
need_upstream sampler
need_circle
python3 "$SRC/cores/sampler/builtin.py" "$OUT/builtin.sf2"

SHIM=$REPO/patch_editor/wasm/shim
FLAGS=(-O1 -g -std=c++17 -w -D__circle__ -DRASPPI=4 -fsanitize=thread --param tsan-distinguish-volatile=1 -include "$HERE/inc/model.h"
	-I"$HERE/inc" -I"$REPO/tests/host/sampler/inc" -I"$SHIM" -include "$SHIM/config_wasm.h" -I"$DEXED" -I"$SRC/audio/dsp/compat"
	-I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC" -DBUILTIN_FONT="\"$OUT/builtin.sf2\"" -fno-access-control)
# (Circle's own headers for the USB driver, behind the ones here; of the rest of its USB nothing is there, or called)
"$PATCHES" copy circle "$OUT/circle-copy" include
PIDS=()
N=0
for f in "$HERE/races-test.cpp" "${Engine[@]}" "$SRC/core/secondoutput.cpp" "$SRC"/cores/{dexed,square,pad,retro,sampler,analog,epiano,piano,grain,drums}/tonegenerator.cpp "$SRC/cores/grain/clip.cpp" "$SRC/cores/epiano/engine/epiano.c" \
	 "$SRC/cores/pad/wave.cpp" "$SRC/cores/retro/chiposc.cpp" "$SRC"/cores/sampler/{font.cpp,builtin.S} "$SRC/support/arena.cpp" "$DEXED"/*.cpp \
	 "$SRC"/audio/{recorder,venue_eq,click,eventlog,usbsound,usbaudioformat}.cpp; do
	N=$((N + 1))
	MORE=()
	case $f in
	*/races-test.cpp|*/usbsound.cpp|*/secondoutput.cpp) MORE=(-fpermissive -DAARCH=64 -I"$SRC/lua_support" -idirafter "$OUT/circle-copy/include") ;;
	*.S) MORE=(-fno-sanitize=thread) ;;
	esac
	g++ "${MORE[@]}" "${FLAGS[@]}" -c -o "$OUT/$N.o" "$f" & PIDS+=($!)
	[ $((N % 6)) = 0 ] && wait "${PIDS[@]: -6}"
done
for p in "${PIDS[@]}"; do wait "$p" || { wait; exit 1; }; done
g++ -O1 -g -std=c++17 -Wall -I"$HERE/inc" -c -o "$OUT/model.o" "$HERE/model.cpp"
g++ -fsanitize=thread -Wl,--unresolved-symbols=ignore-all -o "$OUT/races-test" "$OUT"/*.o
[ -n "$KEEP" ] && cp "$OUT/races-test" "$KEEP"

# (its map of the memory needs the addresses where they are without chance: setarch -R)
setarch -R true 2>/dev/null || skip "setarch -R is not allowed here, and ThreadSanitizer may not start without it"
SEED=${2:-$RANDOM}
echo "seed $SEED"
TSAN_OPTIONS="halt_on_error=0 report_thread_leaks=0 exitcode=66 suppressions=$HERE/known.txt" timeout -k 5 $((${1:-4} + 120)) setarch -R "$OUT/races-test" "${1:-4}" "$SEED"
