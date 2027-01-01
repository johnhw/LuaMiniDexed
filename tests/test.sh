#!/bin/bash
#
# Runs the tests, in five tranches that share none. What is in each, and its time: tests/tranches.txt.
#
#   light    after every commit (5 minutes): what runs quickly on this computer
#   medium   when asked for, after a run of commits that belong together, or a merge (15 minutes): the longer
#            host tests, and on the Pi 4 what only a Pi can show
#   full     for a tagged release (2 hours and a half): all the rest, the whole QEMU suite among it
#   endurance  for a tagged release too, after full (24 hours): the Pi 4 played and loaded for hours, long fuzz runs
#   ui       only when asked for (2 hours and a half): the menus as a graph, and the people it is for played and read by
#            agents (Claude Code's: many tokens). By itself: none of the others runs first. Full, whose fuzz finds the UI's plain
#            faults, is normally run before it: it says so if that has not passed. It makes reports to read (a line "report:")
#
# But for ui, each is begun only when the ones before it have passed: "full" is light, then medium, then full, and it stops at the
# first with a failure. Mend that, and run it again. What has passed is not run again while no file
# has changed (--again: it is), so a run cut short, or one failure of the network's, costs little.
#
# Usage: tests/test.sh [options] [light | medium | full | endurance | ui]     (default: light)
#   --list             what would run, and how long it takes
#   --host             only what needs no Pi and no QEMU (medium's lint needs the Arm toolchain, and a build with it)
#   --without=NAME     (light, medium) not this row, which another job runs: said, and no failure. GitHub's lint: the job
#                      that builds the kernels has what it needs
#   --again            also what has passed with the files as they are
#   --fetch-toolchain  first download the Arm GNU toolchain into ~/toolchains if it is missing (about 150 MB)
#
#   MINIDEXED_IP       the Pi 4 (FTP and telnet on). Without it, its tests are NOT TESTED
#   JOBS=N             N builds and tests at once (default: by the processors): on a computer that others use too
#   TEST_ANYWHERE=1    run in a clone under /mnt/ or Dropbox too (refused: notes/build.md, Where to build)
#
# Ctrl-C ends the row that runs (and the Pi's) and the run, as INTERRUPTED. One run at a time in a clone (a lock).
# (light and medium fail on that, the Pi's rows apart; full and endurance on any.) What the tests see is the clone's files alone: qemu/extra/ is left off their cards (SD_EXTRA=0), and the
# variables that change a run (FREEZE, KEEP, RUN_OPTS, QOUT, SYNTH_CORE) are unset. A row that skips a test (a
# submodule not checked out) is NOT TESTED, not passed.
#
# Exit status 0 if nothing failed and nothing of this computer's was left out; for full and endurance, nothing at all. Each test's output is in
# qemu/out/tranche/, by its name.
#
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO" || exit 1
die() { echo "test.sh: $*" >&2; exit 1; }

# Ctrl-C (or TERM): the row that runs ends, with all it started, and the lanes beside it; the run ends INTERRUPTED
ROW=
BESIDE=()
stop_tree() {
	local c
	for c in $(pgrep -P "$1" 2>/dev/null); do stop_tree "$c"; done
	kill -TERM "$1" 2>/dev/null
}
interrupted() {
	trap - INT TERM
	[ -n "$ROW" ] && stop_tree "$ROW"
	local p
	for p in "${BESIDE[@]}"; do stop_tree "$p"; done
	wait 2>/dev/null
	echo "test.sh: INTERRUPTED (nothing after the row that ran is marked passed)" >&2
	exit 130
}
trap interrupted INT TERM

WANT=light LIST= HOSTONLY= AGAIN= FETCH= WITHOUT=" "
for a in "$@"; do
	case $a in
	light|medium|full|endurance|ui) WANT=$a ;;
	--list) LIST=1 ;;
	--host) HOSTONLY=1 ;;
	--again) AGAIN=1 ;;
	--without=*) WITHOUT+="${a#*=} " ;;
	--fetch-toolchain) FETCH=1 ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; echo; echo "test.sh: what is \"$a\"? (above: what it takes)" >&2; exit 1 ;;
	esac
done

