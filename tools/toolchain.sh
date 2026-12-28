# tools/toolchain.sh: sourced by the build scripts (qemu/build.sh,
# tests/test.sh, tools/build-hw-all.sh, tools/make-hw-sd.sh,
# tools/stage-card.sh) and by CI (.github/workflows/build.yml): where the
# Arm GNU toolchains are (notes/build.md, Toolchains).
#
#   TC_VERSION           the toolchains' version, CI's too
#   TOOLCHAIN_DIR        the folder that holds them, each in the folder its
#                        archive unpacks to (arm-gnu-toolchain-VERSION-
#                        HOST-TARGET); default ~/toolchains. (A folder with
#                        bin/TARGET-gcc in it is taken as that toolchain.)
#   toolchain_name T     the folder name of toolchain T (aarch64-none-elf
#                        or arm-none-eabi), as its archive unpacks
#   use_toolchain T      puts T's bin/ first on PATH, if it is there (else
#                        the one on PATH is used); status 1 if no T-gcc
#   fetch_toolchain T    downloads T into TOOLCHAIN_DIR (about 150 MB); status 1 if it cannot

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

fetch_toolchain() {
	local f
	f=$(toolchain_name "$1").tar.xz
	[ "$(uname -m)" = x86_64 ] || { echo "the toolchain download is for x86_64 hosts; get one for $(uname -m) from developer.arm.com" >&2; return 1; }
	mkdir -p "$TOOLCHAIN_DIR" &&
	(cd "$TOOLCHAIN_DIR" || exit 1
	 # (a download that stalls is begun again where it stopped: one hung for 20 minutes with wget, 28 December 2026)
	 local i
	 for i in 1 2 3 4 5 6; do
		curl -sSfL -C - --retry 3 --speed-limit 20000 --speed-time 30 -o "$f" \
			"https://developer.arm.com/-/media/Files/downloads/gnu/$TC_VERSION/binrel/$f" && break
		echo "fetch_toolchain: $1 stalled or failed; again ($i)" >&2
	 done
	 tar xf "$f" && rm "$f")
}
