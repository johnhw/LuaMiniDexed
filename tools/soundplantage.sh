#!/bin/bash
#
# The performances of https://github.com/Banana71/Soundplantage, which a release's card has, and the tests' too:
# fetched once, at the commit that the tests' frozen outputs were made with. Prints their folder.
#
# Usage: DIR=$(tools/soundplantage.sh)
#   SOUNDPLANTAGE  the folder: where they are, or are put (default: ~/build/Soundplantage)
#
set -e
Commit=f75db320ccf2ab213cf5cf6fff026843b1ea3cfe	# (another: look at the tests that then differ, and freeze them)
DIR=${SOUNDPLANTAGE:-$HOME/build/Soundplantage}
if [ ! -d "$DIR/performance" ]; then
	echo "soundplantage.sh: fetching Soundplantage's performances into $DIR" >&2
	{ git init -q "$DIR" && git -C "$DIR" fetch -q --depth 1 https://github.com/Banana71/Soundplantage "$Commit" &&
		git -C "$DIR" checkout -q FETCH_HEAD; } ||
		{ echo "soundplantage.sh: they could not be fetched from GitHub" >&2; exit 1; }
fi
echo "$DIR"
