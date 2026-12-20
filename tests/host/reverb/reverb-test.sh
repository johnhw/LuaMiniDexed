#!/bin/bash
#
# Host tests of the Dattorro reverb (src/audio/effect_dattorro.cpp): its
# impulse response against a reference written from the paper
# (reverb-ref.py), its properties, its level against the plate reverb's, and
# its speed. Needs g++ and python3.
#
# Usage: tests/host/reverb/reverb-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/reverb-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -Wall -I"$HERE" -I"$SRC/audio" -I"$SRC/support" -o "$OUT/reverb-test" \
	"$HERE/reverb-test.cpp" "$SRC/audio/effect_dattorro.cpp" "$SRC/audio/effect_platervbstereo.cpp"

# The impulse response, 2 s at 29761 Hz, for a few settings
STATUS=0
for args in "20000 20000 0.5 0.7 0.75 0.625" "3000 1500 0.85 0.5 0.6 0.5" "500 20000 0.2 0.0 0.0 0.0"; do
	"$OUT/reverb-test" ir 59522 $args > "$OUT/port"
	python3 "$HERE/reverb-ref.py" 59522 $args > "$OUT/ref"
	if python3 - "$OUT/port" "$OUT/ref" <<'PY'
import sys
port = [tuple(map(float, l.split())) for l in open(sys.argv[1])]
ref = [tuple(map(float, l.split())) for l in open(sys.argv[2])]
peak = max(max(abs(a), abs(b)) for a, b in ref)
err = max(max(abs(p[0] - r[0]), abs(p[1] - r[1])) for p, r in zip(port, ref))
energy = sum(a * a + b * b for a, b in ref)
print("  max difference %.2e of peak %.3f (energy %.3f)" % (err, peak, energy))
sys.exit(0 if len(port) == len(ref) and err < 1e-4 * max(peak, 1e-9) and energy > 0 else 1)
PY
	then echo "impulse response ($args): matches the paper's reference"
	else echo "impulse response ($args): DIFFERS from the paper's reference"; STATUS=1
	fi
done

"$OUT/reverb-test" props || STATUS=1
"$OUT/reverb-test" level
"$OUT/reverb-test" bench
exit $STATUS
