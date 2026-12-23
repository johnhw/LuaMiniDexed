#!/bin/bash
#
# Host test of tools/deploy.py and of what the hardware scripts do with the
# card's own files, against a small FTP server on this machine that answers
# as MiniDexed's does (src/net/ftpworker.cpp): a server still busy with the
# last session (421), a file that is not there (450), a transfer that
# fails. A file of the card that could not be fetched must never be taken
# for missing: the scripts would delete it, not put it back.
#
# Usage: tests/host/deploy/deploy-test.sh
#
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
timeout 120 python3 "$HERE/deploy-test.py" "$WORK"
