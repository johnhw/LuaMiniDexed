wait 1500
trace gpio on
echo -- an error: lit for 500 ms
lua require("fault").report("test", "an error for the fault LED")
wait 300
echo -- (still lit)
wait 500
echo -- a hook that fails
lua require("hooks").on("midi.in", function() error("a failing hook") end)
midi 90 3c 40
wait 800
echo -- a safe reset: blinks
reset safe
# the console reads this wait before the reset, and it is lost
wait 10
wait 2000
echo -- a reset: off
reset
# the console reads this wait before the reset, and it is lost
wait 10
wait 1500
trace gpio off
quit 0
