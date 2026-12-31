#!/bin/bash
#
# Plays a performance on this computer, into a WAV file: to design a sound, or to hear what a change does, with no Pi.
# It is the whole of MiniDexed that plays, in the simulated Pi (tests/hostkernel): every synth core, the effects, routes,
# tuning and scripts, from a new card with the example scripts, voices and performances on it.
#
# Usage: tools/render/render.sh PERFORMANCE.lua SCORE OUT.wav [KEY=VALUE...]
#   PERFORMANCE  a performance file (src/config/performance.lua, ...)
#   SCORE        what to play: a MIDI file, or a Lua file (play.lua says how one is written)
#   KEY=VALUE    settings=FILE   a minidexed.lua (its effects, master volume, tuning ...); else as they come
#                volume=100      the master volume, 0 to 127 (else the settings', which is a quiet 27 as it comes)
#                tgs=16, notes=32, engine=msfa, oversampling=2   over the settings (which are for 32 TGs of 32 notes)
#                solo=2,3        only these TGs play
#                tail=4          seconds after the last event
#                format=16       16 bits (else 32-bit float, as the recorder has it)
#                files=DIR       what is in DIR goes on the card too, over what is there: sysex/voice/..., lua/scripts/...
#                quiet=1         says nothing but what is wrong
#   SYNTH_CORE   (environment) the synth cores, as a build takes them: SYNTH_CORE="dexed pad"
#
# Needs what the simulated Pi does (tests/hostkernel/README.md): g++, dosfstools, mtools, the submodules. The first
# time it is built, half a minute. 16 TGs that all play take a third of the time that one hears them for, and 5 s to make the card.
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
HOST=$REPO/tests/hostkernel
[ $# -ge 3 ] || { sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 2; }
PERF=$1 SCORE=$2 OUT=$3
shift 3
declare -A Key=([tail]=4 [format]=float)
for a in "$@"; do
	[[ $a =~ ^(settings|volume|tgs|notes|engine|oversampling|solo|tail|format|files|quiet)=(.+)$ ]] || { echo "render: $a: no such KEY=VALUE" >&2; exit 2; }
	Key[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
done
for f in "$PERF" "$SCORE" ${Key[settings]:+"${Key[settings]}"} ${Key[files]:+"${Key[files]}"}; do
	[ -e "$f" ] || { echo "render: $f: not there" >&2; exit 2; }
done
[ "${Key[format]}" = 16 ] || [ "${Key[format]}" = float ] || { echo "render: format=16 or float" >&2; exit 2; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
export MTOOLS_SKIP_CHECK=1
make -s -C "$REPO/src" -f ../tests/hostkernel/Makefile -j"${JOBS:-$(nproc)}" > "$WORK/log" 2>&1 || { tail -20 "$WORK/log" >&2; exit 1; }

CARD=$WORK/card
"$REPO/tools/stage-card.sh" -p settings,boards,library,performances "$REPO" "$CARD" > "$WORK/log" 2>&1 || { tail -20 "$WORK/log" >&2; exit 1; }
[ -z "${Key[files]}" ] || cp -r "${Key[files]}/." "$CARD/"
rm -f "$CARD/minidexed.last-good.lua"
# (as a Pi 4 plays, unless the settings say; what is asked for here goes last, and so counts)
{
	echo "engine.tone_generators = 32"; echo "engine.polyphony = 32"
	echo
	cat "${Key[settings]:-$REPO/src/config/minidexed.lua}"
	echo
	[ -z "${Key[tgs]}" ] || echo "engine.tone_generators = ${Key[tgs]}"
	[ -z "${Key[notes]}" ] || echo "engine.polyphony = ${Key[notes]}"
	[ -z "${Key[engine]}" ] || echo "engine.type = \"${Key[engine]}\""
	[ -z "${Key[oversampling]}" ] || echo "engine.oversampling = ${Key[oversampling]}"
	[ -z "${Key[volume]}" ] || echo "sound.master_volume, sound.start_limit = ${Key[volume]}, 127"
	echo "engine.cpu_guard, screen.enabled = false, false"
	# (written as it plays: of any length, and the memory is left to the synths' waves and fonts)
	echo "record.mode, record.save, record.seconds = \"once\", \"background\", 30"
	echo "record.naming, record.path, record.target, record.source = \"custom\", \"render\", \"SD:\", \"mix\""
	echo "record.format, record.midi, record.patch = \"${Key[format]}\", \"off\", false"
} > "$CARD/minidexed.lua"
mkdir -p "$CARD/render"
cp "$PERF" "$CARD/performance.lua"
cp "$HERE/play.lua" "$CARD/render/play.lua"
Score=score.lua
[[ $SCORE =~ \.[mM][iI][dD][iI]?$ ]] && Score=score.mid
cp "$SCORE" "$CARD/render/$Score"
MT=$("$REPO/tools/make-image.sh" -c 32 "$WORK/sd.img" 4G)
mcopy -s -i "$MT" "$CARD"/* ::/ > "$WORK/log" 2>&1 || { tail "$WORK/log" >&2; exit 1; }

printf 'lua dofile "SD:/render/play.lua" { score = "SD:/render/%s", tail = %s, solo = "%s", quiet = %s }\n' \
	"$Score" "${Key[tail]}" "${Key[solo]}" "$([ "${Key[quiet]}" = 1 ] && echo true || echo false)" > "$WORK/cmds"
QOUT=$WORK "$HOST/run.sh" -t 3600 -i "$WORK/cmds" > "$WORK/log" 2>&1 || true
# (what the script says, and what the box finds wrong)
sed -n '/lua: render: done/d; s/^.*lua: render: //p' "$WORK/log"
if ! grep -q "lua: render: done" "$WORK/log"; then
	grep -q "lua: render: " "$WORK/log" || { echo "render: it did not play. The end of the log:"; tail -25 "$WORK/log"; } >&2
	exit 1
fi
mcopy -n -o -i "$MT" ::/render/0001.wav "$OUT"
