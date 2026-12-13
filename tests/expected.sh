# Sourced by the test runners: compares a run's output with the expected
# output in tests/expected/NAME.gz.
#
# The expected files were the C++ code's output, frozen when the Lua code
# matched it and the C++ originals were removed (the Step 4 cleanup). To
# accept a deliberate change, run the test with FREEZE=1, which writes the
# expected files instead, and check the change with git diff --text
# (zcat). KEEP=DIR copies each output that differs to DIR/NAME, to review
# the whole of a change (the log shows its first 30 lines).
#
#   expect NAME FILE LABEL   0 if FILE is as expected (or FREEZE=1)

EXPECTED=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/expected

expect() {
	local name=$1 file=$2 label=$3
	local exp=$EXPECTED/$name.gz
	if [ -n "$FREEZE" ]; then
		mkdir -p "$(dirname "$exp")"
		gzip -9n -c "$file" > "$exp"
		echo "$label: frozen ($(wc -l < "$file") lines)"
		return 0
	fi
	if [ ! -f "$exp" ]; then
		echo "$label: no expected output $exp" >&2
		return 1
	fi
	if [ ! -s "$file" ] && [ -n "$(zcat "$exp")" ]; then
		echo "$label: no output" >&2
		return 1
	fi
	if cmp -s <(zcat "$exp") "$file"; then
		echo "$label: as expected ($(wc -l < "$file") lines)"
	else
		echo "$label: DIFFERS from $name" >&2
		if [ -n "$KEEP" ]; then
			mkdir -p "$(dirname "$KEEP/$name")"
			cp "$file" "$KEEP/$name"
		fi
		diff <(zcat "$exp") "$file" | head -30 >&2
		return 1
	fi
}

