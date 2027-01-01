#!/bin/bash
# Suite: none
#
# A synth core (src/cores/README.md) in place of the DX7's, or several in one kernel: builds the QEMU kernel
# with it, starts it with a performance that is its own (every default) and runs what
# every core must do (tests/lua/CORE.lua), then notes over MIDI, a program change, a
# save and a full reset; then what is the core's own (tests/core-NAME.sh, if there is
# one). With several, the first has all that; then tests/lua/synths.lua has them together, a synth
# for each TG. Then the kernel is built again as it was.
#
# Usage: SYNTH_CORE=NAME tests/run-core.sh   (default: square)
#        SYNTH_CORE="dexed pad sid" tests/run-core.sh
#        SYNTH_CORE=NAME tests/run-core.sh --host [--san]
#   On this computer, in the host kernel (tests/hostkernel), in seconds: all but the DX7's code looked for in the
#   kernel and what is asked over USB (run-remote.sh). --san: with the address and undefined-behaviour sanitizers.
#
HERE=$(cd "$(dirname "$0")" && pwd)
H=$HERE/hostkernel/out HOST=
if [ "$1" = --host ]; then
	HOST=1 KIND=plain
	[ "$2" = --san ] && { KIND=san; export HOSTCHECK=san; }
	export QOUT=$H/core RUNNER=$HERE/hostkernel/run.sh
	mkdir -p "$QOUT"
fi
. "$HERE/lib.sh"
ALL=${SYNTH_CORE:-square}
CORE=${ALL%% *}			# (the first: the DX7's, if it is among them)
case " $ALL " in *" dexed "*) CORE=dexed ;; esac
WAS=$(sed -n '1s|^// ||p' "$REPO/src/cores/cores.h" 2>/dev/null)
WAS=${WAS:-dexed}
# One at a time in a clone: a second built its kernel under the first, and took its card. (The host's lock is
# run-all.sh --host's too, which has the same kernel, and makes its own again)
LOCK=$QOUT/core.lock
[ -z "$HOST" ] || LOCK=$H/runs.lock
exec 8> "$LOCK"
flock -n 8 || { echo "run-core.sh: another test has this clone's kernel (its lock: $LOCK): wait for it" >&2; exit 1; }
if [ -n "$HOST" ]; then
	OBJECTS=$H/$KIND
	build() { SYNTH_CORE=$1 make -s -C "$REPO/src" -f ../tests/hostkernel/Makefile -j"${JOBS:-$(nproc)}" $([ $KIND = san ] && echo SAN=1) > "$OUT/core-build.log" 2>&1; }
else
	OBJECTS=$REPO/src
	build() { SYNTH_CORE=$1 "$REPO/qemu/build.sh" > "$OUT/core-build.log" 2>&1; }
	trap 'echo "core: src/kernel8.img is made with $WAS again: some minutes, and nothing else in this clone until then"; build "$WAS" && echo "core: src/kernel8.img has $WAS again" || echo "core: src/kernel8.img is NOT $WAS again: SYNTH_CORE=\"$WAS\" qemu/build.sh"' EXIT
fi

build "$ALL" || { echo "core: $ALL does not build:"; grep -m 10 "error" "$OUT/core-build.log"; exit 1; }
STATUS=0
if [ "$CORE" != "$ALL" ] && [ -z "$HOST" ]; then
	(. "$REPO/tools/toolchain.sh" && use_toolchain aarch64-none-elf && "$REPO/tools/corecode.sh" clash "$REPO/src/cores" aarch64-none-elf-nm) &&
		echo "core: $ALL: no two define the same: as expected" || STATUS=1
fi
card
TWO="voice = 2"			# (the DX7's settings are beside the host's, another core's in its own table)
[ "$CORE" = dexed ] || TWO="core = { $CORE = { voice = 2 } }"
echo "return { tg = { { channel = 1 }, { channel = 2, $TWO } } }" > "$OUT/core-performance.lua"
mcopy -o -i "$OUT/sd.img" "$OUT/core-performance.lua" ::/performance.lua
if [ "$CORE" != dexed ]; then	# (the card's settings are every default of the DX7's, its CCs too)
	{ cat "$OUT/minidexed.lua"; echo 'midi.cc[71], midi.cc[74] = nil, nil'; } > "$OUT/core-minidexed.lua"
	mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
