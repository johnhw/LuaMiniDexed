# The network goes down and comes back (forced link state, see "net link"
# in src/lua/console.lua), for tests/run-net.sh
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
# (the address is shown once the boot's problems have been, 6 s: the test card has some)
wait until 15000 require("native").md_net_running() == 0 or require("display").message_text() == "MiniDexed"
net
quit
