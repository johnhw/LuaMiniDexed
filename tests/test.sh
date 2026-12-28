#!/bin/bash
#
# Runs the tests, in four tranches that share none. What is in each, and its time: tests/tranches.txt.
#
#   light    after every commit (5 minutes): what runs quickly on this computer
#   medium   when asked for, after a run of commits that belong together, or a merge (15 minutes): the longer
#            host tests, and on the Pi 4 what only a Pi can show
#   full     for a tagged release (2 hours): all the rest, the whole QEMU suite among it
#   endurance  for a tagged release too, after full (24 hours): the Pi 4 played and loaded for hours, long fuzz runs
#
# Each is begun only when the ones before it have passed: "full" is light, then medium, then full, and it stops at the
# first with a failure. Mend that, and run it again. What has passed is not run again while no file
# has changed (--again: it is), so a run cut short, or one failure of the network's, costs little.
#
# Usage: tests/test.sh [options] [light | medium | full | endurance]     (default: light)
#   --list             what would run, and how long it takes
#   --host             only what needs no Pi, no QEMU and no Arm toolchain
#   --again            also what has passed with the files as they are
#   --fetch-toolchain  first download the Arm GNU toolchain into ~/toolchains if it is missing (about 150 MB)
#
#   MINIDEXED_IP       the Pi 4 (FTP and telnet on). Without it, its tests are NOT TESTED
#
# Exit status 0 if nothing failed; for full and endurance, only if nothing was left out either. Each test's output is in
# qemu/out/tranche/, by its name.
#
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO" || exit 1
die() { echo "test.sh: $*" >&2; exit 1; }

WANT=light LIST= HOSTONLY= AGAIN= FETCH=
for a in "$@"; do
	case $a in
	light|medium|full|endurance) WANT=$a ;;
	--list) LIST=1 ;;
	--host) HOSTONLY=1 ;;
	--again) AGAIN=1 ;;
	--fetch-toolchain) FETCH=1 ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 1 ;;
	esac
done

# A checkout with CRLF line endings (git on Windows) cannot run the scripts
grep -q $'\r' "$0" && die "this checkout has CRLF line endings: clone it in Linux (or WSL's own filesystem, not /mnt/c), with core.autocrlf off"

# The table: tranche|lane|minutes|name|command
mapfile -t ROWS < <(sed -E '/^(#|$)/d; s/^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(.*)$/\1|\2|\3|\4|\5/' tests/tranches.txt)

# "SCRIPT ... @rest": the names SCRIPT --list gives that no other row of SCRIPT's has. So a test is in one row
# only, and a new one is in the row with @rest
command_of() {
	local command=$1 script=${1%% *} named="" row c n rest=""
	case $command in *" @rest") ;; *) echo "$command"; return ;; esac
	for row in "${ROWS[@]}"; do
		c=${row#*|*|*|*|}
		[ "${c%% *}" = "$script" ] && [ "$c" != "$command" ] && named+=" ${c#* } "
	done
	for n in $("$script" --list); do [[ $named == *" $n "* ]] || rest+=" $n"; done
	echo "${command% @rest}$rest"
}

if [ -n "$LIST" ]; then
	for row in "${ROWS[@]}"; do
		IFS='|' read -r tranche lane minutes name command <<< "$row"
		printf '%-7s %-5s %4s min  %-10s %s\n' "$tranche" "$lane" "$minutes" "$name" "$(command_of "$command")"
	done
	exit 0
fi

# The tools
missing=()
need() { command -v "$1" >/dev/null 2>&1 || missing+=("$2"); }
for t in python3 gzip g++ gcc make git; do need $t $t; done
need mkfs.vfat dosfstools
need mcopy mtools
if [ $WANT != light ] && [ -z "$HOSTONLY" ]; then
	need makeinfo texinfo
	[ $WANT != medium ] && need qemu-system-aarch64 qemu-system-arm && need valgrind valgrind
