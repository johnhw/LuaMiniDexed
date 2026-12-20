#!/bin/bash
#
# Runs every test from a fresh clone: checks what is needed, builds the
# QEMU kernel, then runs the host tests of the effects and the QEMU suite
# (tests/run-all.sh). See tests/README.md.
#
# Usage: tests/test.sh [options]
#   --fetch-toolchain  download the Arm GNU toolchain into ~/toolchains if
#                      it is missing (about 150 MB)
#   --host             the host tests only (no QEMU, no build)
#   --no-host          skip the host tests
#   --no-build         use the kernel already built
#   --full             rebuild circle-stdlib as well (after a submodule change)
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
	*) sed -n '2,17p' "$0"; exit 1 ;;
	esac
done

TC_VER=13.3.rel1
: "${TOOLCHAIN_DIR:=$HOME/toolchains/arm-gnu-toolchain-$TC_VER-x86_64-aarch64-none-elf}"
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
if [ $QEMU = 1 ]; then
	need make make
	need git git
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
	if ! command -v aarch64-none-elf-gcc >/dev/null 2>&1 && [ ! -x "$TOOLCHAIN_DIR/bin/aarch64-none-elf-gcc" ]; then
		if [ $FETCH = 1 ]; then
			[ "$(uname -m)" = x86_64 ] || die "the toolchain download is for x86_64 hosts; get one for $(uname -m) from developer.arm.com"
			echo "*** Downloading the Arm GNU toolchain $TC_VER"
			mkdir -p "$(dirname "$TOOLCHAIN_DIR")"
			f=arm-gnu-toolchain-$TC_VER-x86_64-aarch64-none-elf.tar.xz
			(cd "$(dirname "$TOOLCHAIN_DIR")" \
			 && wget -q --show-progress "https://developer.arm.com/-/media/Files/downloads/gnu/$TC_VER/binrel/$f" \
			 && tar xf "$f" && rm "$f") || die "the toolchain download failed"
		else
			die "aarch64-none-elf-gcc not found: rerun with --fetch-toolchain, put it on PATH, or set TOOLCHAIN_DIR"
		fi
	fi

	# The submodules (circle-stdlib, Synth_Dexed, LuaJIT, CMSIS)
	if [ ! -f circle-stdlib/configure ] || [ ! -f LuaJIT/src/lj_def.h ] || [ ! -d Synth_Dexed/src ]; then
		echo "*** Fetching the submodules"
		bash ./submod.sh >/dev/null 2>&1 || die "./submod.sh failed (run it by hand to see why)"
	fi
fi

FAILED=()

if [ $HOST = 1 ]; then
	echo "*** Host tests: the effects, the operator waves, the ANSI picture converter, HDMI's drift resampler, the settings defaults"
	log=$(mktemp)
	# DIR, or DIR/NAME where the script is not DIR/DIR-test.sh
	for t in reverb delay chorus eq stereo compressor phase controls tgqueue waves tx81z logwaves ansi sound/drift; do
		dir=${t%/*} name=${t#*/}
		if bash "tests/host/$dir/$name-test.sh" > "$log" 2>&1; then
			echo "host $dir: passed"
		else
			echo "host $dir: FAILED"
			grep -v "^ok:" "$log" | tail -20 | sed 's/^/  /'
			FAILED+=("host-$dir")
		fi
	done
	if bash tests/host/config-defaults.sh > "$log" 2>&1; then
		echo "host config-defaults: passed"
	else
		echo "host config-defaults: FAILED"
		tail -20 "$log" | sed 's/^/  /'
		FAILED+=("host-config-defaults")
	fi
	rm -f "$log"
fi

if [ $BUILD = 1 ]; then
	echo "*** Building the QEMU kernel (the first build takes several minutes)"
	mkdir -p qemu/out
	if ! bash qemu/build.sh $FULL > qemu/out/build.log 2>&1; then
		grep -i -m 10 "error" qemu/out/build.log
		die "the build failed: see qemu/out/build.log"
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
