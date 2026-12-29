#!/bin/bash
#
# Runs the host kernel as qemu/run.sh runs QEMU, for tests/run-qemu.sh (RUNNER=tests/hostkernel/run.sh) or by hand.
#
# Usage: tests/hostkernel/run.sh [-t SECS] [-L LEVEL] [-i FILE] [-a OPTION=VALUE] [-l FILE] [-I]
#   -I         interactive: this terminal (or a pipe) is the serial console, the clock keeps the wall's, and there is no
#              time limit ("quit", or Ctrl-C, ends it). A Pi to type at with no Pi: no sound, no network, no USB
#   The options are qemu/run.sh's; those for a USB device, the network or the monitor are refused.
#   QOUT       (environment) the folder with the card, sd.img (default qemu/out)
#   HOSTCHECK  (environment) san: the build with the sanitizers (make SAN=1); valgrind: the plain one
#              under valgrind, some 30 times slower
#   STUBS=1    says each driver's function called that nothing stands for
#
HERE=$(cd "$(dirname "$0")" && pwd)
TIMEOUT=60 LOG= INPUT=/dev/null
export LOGLEVEL=4
INTERACTIVE=
while getopts "t:l:gdm:L:i:a:n:u:k:I" o; do
	case $o in
	t) TIMEOUT=$OPTARG ;;
	l) LOG=$OPTARG ;;
	L) LOGLEVEL=$OPTARG ;;
	i) INPUT=$OPTARG ;;
	I) INTERACTIVE=1 INPUT=- ;;
	a) for kv in $OPTARG; do export "OPT_${kv%%=*}=${kv#*=}"; done ;;
	*) echo "hostkernel: -$o: QEMU only" >&2; exit 1 ;;
	esac
done
[ -n "$LOG" ] && exec > "$LOG" 2>&1
CMD=("$HERE/out/plain/hostkernel")
case ${HOSTCHECK:-} in
san)
	CMD=("$HERE/out/san/hostkernel")
	# (no UBSAN_OPTIONS=print_stacktrace: it aborts on the frames of LuaJIT's machine code)
	# (malloc_fill: every byte of an allocation up to 1 MB is garbage until written, not the first 4 KB: a DX7
	# voice's note, never set up, was read past them unseen; the host fuzz, December 2026)
	export ASAN_OPTIONS=detect_leaks=0:detect_stack_use_after_return=0:max_malloc_fill_size=1048576
	;;
valgrind)
	CMD=(valgrind -q --error-exitcode=9 --suppressions="$HERE/valgrind.supp" "${CMD[@]}")
	TIMEOUT=$((TIMEOUT * 10))
	;;
esac
# (interactive: no timeout, which would take the kernel out of the terminal's foreground, and so from its keys)
[ -n "$INTERACTIVE" ] && exec "${CMD[@]}" "${QOUT:-$HERE/../../qemu/out}/sd.img" -
"$HERE/../limit.sh" "$TIMEOUT" "${CMD[@]}" "${QOUT:-$HERE/../../qemu/out}/sd.img" "$INPUT"
