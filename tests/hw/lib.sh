# tests/hw/lib.sh: sourced by the hardware tests that change files on the
# Pi's card for a run and put the card's own back after it. Before it: HERE
# (tests/hw). Sets REPO, OUT (qemu/out/hw, where the card's own files are
# kept) and DEPLOY, unless they are set (tests/host/deploy's are), and
# checks $MINIDEXED_IP. Then:
#
#   card_get REMOTE LOCAL   a file the card may not have: 0 if fetched, 1 if
#                           the card has none. If neither is sure (the
#                           transfer failed), the script ends: a file taken
#                           for missing would be deleted, not put back
#   card_settings           the card's minidexed.lua to
#                           $OUT/card-minidexed.lua. The script ends if it
#                           has $Mark, the first line of every test's own
#                           settings: a run was cut short before it put the
#                           card's back

REPO=${REPO:-$(cd "$HERE/../.." && pwd)}
OUT=${OUT:-$REPO/qemu/out/hw}
DEPLOY=${DEPLOY:-python3 $REPO/tools/deploy.py}
Me=$(basename "$0")
Mark="-- a hardware test's settings (tests/hw): the card's own are in qemu/out/hw/card-minidexed.lua"
[ -n "$MINIDEXED_IP" ] || { echo "$Me: set MINIDEXED_IP" >&2; exit 1; }
. "$REPO/tests/hw/pilock.sh"
pi_lock "$Me" || exit 1
mkdir -p "$OUT"

card_get() {
	local status=0
	$DEPLOY get "$1" "$2" >/dev/null || status=$?
	case $status in
	0) return 0 ;;
	3) rm -f "$2"; return 1 ;;
	esac
	echo "$Me: could not fetch $1: stopped, the card as it was" >&2
	exit 1
}

card_settings() {
	card_get minidexed.lua "$OUT/card-minidexed.new" ||
		{ echo "$Me: the card has no minidexed.lua" >&2; exit 1; }
	if grep -qF -- "$Mark" "$OUT/card-minidexed.new"; then
		echo "$Me: the card has a test's settings from a run cut short: put its own back first ($OUT/card-minidexed.lua)" >&2
		exit 1
	fi
	mv -f "$OUT/card-minidexed.new" "$OUT/card-minidexed.lua"
}
