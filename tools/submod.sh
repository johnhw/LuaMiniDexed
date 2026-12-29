#!/bin/bash
#
# Fetch the submodules at the commits MiniDexed is built with: those the
# repository records, but for circle-stdlib and its Circle, which are here
# (a circle-stdlib of its own release may have an older Circle than is wanted).
# Of theirs only those that are built: not mbed TLS, LVGL, or what is for
# circle-stdlib's tests. Nor NimBLE, which only a kernel made with BLE=1 has
# (.gitmodules says so to git as well).
#
# Usage: tools/submod.sh
#   SUBMOD_DEPTH=1   only that many commits of each, where one is not here
#                    yet (a CI's machine: quicker, and less to go wrong)
#   BLE=1            NimBLE too, for Bluetooth (src/ble/README.md)
#
# Each commit is given whole and fetched by itself, so a shallow clone
# without its tag or branch does too. What a server refuses or cuts off is
# tried again, a few times.
#
set -ex
cd "$(dirname "$0")/.."

# (circle-stdlib's is recorded by git too, for who looks or clones without this script: tests/host/submodules.sh
# fails, and says how, if only one of them is moved)
CircleStdlib=4fbab627a86f2bfba1697c1b4d3f310c48be27aa	# v21
Circle=7a81e1b480fe7d19fc1fc695b89bff0a0848f44b		# Step51.1.1

again() {
	local wait
	for wait in 5 20 60; do
		"$@" && return
		echo "submod.sh: failed; again in $wait s: $*" >&2
		sleep $wait
	done
	"$@"
}

# The submodules of the repository at $1, as it records them (all, or those named)
submodules() {
	again git -C "$1" submodule update --init -f ${SUBMOD_DEPTH:+--depth "$SUBMOD_DEPTH"} -- "${@:2}"
}

# The repository at $1 at commit $2
pin() {
	git -C "$1" cat-file -e "$2^{commit}" 2> /dev/null ||
		again git -C "$1" fetch ${SUBMOD_DEPTH:+--depth "$SUBMOD_DEPTH"} origin "$2"
	git -C "$1" checkout -q -f "$2"
}

# (the checkouts take MiniDexed's patches off, so before them, as a fetch may
# fail: the next build applies them and is a whole one)
. tools/circle-build.sh
[ ! -e circle-stdlib/.git ] || circle_forget

submodules .
[ "$BLE" != 1 ] || again git submodule update --init -f --checkout ${SUBMOD_DEPTH:+--depth "$SUBMOD_DEPTH"} -- src/ble/upstream
pin circle-stdlib $CircleStdlib
submodules circle-stdlib libs/circle libs/circle-newlib
pin circle-stdlib/libs/circle $Circle
submodules circle-stdlib/libs/circle addon/wlan/hostap

# (they went into the synth cores' folders, the DX7's engine as our own code; git leaves the old checkouts)
for old in Synth_Dexed reSID TinySoundFont src/cores/dexed/upstream; do
	[ ! -e $old/.git ] || echo "submod.sh: $old/ is not used any more: it can be deleted" >&2
done
