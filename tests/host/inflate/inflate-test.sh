#!/bin/bash
#
# Host test of src/support/inflate.c (used for the compressed built-in Lua modules):
# compresses test data with Python's zlib (raw deflate, every level, so also
# stored and fixed-code blocks), inflates it and compares. Corrupt and
# truncated inputs must give an error or garbage, never a crash: the driver
# is built with the address and undefined behaviour sanitizers.
#
# Usage: tests/host/inflate/inflate-test.sh
#
set -e
export ASAN_OPTIONS=detect_leaks=0
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

gcc -O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -Wall -Wextra \
	-o "$WORK/inflate-test" -I"$REPO/src/support" "$HERE/inflate-test.c" "$REPO/src/support/inflate.c"

python3 - "$WORK" "$REPO"/src/lua/*.lua "$REPO"/src/lua/*/*.lua > "$WORK/list" <<'PY'
import os, random, sys, zlib
work, files = sys.argv[1], sys.argv[2:]
rnd = random.Random(1951)
cases = []
for f in files:
    cases.append((os.path.basename(f), open(f, "rb").read()))
cases += [("empty", b""), ("one", b"x"), ("zeros", bytes(100000)),
          ("random", bytes(rnd.randrange(256) for _ in range(70000))),
          ("text-random", bytes(rnd.choice(b"ab \n") for _ in range(50000))),
          ("long-repeat", b"0123456789" * 9000)]
# every match length (3..258) and distance range: copies of random earlier
# pieces between random bytes
for seed in range(3):
    buf = bytearray(rnd.randrange(256) for _ in range(300))
    while len(buf) < 120000:
        length = rnd.randint(3, 260)
        dist = min(len(buf), rnd.choice([rnd.randint(1, 16), rnd.randint(1, 1024), rnd.randint(1, 32768)]))
        for _ in range(length):
            buf.append(buf[-dist])
        buf += bytes(rnd.randrange(256) for _ in range(rnd.randint(1, 4)))
    cases.append((f"matches{seed}", bytes(buf)))
n = 0
for name, data in cases:
    for level in range(10):
        for strategy in (zlib.Z_DEFAULT_STRATEGY, zlib.Z_FIXED, zlib.Z_HUFFMAN_ONLY, zlib.Z_RLE):
            c = zlib.compressobj(level, zlib.DEFLATED, -15, 9, strategy)
            z = c.compress(data) + c.flush()
            base = f"{work}/{n}"
            open(base + ".z", "wb").write(z)
            open(base + ".out", "wb").write(data)
            print(f"ok {base}")
            if level == 9 and strategy == zlib.Z_DEFAULT_STRATEGY and z:
                # truncated and corrupted copies
                for i, bad in enumerate([z[:len(z) // 2], z[:-1], bytes([z[0] | 6]) + z[1:]] +
                                        [bytes(b ^ (1 << rnd.randrange(8)) if rnd.random() < 0.01 else b
                                               for b in z) for _ in range(5)]):
                    open(f"{base}.bad{i}.z", "wb").write(bad)
                    print(f"bad {base}.bad{i}")
            n += 1
PY

OK=0 BAD=0 FAILED=0
while read -r kind base; do
	if [ "$kind" == ok ]; then
		if "$WORK/inflate-test" "$base.z" "$base.out"; then OK=$((OK + 1)); else FAILED=$((FAILED + 1)); fi
	else
		if "$WORK/inflate-test" "$base.z" - 2>"$WORK/err"; then BAD=$((BAD + 1)); else
			cat "$WORK/err" >&2; FAILED=$((FAILED + 1)); fi
	fi
done < "$WORK/list"
echo "inflate: $OK streams match, $BAD corrupt streams handled, $FAILED failed"
[ $FAILED -eq 0 ]
