#!/bin/bash
#
# MIDI both ways, with a program at the other end: tools/lua-sysex.py on this
# computer and MiniDexed in QEMU, over USB MIDI (tests/usbmididev.py is the
# device, and hands on what comes and goes). What the synth has, a bank's
# voices, values asked for, set and watched by name (src/lua/remote.lua; what is
# in the answers is the in-kernel test remote's to check), the performance got
# and sent back, and a script loaded and unloaded.
#
# With another core's kernel (tests/run-core.sh runs it) the same, but for what is the DX7's.
#
# Usage: tests/run-remote.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"

STATUS=0
CORE=$(sed -n '1s|^// ||p' "$REPO/src/cores/cores.h")
CORE=${CORE%% *}
card
if [ "$CORE" != dexed ]; then		# (its first voice on TG1, and nothing of the DX7's)
	echo 'return { tg = { { channel = 1 }, { channel = 2 } } }' > "$OUT/remote-performance.lua"
	mcopy -o -i "$OUT/sd.img" "$OUT/remote-performance.lua" ::/performance.lua
	{ cat "$OUT/minidexed.lua"; echo 'midi.cc[71], midi.cc[74] = nil, nil'; } > "$OUT/remote-minidexed.lua"
	mcopy -o -i "$OUT/sd.img" "$OUT/remote-minidexed.lua" ::/minidexed.lua
fi
TO=$((20000 + 2 * ($$ % 20000))) BACK=$((TO + 1))	# (its own: two clones may be tested at once)
SOCK=$(mktemp -u "${TMPDIR:-/tmp}/remote.XXXXXX")
RUN= DEV=
trap 'kill $RUN $DEV 2>/dev/null; rm -f "$SOCK"' EXIT
cat > "$OUT/remote-sysex.cmd" <<'END'
wait until 140000 _G.REMOTE_DONE
wait 500
lua print("REMOTE", require("synth").get(1, "pan"), require("scripts").is_loaded("remote_done"))
quit 0
END
python3 -u "$TESTS/usbmididev.py" "$SOCK" bridge "$TO" > "$OUT/remote.dev" 2>&1 &
DEV=$!
for _ in $(seq 50); do [ -S "$SOCK" ] && break; sleep 0.1; done
RUN_OPTS="-k $SOCK" "$TESTS/run-qemu.sh" -t 170 "$OUT/remote-sysex.cmd" > "$OUT/remote-run.log" 2>&1 &
RUN=$!

# pi NAME ARG...: a command of the tool's, its output in $OUT/remote-NAME.txt
PORT=udp:127.0.0.1:$TO:$BACK
pi() {
	local name=$1
	shift
	timeout 60 python3 "$REPO/tools/lua-sysex.py" "$@" --port "$PORT" > "$OUT/remote-$name.txt" 2>&1
}
for _ in $(seq 40); do			# (until it is plugged in)
	pi first value tg1.pan && break
	sleep 0.5
done
check "a value" "$OUT/remote-first.txt" "^tg1.pan = [0-9]+"
pi list list
[ "$CORE" = dexed ] && check "what there is: a voice's" "$OUT/remote-list.txt" "^  tg1.op1-6.level +Output Level +0 to 99$"
[ "$CORE" = dexed ] || check "what there is: a voice's" "$OUT/remote-list.txt" "^  tg1.voice."
check "what there is: an effect's" "$OUT/remote-list.txt" "^  reverb.type +Type +plate, dattorro$"
pi bank bank 1
check "a bank" "$OUT/remote-bank.txt" "^ *2  "
check "the banks" "$OUT/remote-bank.txt" "^Banks: \*1 "
timeout 60 python3 "$REPO/tools/lua-sysex.py" watch tg1. reverb.size --seconds 5 --port "$PORT" > "$OUT/remote-watch.txt" 2>&1 &
WATCH=$!
sleep 3
kill -0 $WATCH 2>/dev/null || { echo "remote: the watch ended: FAILED"; STATUS=1; }
wait $WATCH
check "watched: the values" "$OUT/remote-watch.txt" "^reverb.size = [0-9.]+"
LFO=
if [ "$CORE" = dexed ]; then
	check "watched: every operator's" "$OUT/remote-watch.txt" "^tg1.op6.on = true"
	check "watched: how they show" "$OUT/remote-watch.txt" "^tg1.op1.coarse = [0-9]+  \([0-9.]+\)$"
	LFO="tg1.voice.lfo.wave sine"
fi
# shellcheck disable=SC2086
pi set set tg1.pan 21 $LFO reverb.size 0.25 tg1.mono true
[ -z "$LFO" ] || check "set" "$OUT/remote-set.txt" "^tg1.voice.lfo.wave = sine  \(Sine\)$"
check "each of them" "$OUT/remote-set.txt" "^tg1.mono = true  \(Mono\)$"
pi bad set tg1.pan left && { echo "remote: a value that is none: FAILED (taken)"; STATUS=1; }
check "a value that is none" "$OUT/remote-bad.txt" "^tg1.pan: pan: left is not a value of it$"
pi get get -o "$OUT/remote-perf.json"
check "the performance, with it" "$OUT/remote-perf.json" '"pan": 21'
if command -v node > /dev/null; then	# (the live page's side: patch_editor/site/js/remote.js)
	timeout 90 node "$REPO/patch_editor/tests/live-pi.mjs" "$TO" "$BACK" > "$OUT/remote-live.txt" 2>&1
	check "the patch editor's live page" "$OUT/remote-live.txt" "^live: PASS"
else
	echo "remote: the patch editor's live page: not checked (no node)"
fi
sed -i 's/"pan": 21/"pan": 22/' "$OUT/remote-perf.json"
pi perf perf "$OUT/remote-perf.json"
echo '_G.REMOTE_DONE = true' > "$OUT/remote_done.lua"
sleep 1
pi load load "$OUT/remote_done.lua"
wait $RUN || { STATUS=1; tail -5 "$OUT/remote-run.log"; }
check "the performance sent back, a script loaded" "$OUT/remote-sysex.log" "REMOTE	22	true"
card
exit $STATUS
