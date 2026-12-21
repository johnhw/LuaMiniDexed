# notes/toolchain.sh: sourced by the build scripts (qemu/build.sh,
# tests/test.sh, notes/build-hw-all.sh, notes/make-hw-sd.sh,
# tools/package-release.sh, tools/stage-card.sh): where the Arm GNU
# toolchains are (notes/build.md, Toolchains).
#
#   TC_VERSION           the toolchains' version, CI's too (keep
#                        .github/workflows/build.yml's the same)
#   TOOLCHAIN_DIR        the folder that holds them, each in the folder its
#                        archive unpacks to (arm-gnu-toolchain-VERSION-
#                        HOST-TARGET); default ~/toolchains. (A folder with
#                        bin/TARGET-gcc in it is taken as that toolchain.)
#   toolchain_name T     the folder name of toolchain T (aarch64-none-elf
#                        or arm-none-eabi), as its archive unpacks
#   use_toolchain T      puts T's bin/ first on PATH, if it is there (else
#                        the one on PATH is used); status 1 if no T-gcc

TC_VERSION=13.3.rel1
: "${TOOLCHAIN_DIR:=$HOME/toolchains}"

toolchain_name() {
	echo "arm-gnu-toolchain-$TC_VERSION-$(uname -m)-$1"
}

use_toolchain() {
	local bin=$TOOLCHAIN_DIR/$(toolchain_name "$1")/bin
	[ -x "$TOOLCHAIN_DIR/bin/$1-gcc" ] && bin=$TOOLCHAIN_DIR/bin
	[ -d "$bin" ] && PATH=$bin:$PATH
	command -v "$1-gcc" >/dev/null 2>&1
}
