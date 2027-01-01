# tests/hw/pilock.sh: sourced by what tests on a real Pi (tests/test.sh's pi lane, tests/hw/lib.sh): one at a time on one
# Pi, from whatever clone of this user's, for the second would test the first one's kernel or settings.
#
#   pi_lock WHAT   holds the Pi at $MINIDEXED_IP until this shell ends; waits for who has it, and says who (WHAT, its
#                  clone and since when). $MINIDEXED_PI_WAIT: for so many seconds at most (default an hour), then
#                  status 1. What it runs does not ask again ($MINIDEXED_PI_LOCKED). Without flock: no lock

pi_lock() {
	local dir=${XDG_CACHE_HOME:-$HOME/.cache}/minidexed file
	[ "${MINIDEXED_PI_LOCKED:-}" != "${MINIDEXED_IP:-}" ] && command -v flock > /dev/null || return 0
	file=$dir/pi-${MINIDEXED_IP//[^A-Za-z0-9.-]/_}.lock
	mkdir -p "$dir" && exec {PiLock}>> "$file" || return 0
	if ! flock -n "$PiLock"; then
		echo "$1 waits for the Pi, which is in use: $(cat "$file.who" 2> /dev/null)" >&2
		flock -w "${MINIDEXED_PI_WAIT:-3600}" "$PiLock" || { echo "$1: the Pi is still in use" >&2; return 1; }
	fi
	echo "$1, $PWD, since $(date +%T)" > "$file.who"
	export MINIDEXED_PI_LOCKED=$MINIDEXED_IP
}