# A checkout with CRLF line endings (git on Windows) cannot run the scripts
grep -q $'\r' "$0" && die "this checkout has CRLF line endings: clone it in Linux (or WSL's own filesystem, not /mnt/c), with core.autocrlf off"
# Nor one on Windows' disks or in Dropbox: slow, and the sync fights the build (notes/build.md, Where to build)
case $REPO in
/mnt/[a-z]/*|*/Dropbox/*)
	[ -n "${TEST_ANYWHERE:-}" ] || [ -n "$LIST" ] ||
		die "$REPO is on Windows' disks or in Dropbox: clone it under ~/build (git clone $REPO ~/build/NAME), or TEST_ANYWHERE=1" ;;
esac

# The table: tranche|lane|minutes|name|command
mapfile -t ROWS < <(sed -E '/^(#|$)/d; s/^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)\s+(.*)$/\1|\2|\3|\4|\5/' tests/tranches.txt)
for a in $WITHOUT; do
	[ "$WANT" = light ] || [ "$WANT" = medium ] || die "--without: for light and medium only"
	printf '%s\n' "${ROWS[@]}" | cut -d'|' -f4 | grep -qxF -- "$a" || die "--without=$a: no such row (tests/test.sh --list)"
done

# "SCRIPT ... @rest": the names SCRIPT --list gives that no other row of SCRIPT's has. So a test is in one row
# only, and a new one is in the row with @rest
command_of() {
	local command=$1 script=${1%% *} named="" row c n rest=""
	case $command in *" @rest") ;; *) echo "$command"; return ;; esac
	for row in "${ROWS[@]}"; do
		c=${row#*|*|*|*|}
		[ "${c%% *}" = "$script" ] && [ "$c" != "$command" ] && named+=" ${c#* } "
	done
	case $named in *" @"*) named=" $("$script" --list $named | tr '\n' ' ') " ;; esac	# (@cores: what it stands for)
	local names
	names=$("$script" --list) && [ -n "$names" ] || die "$script --list failed: no row of it with @rest can be run"
	for n in $names; do [[ $named == *" $n "* ]] || rest+=" $n"; done
	echo "${command% @rest}$rest"
}

if [ -n "$LIST" ]; then
	# (what --list says the rows run, for @rest: refused if a script cannot say)
	for row in "${ROWS[@]}"; do
		IFS='|' read -r tranche lane minutes name command <<< "$row"
		printf '%-9s %-10s %4s min  %-10s %s\n' "$tranche" "$lane" "$minutes" "$name" "$(command_of "$command")"
	done
	exit 0
fi

# The tools, and what is there but will not do (a node too old for node --test, a QEMU too old that prints nothing
# and fails every test as "QEMU printed nothing"): tools/check-setup.sh, the one list, at once and not an hour in
case $WANT in light|ui) level=light ;; medium) level=medium ;; *) level=full ;; esac
[ -n "$HOSTONLY" ] && level=light
short=$(tools/check-setup.sh "$level" | grep '^MISSING')
[ -n "$short" ] && { echo "$short" >&2; die "the above is needed for $WANT (tools/check-setup.sh $level; --fetch gets some)"; }
. tools/toolchain.sh
export TOOLCHAIN_DIR
if [ -n "$FETCH" ] && ! (use_toolchain aarch64-none-elf); then
	fetch_toolchain aarch64-none-elf || die "the toolchain download failed"
fi
OUT=$REPO/qemu/out/tranche
mkdir -p "$OUT"
# One run at a time: two share qemu/out and tests/hostkernel/out, and each fails the other's tests
exec 9> "$REPO/qemu/out/test.lock"
flock -n 9 || die "another tests/test.sh runs in this clone (its lock: qemu/out/test.lock): wait for it, or use another clone"

# The submodules: one not there is fetched; one at another commit than the tree's is said (a pull that moved it)
SETUP_LOG=$OUT/setup.log
: > "$SETUP_LOG"
if [ ! -f circle-stdlib/configure ] || [ ! -f LuaJIT/src/lj_def.h ] || [ -n "$(tools/submodules.sh --missing)" ]; then
	echo "*** Fetching the submodules (its output: $SETUP_LOG)"
	bash tools/submod.sh >> "$SETUP_LOG" 2>&1 || { tail -5 "$SETUP_LOG" >&2; die "tools/submod.sh failed: $SETUP_LOG"; }
fi
# (circle-stdlib is checked out where tools/submod.sh pins it, not at the tree's commit)
moved=$(tools/submodules.sh --moved | grep -v '^circle-stdlib$')
[ -n "$moved" ] && echo "test.sh: at another commit than this tree has: $(echo $moved) (tools/submod.sh puts them back)" >&2
if [ ! -x src/luajit-host/src/luajit ] && [ -z "${LUAJIT:-}" ]; then	# (the rest of the target's build may fail without its toolchain)
	make -s -C src luajit-host/src/luajit >> "$SETUP_LOG" 2>&1 || echo "test.sh: the host LuaJIT does not build: $SETUP_LOG" >&2
fi

# The clone's files alone: nothing of qemu/extra/ on the tests' cards, none of the variables that change a run
export SD_EXTRA=0
[ -d qemu/extra ] && [ -n "$(ls -A qemu/extra)" ] && echo "test.sh: qemu/extra/ is left off the tests' cards"
[ -n "${SYNTH_CORE:-}" ] && echo "test.sh: SYNTH_CORE=$SYNTH_CORE is unset for the tests"
unset FREEZE KEEP RUN_OPTS QOUT SYNTH_CORE
export BUILD_LIMIT=${BUILD_LIMIT:-60m}		# (a kernel's make that hangs: tools/circle-build.sh)

# The files as they are: what passed with them need not be run again
TREE=$({ git rev-parse HEAD; git diff --ignore-submodules=dirty HEAD; git ls-files -o --exclude-standard -z | xargs -0r sha1sum; } | sha1sum | cut -c1-16)
touch "$OUT/passed"
sed -i "/^$TREE /!d" "$OUT/passed"
[ -n "$AGAIN" ] && : > "$OUT/passed"

# Does the Pi's console answer, trying for up to $1 s? (again and again: one that is about to restart still takes the
# connection, and never answers)
pi_up() {
	local end=$((SECONDS + $1)) left
	while left=$((end - SECONDS)); [ $left -gt 0 ]; do
		python3 tools/hwconsole.py -p "${MINIDEXED_SERIAL:-tcp:$MINIDEXED_IP}" -w "$left" send -t 5 -u "lua: up" "echo up" >/dev/null 2>&1 && return
		sleep 1
	done
	return 1
}

# Ends the row that is process $1 when it has had $2 s, and says so in the file $3. A second counts as much as this run has of
# the computer: half with twice as many running as there are processors, a quarter with JOBS=2 of 8. So a sound test is not
# ended because others are busy here; nor does a hung one stay for ever (six times as long: timeout's, below)
weigh() {
	local all had=0
	all=$(nproc --all)
	while sleep 5; kill -0 "$1" 2>/dev/null; do
		had=$(awk -v had="$had" -v all="$all" -v mine="$(nproc)" -v jobs="${JOBS:-999}" '{
			if (jobs < mine) mine = jobs
			print had + 5 * mine / all * ($1 > all ? all / $1 : 1) }' /proc/loadavg)
		[ "${had%.*}" -lt "$2" ] || { echo "$had" > "$3"; kill -TERM "$1"; return; }
	done
}

# Why a tranche went over its budget, as far as its rows can say: those that took longer than the table has for them
slower() {
	if [ -s "$OUT/slow" ]; then
		echo "longer than tests/tranches.txt says: $(paste -sd, "$OUT/slow" | sed 's/,/, /g') (others busy on this computer, or the table is old)"
	else
		echo "each row within its time, so they are too many: move something (tests/tranches.txt)"
	fi
}

# One lane's rows, one after another. A row "NAME!" is one that the rest of its lane needs
lane() {
	local tranche=$1 lane=$2 row t l minutes name command status begun watch off=""
	if [ "$lane" = pi ]; then
		. tests/hw/pilock.sh
		pi_lock "test-$tranche" || off="another job has the Pi"
	fi
	for row in "${ROWS[@]}"; do
		IFS='|' read -r t l minutes name command <<< "$row"
		[ "$t" = "$tranche" ] && [ "$l" = "$lane" ] || continue
		local id=${name%!}
		[[ $WITHOUT == *" $id "* ]] && { echo "$id: LEFT OUT (--without: another job's)"; continue; }
		grep -q "^$TREE $id$" "$OUT/passed" && { echo "$id: passed before, with the same files"; continue; }
		[ -n "$off" ] && { echo "$id: NOT TESTED ($off)"; echo "$id" >> "$OUT/untested"; continue; }
		# (the row before may have restarted the Pi, to put its settings back: two minutes for it to answer, then on)
		if [ "$lane" = pi ] && ! pi_up 120; then
			off="the Pi did not answer at ${MINIDEXED_SERIAL:-$MINIDEXED_IP} after $id's row before"
			echo "$id: NOT TESTED ($off)"; echo "$id" >> "$OUT/untested"; continue
		fi
		begun=$SECONDS
		# (three times what the table says it takes, and never under 5 minutes, weighed by the load: then it hangs, and is
		# ended. TERM first: the Pi's scripts put its card back)
		# (in the background, waited for: timeout runs in a process group of its own, which Ctrl-C does not reach)
		local limit
		limit=$(awk -v m="$minutes" 'BEGIN { print int((m * 3 > 5 ? m * 3 : 5) * 60) }')
		rm -f "$OUT/$id.ended"
		timeout -k 120 $((limit * 6)) bash -c "$(command_of "$command")" > "$OUT/$id.log" 2>&1 < /dev/null &
		ROW=$!
		weigh $ROW "$limit" "$OUT/$id.ended" 9>&- > /dev/null 2>&1 &
		watch=$!
		wait $ROW
		status=$?
		ROW=
		kill $watch 2>/dev/null
		# (a row's own 124 is said as its own)
		if [ -e "$OUT/$id.ended" ] || { [ $status = 124 ] && [ $((SECONDS - begun)) -ge $((limit * 6)) ]; }; then
			status=124
			echo "FAILED: ended: it had three times its $minutes minutes (tests/tranches.txt; the load counted), or hung" >> "$OUT/$id.log"
		fi
		# (a test skipped, as a submodule is not checked out, is not tested: not passed, nor kept as passed)
		[ $status = 0 ] && grep -aq "^skipped: \|: skipped (" "$OUT/$id.log" && status=77 &&
			echo "skipped: $(sed -n 's/^skipped: //p; s/^.*: skipped (\(.*\))$/\1/p' "$OUT/$id.log" | sort -u | head -3 | paste -sd';')" >> "$OUT/$id.log"
		local took; took=$(printf '%d:%02d' $(((SECONDS - begun) / 60)) $(((SECONDS - begun) % 60)))
		[ $((SECONDS - begun)) -gt "$(awk -v m="$minutes" 'BEGIN { print int(m * 60) + 30 }')" ] && echo "$id $took for $minutes" >> "$OUT/slow"
		case $status in
		0)
			echo "$id: passed ($took)"; echo "$TREE $id" >> "$OUT/passed"
			# (what a row says to do while it passes: the editor's engine older than its sources, say)
			grep -a "^engine: OLDER\|^report: \|^audiopath: THAT KERNEL" "$OUT/$id.log" | sed 's/^/  /' ;;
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
TRANCHES="light medium full endurance"
if [ "$WANT" = ui ]; then
	TRANCHES=ui
	for name in $(sed -nE 's/^full +[a-z]+ +[^ ]+ +([^ !]+).*/\1/p' tests/tranches.txt); do
		grep -q "^$TREE $name$" "$OUT/passed" || { echo "test.sh: full has not passed here with these files ($name): normally it is run before ui"; break; }
	done
