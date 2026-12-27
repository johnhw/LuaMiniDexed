#!/bin/bash
#
# Checks lua/mdns.lua on the host, the natives stubbed: the messages it sends
# (those of the C++ publisher it replaced, frozen in mdns-messages.txt, but
# for a service without a text, which has one empty string now), what a message says about a name (the mDNS name's
# conflicts, NET-8), 60000 damaged messages, and when it probes, announces,
# answers and says goodbye. With the host LuaJIT ($LUAJIT). Exit status 0 if
# all pass.
#
# Usage: tests/host/mdns.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$HOST/mdns.lua" "$REPO"
