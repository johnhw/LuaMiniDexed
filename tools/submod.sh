#!/bin/bash
#
# Fetch the submodules at the commits MiniDexed is built with: those the
# repository records, but for circle-stdlib and its Circle, which are here
# (a circle-stdlib of its own release has an older Circle than is wanted).
#
# Usage: tools/submod.sh
#   SUBMOD_DEPTH=1   only that many commits of each, where one is not here
#                    yet (a CI's machine: quicker, and less to go wrong)
#
# Each commit is given whole and fetched by itself, so a shallow clone
# without its tag or branch does too. What a server refuses or cuts off is
# tried again, a few times.
#
set -ex
cd "$(dirname "$0")/.."

CircleStdlib=83efe0b460555910878476fdcdbccbc185c92408	# v17.2
Circle=b42d06049cd727e63d719af6d0cea4ebacf8e8e1

again() {
	local wait
	for wait in 5 20 60; do
		"$@" && return
		echo "submod.sh: failed; again in $wait s: $*" >&2
		sleep $wait
	done
	"$@"
}

# The submodules of the repository at $1, as it records them, and theirs
submodules() {
	again git -C "$1" submodule update --init --recursive -f ${SUBMOD_DEPTH:+--depth "$SUBMOD_DEPTH"}
}

# The repository at $1 at commit $2, and its submodules
pin() {
	git -C "$1" cat-file -e "$2^{commit}" 2> /dev/null ||
		again git -C "$1" fetch ${SUBMOD_DEPTH:+--depth "$SUBMOD_DEPTH"} origin "$2"
	git -C "$1" checkout -q -f "$2"
	submodules "$1"
}

# (the checkouts take MiniDexed's patches off, so before them, as a fetch may
# fail: the next build applies them and is a whole one)
. tools/circle-build.sh
[ ! -e circle-stdlib/.git ] || circle_forget

submodules .
pin circle-stdlib $CircleStdlib
pin circle-stdlib/libs/circle $Circle

# (they went into the synth cores' folders, the DX7's engine as our own code; git leaves the old checkouts)
for old in Synth_Dexed reSID TinySoundFont src/cores/dexed/upstream; do
	[ ! -e $old/.git ] || echo "submod.sh: $old/ is not used any more: it can be deleted" >&2
done
