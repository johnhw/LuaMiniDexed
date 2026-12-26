#!/bin/sh
#
# cores/cores.h, for a build with these synth cores: their TCoreInfos (audio/tg.h), the first
# being what a TG plays that names none; their natives (coreapi.h) and the DX7's settings
# (coreparams.h). src/Makefile writes it, and tests/host/lib.sh.
#
# Usage: cores.sh DIR NAME...	(DIR: src/cores; to stdout)
#
DIR=$1; shift
echo "// $*"
echo "// Made by src/cores/cores.sh: do not edit"
echo "#ifndef _cores_h"
echo "#define _cores_h"
FUNCTIONS= TESTS= LIST= PARAMS=
for c in "$@"; do
	NAME=$(echo "$c" | tr a-z A-Z)
	LIST="$LIST X ($c)"
	if [ -f "$DIR/$c/coreapi.h" ]; then
		echo "#include \"cores/$c/coreapi.h\""
		grep -q "define ${NAME}_FUNCTIONS" "$DIR/$c/coreapi.h" && FUNCTIONS="$FUNCTIONS ${NAME}_FUNCTIONS (X)"
		grep -q "define ${NAME}_TEST_FUNCTIONS" "$DIR/$c/coreapi.h" && TESTS="$TESTS ${NAME}_TEST_FUNCTIONS (X)"
	fi
	[ -f "$DIR/$c/coreparams.h" ] && PARAMS=$c && echo "#include \"cores/$c/coreparams.h\""
done
echo "#define SYNTH_CORES(X)$LIST"
echo "#define CORE_FUNCTIONS(X)$FUNCTIONS"
echo "#define CORE_TEST_FUNCTIONS(X)$TESTS"
[ -z "$PARAMS" ] && echo "#define CORE_TG_PARAMETERS(X)"
echo "#endif"
