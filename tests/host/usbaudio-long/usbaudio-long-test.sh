#!/bin/bash
# The host test usbaudio's long form: an hour's sound counted at each rate and for each kind of interface, and many more
# of the scenes with chance in them. Some 15 minutes of a processor: medium (tests/tranches.txt)
exec "$(dirname "$0")/../usbaudio/usbaudio-test.sh" long "$@"
