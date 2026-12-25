#!/bin/bash
#
# Fetch the submodules at the commits MiniDexed is built with.
#
# Usage: tools/submod.sh
#
set -ex
cd "$(dirname "$0")/.."

# Update top-level modules as a baseline
git submodule update --init --recursive -f

# Use a fixed version of circle-stdlib, then re-update
cd circle-stdlib/
git checkout -f --recurse-submodules v17.2
cd -

# and of Circle
cd circle-stdlib/libs/circle
git checkout -f --recurse-submodules b42d060
cd -

# (the checkouts took MiniDexed's patches off: the next build applies them)
. tools/circle-build.sh
circle_forget