fi
for tranche in $TRANCHES; do
	: > "$OUT/failed"
	budget=$(sed -n "s/^# budget $tranche //p" tests/tranches.txt)
	echo "*** test-$tranche (at most $budget minutes)"
	begun=$SECONDS
	: > "$OUT/slow"
	# (the Pi's at the same time as this computer's: they do not disturb each other. Nor do the host's own lanes, which
	# share no folder. QEMU's have this computer to themselves)
	BESIDE=()
	if [ -z "$HOSTONLY" ]; then
		if [ -n "${MINIDEXED_IP:-}" ] && grep -Eq "^$tranche +pi " tests/tranches.txt && ! pi_up 30; then
			echo "the Pi's: NOT TESTED (no answer at ${MINIDEXED_SERIAL:-$MINIDEXED_IP} in 30 s: is it on, and on the network?)"
			echo "the Pi's" >> "$OUT/untested"
		elif [ -n "${MINIDEXED_IP:-}" ]; then
			lane $tranche pi & BESIDE+=($!)
		elif grep -Eq "^$tranche +pi " tests/tranches.txt; then
			echo "the Pi's: NOT TESTED (MINIDEXED_IP is not set)"; echo "the Pi's" >> "$OUT/untested"
		fi
	fi
	HOSTS=()
	for l in hostkernel sim; do
		grep -Eq "^$tranche +$l " tests/tranches.txt || continue
		lane $tranche $l & HOSTS+=($!) BESIDE+=($!)
	done
	lane $tranche host
	for p in "${HOSTS[@]}"; do wait "$p"; done
	[ -z "$HOSTONLY" ] && lane $tranche qemu
	for p in "${BESIDE[@]}"; do wait "$p"; done
	took=$((SECONDS - begun))
	if [ -s "$OUT/failed" ]; then
		echo "test-$tranche FAILED: $(sort "$OUT/failed" | paste -sd' ')" >&2
		exit 1
	fi
	# (the Pi's may be left out, with no Pi; this computer's not: they lack something, to mend)
	own=$(grep -v "^the Pi's$" "$OUT/untested" | while read -r id; do grep -Eq "^[a-z]+ +pi +[^ ]+ +$id!? " tests/tranches.txt || echo "$id"; done)
	if [ -n "$own" ]; then
		echo "test-$tranche FAILED: not run, as something is missing (above): $(echo $own)" >&2
		exit 1
	fi
	echo "test-$tranche passed, in $((took / 60)):$(printf %02d $((took % 60)))$([ $took -gt $((budget * 60)) ] && echo ", OVER its $budget minutes: $(slower)")"
	[ $tranche = "$WANT" ] && break
done
if [ -s "$OUT/untested" ]; then
	echo "NOT TESTED: $(paste -sd, "$OUT/untested")"
	case $WANT in full|endurance) exit 1 ;; esac
fi
exit 0
