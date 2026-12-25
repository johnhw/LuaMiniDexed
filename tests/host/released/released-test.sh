#!/bin/bash
#
# What a performance's file may have, against the record of the releases (record.lua):
# nothing that would lose or change what someone saved (tools/released.lua). And
# that the comparison finds what it should (released-test.lua). On the host, with the
# host LuaJIT ($LUAJIT).
#
# Usage: tests/host/released/released-test.sh
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
. "$REPO/tests/host/luajit.sh"
"$LUAJIT" "$REPO/tools/released.lua" "$REPO" || exit 1
"$LUAJIT" "$HERE/released-test.lua" "$REPO"
