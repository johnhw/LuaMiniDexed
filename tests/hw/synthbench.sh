#!/bin/bash
#
# The DX7's engine on the Pi 4 (tests/hw/synthbench.lua): that 24 voices sound as they did, to the bit, and are
# played as fast. A change that is meant to alter the sound changes Hash here, on purpose; one
# that makes it faster, Most (notes/performance.md has every measurement).
#
# Usage: MINIDEXED_IP=... tests/hw/synthbench.sh
#
Hash=350aa0e4
Most=1240			# ns a note a block: 1208 to 1212 on 27 December 2026
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/lib.sh"
$DEPLOY put "$HERE/synthbench.lua" lua/synthbench.lua >/dev/null || exit 1
python3 "$REPO/tools/hwconsole.py" -p "${MINIDEXED_SERIAL:-tcp:$MINIDEXED_IP}" send -t 60 -u "synthbench total .*hash [0-9a-f]+" \
	'lua package.loaded.synthbench = nil; require "synthbench"' > "$OUT/synthbench.log"
total=$(grep -ao "synthbench total [0-9].*" "$OUT/synthbench.log" | tr -d '\r' | tail -1)
echo "${total:-no result: $OUT/synthbench.log}"
[[ $total =~ \(([0-9]+)\ ns.*hash\ ([0-9a-f]+) ]] || exit 1
[ "${BASH_REMATCH[2]}" = $Hash ] || { echo "FAILED: it does not sound as it did ($Hash)"; exit 1; }
[ "${BASH_REMATCH[1]}" -le $Most ] || { echo "FAILED: slower than $Most ns"; exit 1; }
