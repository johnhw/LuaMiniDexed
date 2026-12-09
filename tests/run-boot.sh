#!/bin/bash
#
# Phase H3 equivalence test of the start-up: with LuaSynth=1, C++ loads
# neither the voice banks nor the start-up performance, and main.lua does
# (synth.lua, performance.lua). For several start-up performances
# (performance.ini), the state after a C++ start and after a LuaSynth start
# must be the same: every TG parameter, the note limits, a hash of each
# TG's voice and the globals ("synth dump", tests/cmd/boot-dump.cmd).
#
#   default   src/performance.ini
#   varied    each TG on its own bank (some not loaded) and program, one
#             with voice data, note limits, mono, other channels
#   nochannel no TG has a MIDI channel: not applied, TG 1 goes to omni
#
# Usage: tests/run-boot.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
export MTOOLS_SKIP_CHECK=1

# Writes the performance.ini of case $1 to $2
make_perf() {
	case $1 in
	default) cp "$REPO/src/performance.ini" "$2" ;;
	varied|nochannel) python3 - "$1" "$2" <<'EOF'
import random, sys
case, path = sys.argv[1], sys.argv[2]
rng = random.Random(3)
banks = [0, 1, 2, 5, 9, 15, 16383, 20]	# 9 and 15 are not loaded
programs = [1, 32, 5, 17, 1, 3, 2, 12]
lines = []
for t in range(8):
    n = t + 1
    ch = 0 if case == "nochannel" else [1, 2, 3, 16, 17, 4, 5, 6][t]
    voice = ""
    if t == 3:	# voice data: 156 bytes in hex, the name at 145
        data = [rng.randrange(100) for _ in range(145)] + [ord(c) for c in "DATA VOICE"] + [63]
        voice = " ".join("%02X" % b for b in data)
    lines += [f"BankNumber{n}={banks[t]}", f"VoiceNumber{n}={programs[t]}",
              f"MIDIChannel{n}={ch}", f"Volume{n}={60 + 7 * t}", f"Pan{n}={16 * t}",
              f"Detune{n}={-40 + 11 * t}", f"Cutoff{n}={99 - 5 * t}", f"Resonance{n}={3 * t}",
              f"NoteLimitLow{n}={t * 5}", f"NoteLimitHigh{n}={127 - t}", f"NoteShift{n}={t - 4}",
              f"ReverbSend{n}={10 * t}", f"PitchBendRange{n}={t}", f"PitchBendStep{n}={t % 3}",
              f"PortamentoMode{n}={t % 2}", f"PortamentoGlissando{n}={(t // 2) % 2}",
              f"PortamentoTime{n}={9 * t}", f"VoiceData{n}={voice}", f"MonoMode{n}={1 if t == 5 else 0}",
              f"ModulationWheelRange{n}={50 + t}", f"ModulationWheelTarget{n}={t % 8}",
              f"FootControlRange{n}={40 + t}", f"FootControlTarget{n}={(t + 1) % 8}",
              f"BreathControlRange{n}={30 + t}", f"BreathControlTarget{n}={(t + 2) % 8}",
              f"AftertouchRange{n}={20 + t}", f"AftertouchTarget{n}={(t + 3) % 8}"]
lines += ["CompressorEnable=0", "ReverbEnable=1", "ReverbSize=40", "ReverbHighDamp=20",
          "ReverbLowDamp=30", "ReverbLowPass=60", "ReverbDiffusion=10", "ReverbLevel=77"]
open(path, "w").write("\r\n".join(lines) + "\r\n")
EOF
	;;
	esac
}

STATUS=0
for perf in default varied nochannel; do
	make_perf $perf "$OUT/boot-$perf.ini"
	for start in cpp lua; do
		if [ $start == lua ]; then set -- LuaSynth=1; else set --; fi
		"$REPO/qemu/make-sd.sh" "$@" >/dev/null
		mcopy -o -i "$OUT/sd.img" "$OUT/boot-$perf.ini" ::/performance.ini
		"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/boot-dump.cmd" >/dev/null || STATUS=1
		sed -n 's/^.*lua: dump //p' "$OUT/boot-dump.log" | tr -d '\r' > "$OUT/boot-$perf-$start.dump"
	done
	if [ ! -s "$OUT/boot-$perf-cpp.dump" ]; then
		echo "$perf: no state dumped" >&2
		STATUS=1
	elif diff "$OUT/boot-$perf-cpp.dump" "$OUT/boot-$perf-lua.dump" >&2; then
		echo "$perf: the state after a LuaSynth start matches C++'s ($(wc -l < "$OUT/boot-$perf-lua.dump") lines," \
		     "$(sed -n 's/.* voice //p' "$OUT/boot-$perf-lua.dump" | sort -u | wc -l) different voices)"
	else
		echo "$perf: the state after a LuaSynth start DIFFERS" >&2
		STATUS=1
	fi
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
