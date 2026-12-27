#!/bin/bash
#
# The circle-stdlib that git records, which GitHub shows and `git clone --recursive` fetches, is the one that
# tools/submod.sh checks out and all is built with. (Circle inside it is submod.sh's alone.) And what submod.sh
# reads first can be read in a fresh clone, which has nothing in circle-stdlib yet.
#
# Usage: tests/host/submodules.sh
#
cd "$(dirname "$0")/../.." || exit 1
git rev-parse --git-dir > /dev/null 2>&1 || { echo "submodules: not a git clone, nothing to compare"; exit 77; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/circle-stdlib"
(cd "$T" && bash -ec '. "$1"' - "$OLDPWD/tools/circle-build.sh") ||
	{ echo "FAILED: tools/circle-build.sh ends in a fresh clone, and tools/submod.sh with it"; exit 1; }
Recorded=$(git ls-files -s circle-stdlib | awk '$1 == 160000 {print $2}')
Built=$(sed -n 's/^CircleStdlib=\([0-9a-f]\{40\}\).*/\1/p' tools/submod.sh)
if [ -z "$Built" ] || [ "$Recorded" != "$Built" ]; then
	echo "FAILED: git records circle-stdlib ${Recorded:-(none)}, tools/submod.sh has ${Built:-(none)}. To record submod.sh's:"
	echo "        git update-index --cacheinfo 160000,${Built:-COMMIT},circle-stdlib"
	exit 1
fi
echo "submodules: circle-stdlib is recorded as it is built, ${Built:0:7}"
