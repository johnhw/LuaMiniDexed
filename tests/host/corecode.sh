#!/bin/bash
#
# tools/corecode.sh: each synth core's engine/ (scavenged code, notes/synthcores.md) stands alone; and the tool finds
# each fault it is for, in a small engine and two small cores made here with one at a time.
# Needs g++.
#
# Usage: tests/host/corecode.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
CHECK=$REPO/tools/corecode.sh
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
for e in "$REPO"/src/cores/*/engine/; do
	[ -d "$e" ] || continue
	c=$(basename "$(dirname "$e")")
	bash "$CHECK" engine "$e" "${c}_" && echo "ok: $c's engine/ stands alone" || STATUS=1
done

fresh() {
	rm -rf "$T/e"; mkdir -p "$T/e"
	echo "commit 0123456789abcdef0123456789abcdef01234567" > "$T/e/PROVENANCE.md"; touch "$T/e/README.md" "$T/e/LICENSE"
	printf '#include <math.h>\n#ifdef __ARM_NEON\n#include <arm_neon.h>\n#endif\n#include "own.h"\nfloat x_f (float a) { return sinf (a) * cosf (a) * x_table[1] + *own[0]; }\n' > "$T/e/x.c"
	printf 'extern const float x_table[2];\nstatic const float *const own[1] = { x_table };\nfloat x_f (float a);\n' > "$T/e/own.h"
	printf '#include "own.h"\nconst float x_table[2] = { 1, 2 };\n' > "$T/e/table.c"
}
finds() {	# WHAT TEXT
	bash "$CHECK" engine "$T/e" x_ > "$T/log" 2>&1; local s=$?
	if [ $s = 1 ] && grep -q "FAILED: .*$2" "$T/log"; then echo "ok: found: $1"
	else echo "FAILED: not found: $1"; cat "$T/log"; STATUS=1; fi
}
fresh; bash "$CHECK" engine "$T/e" x_ && echo "ok: a right one" || STATUS=1
echo 'static float s; float x_g (void) { return s += 1; }' >> "$T/e/x.c"; finds "a variable outside any function" "state of its own"
fresh; echo 'float x_g (void) { static float s; return s += 1; }' >> "$T/e/x.c"; finds "a static in a function" "state of its own"
fresh; echo 'inline int x_g () { static int n; return ++n; } int x_h () { return x_g (); }' > "$T/e/y.cc"; finds "a static in an inline function" "state of its own"
if (. "$REPO/tools/toolchain.sh" && use_toolchain aarch64-none-elf) > /dev/null 2>&1; then
	fresh; printf '#ifdef __aarch64__\nfloat x_s;\n#endif\n' >> "$T/e/x.c"; finds "a variable that only a Pi has" "state of its own"
fi
fresh; echo 'namespace x { extern const int Table[2] = { 1, 2 }; int f () { return Table[1]; } }' > "$T/e/y.cpp"
bash "$CHECK" engine "$T/e" x_ && echo "ok: names in a namespace" || STATUS=1
fresh; echo 'void *malloc (unsigned long); void *x_g (void) { return malloc (9); }' >> "$T/e/x.c"; finds "malloc" "needs.*malloc"
fresh; echo '#include <stdio.h>' >> "$T/e/x.c"; finds "a header that is not arithmetic's" "includes <stdio"
fresh; echo '#include "../common.h"' >> "$T/e/x.c"; touch "$T/common.h"; finds "a file outside it" "does not compile"
fresh; echo 'float y (void) { return 1; }' >> "$T/e/x.c"; finds "a name without its prefix" "do not begin with x_: y"
fresh; echo "from somewhere" > "$T/e/PROVENANCE.md"; finds "no commit" "which commit"

# Two cores, each with an upstream's class Filter: the linker takes one of the two Runs
core() {	# NAME CODE [upstream]
	rm -rf "$T/cores/$1"; mkdir -p "$T/cores/$1/$3" "$T/audio"
	echo "$2" > "$T/$1.cpp"; g++ -O0 -I"$T" -c -o "$T/cores/$1/$3/f.o" "$T/$1.cpp" || exit 1
}
mkdir -p "$T/audio"; echo 'class CHost { public: int Get () { static int n; return ++n; } };' > "$T/audio/host.h"
core a '#include "audio/host.h"
class Filter { public: float Run (float f) { return f * a; } float a; }; float a_run (Filter *p) { CHost h; return p->Run (h.Get ()); }'
core b '#include "audio/host.h"
namespace b { class Filter { public: float Run (float f) { return f + x + y; } float x, y; }; float run (Filter *p) { CHost h; return p->Run (h.Get ()); } }'
bash "$CHECK" clash "$T/cores" && echo "ok: what the host has they may share" || STATUS=1
core b '#include "audio/host.h"
class Filter { public: float Run (float f) { return f + x + y; } float x, y; }; float b_run (Filter *p) { CHost h; return p->Run (h.Get ()); }'
if bash "$CHECK" clash "$T/cores" > "$T/log"; then echo "FAILED: not found: two classes of one name"; STATUS=1
elif grep -q "Filter::Run" "$T/log" && ! grep -q CHost "$T/log"; then echo "ok: found: two classes of one name"
else echo "FAILED: two classes of one name:"; cat "$T/log"; STATUS=1; fi
core b '#include "audio/host.h"
class CHost2 { public: float Run (float f) { return f; } }; float b_run (CHost2 *p) { return p->Run (1); }' upstream
echo 'class CHost2 { };' >> "$T/audio/host.h"
bash "$CHECK" clash "$T/cores" > "$T/log"; grep -q "class of the host's name" "$T/log" && echo "ok: found: an upstream's class of the host's name" ||
	{ echo "FAILED: not found: an upstream's class of the host's name"; STATUS=1; }
bash "$CHECK" clash "$T/cores" no-such-nm > /dev/null && { echo "FAILED: no nm, and all is well"; STATUS=1; }
rm -r "$T/cores/a"; bash "$CHECK" clash "$T/cores" > /dev/null && { echo "FAILED: one core, and all is well"; STATUS=1; }
exit $STATUS
