# Phase I: the network goes down and comes back (forced link state, see
# "net link" in src/lua/console.lua); tests/run-net.sh compares the "net"
# trace lines of a C++ and a LuaSynth start.
wait 3000
net
net link down
wait 300
net link up
wait 300
net link down
wait 300
net link real
wait 300
net
quit