fi
cat > "$OUT/core.cmd" <<'EOF'
wait until 9000 require("main").settled
lua print("CORE", require("cores").first.Name, require("performance").name(1), require("fault").problem_count)
test core
test remote
trace midi on
midi c0 01
midi 90 45 64
wait 200
lua local s = require "synth" print("COREPLAYS", s.voice_count(1), require("native").md_tg_peak(1) > 0, s.voice_name(1):gsub(" *$", "") == s.bank_voice_name(1, 2):gsub(" *$", ""))
midi 80 45 00
lua local s = require "synth" s.voice_random(1) _G.H = s.voice_hash(1) require("performance").save_as(false, function(ok, why) print("CORESAVE", ok, why) end)
wait 1500
lua local s = require "synth" s.load_bank_voice(1, 1, 1) local h = _G.H require("performance").reload(function() print("CORELOAD", s.voice_hash(1) == h) end)
wait 1500
lua print("COREDUMP", #require("synth").dump() > 4)
reset
wait 300
midi 90 45 64
wait 200
lua print("CORERESET", (require("synth").voice_count(1)))
lua local s, own = require "synth", require("cores").first.OwnBank print("COREOWN", not own or s.bank_voice_name(own, 1) == "Kept one" and s.set(1, "bank", own) == true)
quit 0
EOF
"$TESTS/run-qemu.sh" -t 170 "$OUT/core.cmd" > "$OUT/core-run.log" 2>&1 || { STATUS=1; tail -5 "$OUT/core-run.log"; }
LOG=$OUT/core.log
grep -a "test core: FAILED\|test remote: FAILED" "$LOG"
check "$CORE: it starts" "$LOG" "CORE	$CORE	Default"
if [ "$CORE" != dexed ] && [ "$CORE" = "$ALL" ]; then
	if [ -z "$HOST" ]; then
		# (Dx7Note is Synth_Dexed's; CDX7Notes ours, src/audio/dx7notes.h, which the pad has)
		n=$(grep -iE "synth_dexed|cores/dexed|Dx7Note|FmCore|FmOpKernel" "$REPO/src/kernel8.map" | grep -vc CDX7Notes)
		[ "$n" = 0 ] && echo "core: $CORE: nothing of Synth_Dexed in the kernel: as expected" ||
			{ echo "core: $CORE: nothing of Synth_Dexed in the kernel: FAILED ($n lines of kernel8.map)"; STATUS=1; }
	fi
	grep -a "is not a TG setting" "$LOG" && { echo "core: $CORE: the default CCs: FAILED"; STATUS=1; }
fi
check "$CORE: what every core must do" "$LOG" "test core: PASS"
check "$CORE: asked over MIDI" "$LOG" "test remote: PASS"
check "$CORE: MIDI notes and programs" "$LOG" "COREPLAYS	1	true	true"
check "$CORE: a performance saved" "$LOG" "CORESAVE	true"
check "$CORE: and loaded" "$LOG" "CORELOAD	true"
check "$CORE: synth.dump" "$LOG" "COREDUMP	true"
check "$CORE: after a full reset" "$LOG" "CORERESET	1"
check "$CORE: the user's own voices after it" "$LOG" "COREOWN	true"
if [ "$CORE" != "$ALL" ]; then	# (its own, without a card of the DX7's CCs)
	card
	[ "$CORE" = dexed ] || mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
	for OTHER in $ALL; do [ "$OTHER" = "$CORE" ] || break; done
	# With next to no memory left: a synth that the TG has not had is refused (a new that fails is a restart),
	# and all is as it was. (The native is asked: Lua stops 64 MB sooner by itself)
	cat > "$OUT/core-full.cmd" <<EOF
wait until 9000 require("main").settled
lua N, S = require("native"), require("synth") W, C = S.voice_hash(2), require("cores").by["$OTHER"].number
lua N.test.md_test_use_memory(2048) R = N.md_tg_core_set(2, C)
wait 500
lua S.note_on(2, 60, 100)
wait 200
lua print("COREREFUSED", R)
lua print("COREASBEFORE", require("cores").of(2).Name, S.voice_hash(2) == W, (S.voice_count(2)))
quit 0
EOF
	"$TESTS/run-qemu.sh" -t 60 "$OUT/core-full.cmd" > "$OUT/core-run.log" 2>&1 || { STATUS=1; tail -5 "$OUT/core-run.log"; }
	check "$ALL: no memory for another synth: refused" "$OUT/core-full.log" "COREREFUSED	0"
	check "$ALL: and the TG plays on as it did" "$OUT/core-full.log" "COREASBEFORE	$CORE	true	1"
	cat > "$OUT/synths.cmd" <<EOF
wait until 9000 require("main").settled
test synths
synths 2 $OTHER
lua print("PLAYED", require("synth").synth(2))
reset
wait 300
wait until 9000 require("main").settled
lua S, N = require "synth", require "native" print("FIRST", S.synth(2)) S.note_on(2, 60, 100)
wait 200
lua print("SOUNDS", (S.voice_count(2)), N.md_tg_peak(2) > 0, #S.dump() > 4)
synths 2 $OTHER
wait 3000
lua S.note_on(2, 60, 100)
wait 300
lua print("AGAIN", S.synth(2), (S.voice_count(2)))
quit 0
EOF
	"$TESTS/run-qemu.sh" -t 170 "$OUT/synths.cmd" > "$OUT/synths-run.log" 2>&1 || { STATUS=1; tail -5 "$OUT/synths-run.log"; }
	grep -a "test synths: FAILED" "$OUT/synths.log"
	check "$ALL: a synth for each TG" "$OUT/synths.log" "test synths: PASS"
	check "$ALL: another synth" "$OUT/synths.log" "PLAYED	$OTHER"
	check "$ALL: after a full reset the first" "$OUT/synths.log" "FIRST	$CORE"
	check "$ALL: which plays" "$OUT/synths.log" "SOUNDS	1	true	true"
	check "$ALL: and the other again" "$OUT/synths.log" "AGAIN	$OTHER	1"
	. "$TESTS/core-showcase.sh"
	card
	exit $STATUS
fi
# (asked by programs on this computer, the patch editor's live page among them)
[ -n "$HOST" ] || "$TESTS/run-remote.sh" || STATUS=1
# shellcheck disable=SC1090
[ -f "$TESTS/core-$CORE.sh" ] && . "$TESTS/core-$CORE.sh"
card
exit $STATUS
