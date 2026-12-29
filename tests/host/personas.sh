#!/bin/bash
#
# Host test of tests/personas (the review itself is agents' work: tests/test.sh ui): the notes on the personas and their
# walks still have the form that run.py reads, and none is lost: as many as the notes have headings.
#
. "$(dirname "$0")/lib.sh"
said=$(python3 "$REPO/tests/personas/run.py" --check) || { echo "FAILED: $said"; exit 1; }
want="$(grep -cE '^### P[0-9]+ ' "$REPO/notes/design/personas.md") personas, $(grep -cE '^### P[0-9]+\.S[0-9]+ ' "$REPO/notes/design/scenarios.md") walks"
[ "$said" = "$want" ] || { echo "FAILED: run.py reads $said; the notes have $want"; exit 1; }