fi
[ ${#missing[@]} -eq 0 ] || die "missing: ${missing[*]}
  on Debian or Ubuntu: sudo apt-get install ${missing[*]}"
# (and what is there but will not do: a QEMU too old prints nothing, and fails every test as "QEMU printed nothing")
if [ $WANT != light ] && [ -z "$HOSTONLY" ]; then
	short=$(tools/check-setup.sh "$([ $WANT = medium ] && echo medium || echo full)" | grep '^MISSING')
	if [ -n "$short" ]; then
		echo "$short" >&2
		[ $WANT = medium ] || die "the above is needed for $WANT (tools/check-setup.sh)"
	fi
fi
. tools/toolchain.sh
export TOOLCHAIN_DIR
if [ -n "$FETCH" ] && ! (use_toolchain aarch64-none-elf); then
	fetch_toolchain aarch64-none-elf || die "the toolchain download failed"
fi
if [ ! -f circle-stdlib/configure ] || [ ! -f LuaJIT/src/lj_def.h ]; then
	echo "*** Fetching the submodules"
	bash tools/submod.sh >/dev/null 2>&1 || die "tools/submod.sh failed (run it by hand to see why)"
fi
if [ ! -x src/luajit-host/src/luajit ] && [ -z "${LUAJIT:-}" ]; then	# (the rest of the target's build may fail without its toolchain)
	make -s -C src luajit-host/src/luajit >/dev/null 2>&1
fi

OUT=$REPO/qemu/out/tranche
mkdir -p "$OUT"
# The files as they are: what passed with them need not be run again
TREE=$({ git rev-parse HEAD; git diff --ignore-submodules=dirty HEAD; git ls-files -o --exclude-standard -z | xargs -0r sha1sum; } | sha1sum | cut -c1-16)
touch "$OUT/passed"
sed -i "/^$TREE /!d" "$OUT/passed"
[ -n "$AGAIN" ] && : > "$OUT/passed"

# One lane's rows, one after another. A row "NAME!" is one that the rest of its lane needs
lane() {
	local tranche=$1 lane=$2 row t l minutes name command status begun off=""
	for row in "${ROWS[@]}"; do
		IFS='|' read -r t l minutes name command <<< "$row"
		[ "$t" = "$tranche" ] && [ "$l" = "$lane" ] || continue
		local id=${name%!}
		grep -q "^$TREE $id$" "$OUT/passed" && { echo "$id: passed before, with the same files"; continue; }
		[ -n "$off" ] && { echo "$id: NOT TESTED ($off)"; echo "$id" >> "$OUT/untested"; continue; }
		# (the row before may have restarted the Pi, to put its settings back)
		[ "$lane" = pi ] && for t in $(seq 40); do
			python3 tools/hwconsole.py -p "${MINIDEXED_SERIAL:-tcp:$MINIDEXED_IP}" send -t 3 -u "lua: up" "echo up" >/dev/null 2>&1 && break
			sleep 2
		done
		begun=$SECONDS
		# (three times what the table says it takes, and never under 5 minutes: then it hangs, and is ended. TERM first:
		# the Pi's scripts put its card back)
		timeout -k 120 "$(awk -v m="$minutes" 'BEGIN { print int((m * 3 > 5 ? m * 3 : 5) * 60) }')" \
			bash -c "$(command_of "$command")" > "$OUT/$id.log" 2>&1 < /dev/null
		status=$?
		[ $status = 124 ] && echo "FAILED: ended: it took three times its $minutes minutes (tests/tranches.txt), or hung" >> "$OUT/$id.log"
		local took; took=$(printf '%d:%02d' $(((SECONDS - begun) / 60)) $(((SECONDS - begun) % 60)))
		case $status in
		0) echo "$id: passed ($took)"; echo "$TREE $id" >> "$OUT/passed" ;;
		77) echo "$id: NOT TESTED ($(tail -1 "$OUT/$id.log"))"; echo "$id" >> "$OUT/untested" ;;
		*)
			echo "$id: FAILED ($took): $OUT/$id.log"
			{ grep -aE "FAILED|DIFFERS|^✖|^not ok|memory:|error:|does not build" "$OUT/$id.log" || tail -15 "$OUT/$id.log"; } | head -30 | sed 's/^/  /'
			echo "$id" >> "$OUT/failed"
			;;
		esac
		[ $status != 0 ] && [ "$name" != "$id" ] && off="it needs $id"
	done
}

: > "$OUT/untested"
for tranche in light medium full endurance; do
	: > "$OUT/failed"
	budget=$(sed -n "s/^# budget $tranche //p" tests/tranches.txt)
	echo "*** test-$tranche (at most $budget minutes)"
	begun=$SECONDS
	# (the Pi's at the same time as this computer's: they do not disturb each other. QEMU's have this computer to themselves)
	PI=
	if [ -z "$HOSTONLY" ]; then
		if [ -n "${MINIDEXED_IP:-}" ]; then
			lane $tranche pi & PI=$!
		elif grep -Eq "^$tranche +pi " tests/tranches.txt; then
			echo "the Pi's: NOT TESTED (MINIDEXED_IP is not set)"; echo "the Pi's" >> "$OUT/untested"
		fi
	fi
	lane $tranche host
	[ -z "$HOSTONLY" ] && lane $tranche qemu
	[ -n "$PI" ] && wait "$PI"
	took=$((SECONDS - begun))
	if [ -s "$OUT/failed" ]; then
		echo "test-$tranche FAILED: $(sort "$OUT/failed" | paste -sd' ')" >&2
		exit 1
	fi
	echo "test-$tranche passed, in $((took / 60)):$(printf %02d $((took % 60)))$([ $took -gt $((budget * 60)) ] && echo ", OVER its $budget minutes: move something (tests/tranches.txt)")"
	[ $tranche = "$WANT" ] && break
done
if [ -s "$OUT/untested" ]; then
	echo "NOT TESTED: $(paste -sd, "$OUT/untested")"
	case $WANT in full|endurance) exit 1 ;; esac
fi
exit 0
