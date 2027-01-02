#!/bin/bash
#
# Start-up test: for several start-up performances (performance.lua), the
# state after the start ("synth dump", tests/cmd/boot-dump.cmd: every TG
# parameter, the note limits, a hash of each TG's voice, the globals and the
# engine's own state) is compared with the expected one
# (tests/expected/boot-*.gz, frozen from the C++ start-up; see
# tests/lib.sh).
#
#   default   tests/data/performance.lua (the start-up performance the tests know)
#   varied    each TG on its own bank (some not loaded) and program, one
#             with voice data, note limits, mono, other channels
#   nochannel no TG has a MIDI channel: not applied, TG 1 goes to omni
#
# Then the release's start-up performance (src/config/performance.lua)
# must start with nothing logged that the default case does not log. The
# varied case's card also has FTP uploads cut short, to be put right.
#
# Then a broken SD:/lua/startup.lua (one that does not compile, one that
# fails as it runs), without the HDMI screen: each is a problem (the menu's
# Problems), the boot goes on, and the screen's UI is not loaded
# (tests/cmd/noscreen.cmd).
#
# And a sound device, and Wi-Fi, that do not start: problems, and it goes on.
#
# Usage: tests/run-boot.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
. "$(dirname "$0")/lib.sh"

# Writes the performance.lua of case $1 to $2 (the cases were written as
# ini files: converted by tools/ini2lua.py)
make_perf() {
	case $1 in
	default) cp "$REPO/tests/data/performance.lua" "$2" ;;
	varied|nochannel) python3 - "$1" "$2.ini" <<'EOF'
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
	python3 "$REPO/tools/ini2lua.py" performance "$2.ini" -o "$2"
	;;
	esac
}

# FTP uploads a power cut stopped (main.lua's uploads step): the one whose
# new file had not taken its place is put back, a part of one is removed; a
# user's own .old and .part are left alone
put_uploads() {
	local f
	for f in cut.txt.md-old whole.txt whole.txt.md-tmp off.lua.old mine.txt mine.txt.part; do
		echo "$f" > "$OUT/upload"
		mcopy -o -i "$OUT/sd.img" "$OUT/upload" "::/$f"
	done
}
check_uploads() {
	local f got=""
	for f in cut.txt cut.txt.md-old whole.txt whole.txt.md-tmp off.lua off.lua.old mine.txt.part; do
		got+="$f=$(mtype -i "$OUT/sd.img" "::/$f" 2>/dev/null) "
	done
	[ "$got" = "cut.txt=cut.txt.md-old cut.txt.md-old= whole.txt=whole.txt whole.txt.md-tmp= off.lua= off.lua.old=off.lua.old mine.txt.part=mine.txt.part " ] &&
		echo "boot: cut uploads as expected" && return
	echo "boot: cut uploads: $got"
	return 1
}

STATUS=0
for perf in default varied nochannel; do
	make_perf $perf "$OUT/boot-$perf.lua"
	card
	mcopy -o -i "$OUT/sd.img" "$OUT/boot-$perf.lua" ::/performance.lua
	[ $perf = varied ] && put_uploads
	"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/boot-dump.cmd" >/dev/null || STATUS=1
	[ $perf = varied ] && { check_uploads || STATUS=1; }
	sed -n 's/^.*lua: dump //p' "$OUT/boot-dump.log" | tr -d '\r' > "$OUT/boot-$perf.dump"
	expect "boot-$perf" "$OUT/boot-$perf.dump" "boot $perf: state" || STATUS=1
	cp "$OUT/boot-dump.log" "$OUT/boot-$perf.log"
done

# The release's start-up performance (src/config/performance.lua, 16 TGs)
# on the test card's 8: it must log nothing the tests' own does not (no
# warning, no voice, wave, route or effect left out, no fault)
card
mcopy -o -i "$OUT/sd.img" "$REPO/src/config/performance.lua" ::/performance.lua
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/boot-dump.cmd" >/dev/null || STATUS=1
cp "$OUT/boot-dump.log" "$OUT/boot-release.log"
lines() { tr -d '\r' < "$1" | sed 's/^[0-9:.]* //' | grep -v ' dump ' | grep -v -e '^dwhci: ' -e 'random: the numbers of this start: ' \
	-e 'MB for large blocks' -e 'lua: Lua may use ' | sort -u; }		# (the free memory: a megabyte more or less, by the performance's size)
NEW=$(comm -13 <(lines "$OUT/boot-default.log") <(lines "$OUT/boot-release.log"))
if [ -n "$NEW" ] || ! grep -q 'lua: dump' "$OUT/boot-release.log"; then
	echo "boot release: FAILED: the release's performance logs what the tests' does not:"
	echo "$NEW" | head -20
	STATUS=1
else
	echo "boot release: passed"
fi

for startup in 'local x = = 1' 'error("on purpose")'; do
	card screen.enabled=false
	echo "$startup" > "$OUT/boot-startup.lua"
	mcopy -o -i "$OUT/sd.img" "$OUT/boot-startup.lua" ::/lua/startup.lua
	LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/noscreen.cmd" >/dev/null || STATUS=1
	ok=1
	for p in 'lua: problem:.startup\.lua.*startup\.lua:1: ' 'lua: noscreen: modules.0' 'lua: noscreen: keys' 'Lua main started'; do
		grep -aq -- "$p" "$OUT/noscreen.log" || { echo "boot startup ($startup): no '$p'"; ok=0; }
	done
	n=$(grep -ac 'lua: fault: ' "$OUT/noscreen.log")
	[ "$n" = 1 ] || { echo "boot startup ($startup): $n faults, not 1"; ok=0; }
	[ $ok = 1 ] && echo "boot startup ($startup): as expected" || STATUS=1
done
# A sound device that does not start (no DAC answers at the address given): a
# problem, and the rest goes on
card
printf '%s\n' "wait until 20000 require('main').settled" \
	"lua for _, p in ipairs(require('fault').problems) do print('problem: ' .. p.where .. ': ' .. p.text) end" \
	quit > "$OUT/boot-nosound.cmd"
with_settings boot-nosound "$OUT/boot-nosound.cmd" -t 60 <<< 'sound = { device = "i2s", dac_i2c_address = 0x4c }' || STATUS=1
check "no sound device: a problem" "$OUT/boot-nosound.log" 'lua: problem: sound: i2s .sound\.device. did not start: no sound'
# Wi-Fi that does not start (QEMU has none): a problem too, not a halt. (Its
# driver takes the card's controller in this build: the card is gone after)
card
printf '%s\n' "wait until 60000 (function() for _, p in ipairs(require('fault').problems) do if p.where == 'net' then return true end end end)()" \
	"wait 500" "lua for _, p in ipairs(require('fault').problems) do print('problem: ' .. p.where .. ': ' .. p.text) end" \
	"quit 0" > "$OUT/boot-nowifi.cmd"
# (in QEMU the Wi-Fi's driver takes the controller that the card is on, which a Pi with Wi-Fi has another for: what reads
# the card after it fails, and says so)
LUA_ERRORS_OK=1 with_settings boot-nowifi "$OUT/boot-nowifi.cmd" -t 90 <<< 'network = { enabled = true, type = "wlan" }' || STATUS=1
check "no Wi-Fi: a problem, no halt" "$OUT/boot-nowifi.log" 'lua: problem: net: Wi-Fi did not start'

card	# back to the default settings
exit $STATUS
