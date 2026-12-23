#!/bin/bash
set -ex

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
. ./circle-build.sh
circle_forget
