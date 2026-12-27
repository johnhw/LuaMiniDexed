#!/bin/bash
#
# Runs every test from a fresh clone: checks what is needed, builds the
# QEMU kernel, then runs the host tests (tests/host/run.sh), the patch editor's
# (patch_editor/tests/run.sh: with Node 20 or later) and the QEMU
# suite (tests/run-all.sh). Not run here: another synth core's (tests/run-core.sh),
# the fuzz runs and the hardware's. See tests/README.md.
#
# Usage: tests/test.sh [options]
#   --fetch-toolchain  download the Arm GNU toolchain into ~/toolchains if
#                      it is missing (about 150 MB)
#   --host             the host tests, the patch editor's, and the kernel's own tests in the host kernel
#                      (tests/hostkernel) only: no QEMU, no Arm toolchain
#   --no-host          skip the host tests
#   --no-build         use the kernel already built
#   --full             rebuild circle-stdlib even if nothing in it changed
#
# Exit status 0 if everything passed. The QEMU logs are in qemu/out/, and
# the suite's own log in qemu/out/run-all.log.
#
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
cd "$REPO"

FETCH=0 HOST=1 QEMU=1 BUILD=1 FULL=
for a in "$@"; do
	case $a in
	--fetch-toolchain) FETCH=1 ;;
	--host) QEMU=0; BUILD=0 ;;
	--no-host) HOST=0 ;;
	--no-build) BUILD=0 ;;
	--full) FULL=--full ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 1 ;;
	esac
done

. tools/toolchain.sh
export TOOLCHAIN_DIR
die() { echo "test.sh: $*" >&2; exit 1; }

# A checkout with CRLF line endings (git on Windows) cannot run the scripts
if grep -q $'\r' "$0"; then
	die "this checkout has CRLF line endings: clone it in Linux (or WSL's own filesystem, not /mnt/c), with core.autocrlf off"
fi

# The tools
missing=()
need() { command -v "$1" >/dev/null 2>&1 || missing+=("$2"); }
need python3 python3
need gzip gzip
need g++ g++
need gcc gcc
need make make
need git git
if [ $QEMU = 1 ]; then
	need qemu-system-aarch64 qemu-system-arm
	need mkfs.vfat dosfstools
	need mcopy mtools
	need makeinfo texinfo
	[ $FETCH = 1 ] && need wget wget
fi
if [ ${#missing[@]} -gt 0 ]; then
	die "missing: ${missing[*]}
  on Debian or Ubuntu: sudo apt-get install ${missing[*]}"
fi

if [ $QEMU = 1 ]; then
	# The cross compiler
	if ! (use_toolchain aarch64-none-elf); then
		if [ $FETCH = 1 ]; then
			echo "*** Downloading the Arm GNU toolchain $TC_VERSION"
			fetch_toolchain aarch64-none-elf || die "the toolchain download failed"
		else
			die "aarch64-none-elf-gcc not found: rerun with --fetch-toolchain, put it in $TOOLCHAIN_DIR, set TOOLCHAIN_DIR, or put it on PATH"
		fi
	fi
fi

# The submodules (circle-stdlib, Synth_Dexed, LuaJIT): the host tests
# need Synth_Dexed and LuaJIT too
if [ ! -f circle-stdlib/configure ] || [ ! -f LuaJIT/src/lj_def.h ] || [ ! -d src/cores/dexed/upstream/src ]; then
	echo "*** Fetching the submodules"
	bash tools/submod.sh >/dev/null 2>&1 || die "tools/submod.sh failed (run it by hand to see why)"
fi

FAILED=()

if [ $BUILD = 1 ]; then
	echo "*** Building the QEMU kernel (the first build takes several minutes)"
	mkdir -p qemu/out
	if ! bash qemu/build.sh $FULL > qemu/out/build.log 2>&1; then
		grep -i -m 10 "error" qemu/out/build.log
		die "the build failed: see qemu/out/build.log"
	fi
fi

if [ $HOST = 1 ]; then
	# (the build makes the host LuaJIT; without a build, only it is made: the
	# rest of the target's build may fail here without its toolchain)
	if [ ! -x src/luajit-host/src/luajit ] && [ -z "${LUAJIT:-}" ]; then
		make -s -C src luajit-host/src/luajit >/dev/null 2>&1
	fi
	echo "*** Host tests"
	bash tests/host/run.sh || FAILED+=("host")
	if command -v mkfs.vfat >/dev/null 2>&1 && command -v mcopy >/dev/null 2>&1; then
		echo "*** The kernel's tests on this computer, with the sanitizers (tests/hostkernel)"
		mkdir -p qemu/out
		if bash tests/run-all.sh --host --san > qemu/out/run-host.log 2>&1; then
			tail -1 qemu/out/run-host.log
		else
			grep -a "DIFFERS\|FAILED\|memory:\|does not build" qemu/out/run-host.log | sed 's/^/  /'
			FAILED+=("host kernel")
		fi
	else
		echo "host kernel: NOT TESTED (no dosfstools or mtools)"
	fi
	if command -v node >/dev/null 2>&1; then
		echo "*** The patch editor's tests"
		mkdir -p qemu/out
		if EDITOR_ENGINE=warn bash patch_editor/tests/run.sh > qemu/out/editor-tests.log 2>&1; then
			echo "patch editor: passed"
			grep "^engine: OLDER" qemu/out/editor-tests.log
		else
			grep -A 12 "^✖\|^not ok\|^golden" qemu/out/editor-tests.log | head -60 | sed 's/^/  /'
			FAILED+=("patch editor")
		fi
	else
		echo "patch editor: NOT TESTED (no node)"
	fi
fi

if [ $QEMU = 1 ]; then
	[ -f src/kernel8.img ] || die "no kernel: run without --no-build"
	if [ -d qemu/extra ]; then
		echo "note: qemu/extra/ exists; its files go on the test card and may change the results"
	fi
	echo "*** The QEMU suite (about 30 minutes; progress in qemu/out/run-all.log)"
	if bash tests/run-all.sh > qemu/out/run-all.log 2>&1; then
		echo "qemu suite: passed"
	else
		grep -a "DIFFERS\|FAILED\|no expected" qemu/out/run-all.log | sed 's/^/  /'
		FAILED+=("qemu")
	fi
fi

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "ALL PASSED"
else
	echo "FAILED: ${FAILED[*]}" >&2
	exit 1
fi
