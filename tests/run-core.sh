#!/bin/bash
#
# A synth core (src/cores/README.md) in place of the DX7's: builds the QEMU kernel
# with it, starts it with a performance that is its own (every default) and runs what
# every core must do (tests/lua/core.lua), then notes over MIDI, a program change, a
# save and a full reset; then what is the core's own (tests/core-NAME.sh, if there is
# one). Then the kernel is built again as it was.
#
# Usage: SYNTH_CORE=NAME tests/run-core.sh   (default: square)
#
. "$(dirname "$0")/lib.sh"
CORE=${SYNTH_CORE:-square}
WAS=$(cat "$REPO/src/.synth-core" 2>/dev/null || echo dexed)
build() { SYNTH_CORE=$1 "$REPO/qemu/build.sh" > "$OUT/core-build.log" 2>&1; }
trap 'build "$WAS" || echo "core: the $WAS kernel was not built again (qemu/build.sh)"' EXIT

build "$CORE" || { echo "core: $CORE does not build:"; grep -m 10 "error" "$OUT/core-build.log"; exit 1; }
STATUS=0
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
lua print("CORE", require("synthcore").Name, require("performance").name(1), require("fault").problem_count)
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
quit 0
EOF
"$TESTS/run-qemu.sh" -t 170 "$OUT/core.cmd" > "$OUT/core-run.log" 2>&1 || { STATUS=1; tail -5 "$OUT/core-run.log"; }
LOG=$OUT/core.log
grep -a "test core: FAILED\|test remote: FAILED" "$LOG"
check "$CORE: it starts" "$LOG" "CORE	$CORE	Default"
if [ "$CORE" != dexed ]; then
	n=$(grep -ciE "synth_dexed|cores/dexed|Dx7Note|FmCore|FmOpKernel" "$REPO/src/kernel8.map")
	[ "$n" = 0 ] && echo "core: $CORE: nothing of Synth_Dexed in the kernel: as expected" ||
		{ echo "core: $CORE: nothing of Synth_Dexed in the kernel: FAILED ($n lines of kernel8.map)"; STATUS=1; }
	grep -a "is not a TG setting" "$LOG" && { echo "core: $CORE: the default CCs: FAILED"; STATUS=1; }
fi
check "$CORE: what every core must do" "$LOG" "test core: PASS"
check "$CORE: asked over MIDI" "$LOG" "test remote: PASS"
check "$CORE: MIDI notes and programs" "$LOG" "COREPLAYS	1	true	true"
check "$CORE: a performance saved" "$LOG" "CORESAVE	true"
check "$CORE: and loaded" "$LOG" "CORELOAD	true"
check "$CORE: synth.dump" "$LOG" "COREDUMP	true"
check "$CORE: after a full reset" "$LOG" "CORERESET	1"
# (asked by programs on this computer, the patch editor's live page among them)
"$TESTS/run-remote.sh" || STATUS=1
# shellcheck disable=SC1090
[ -f "$TESTS/core-$CORE.sh" ] && . "$TESTS/core-$CORE.sh"
card
exit $STATUS
