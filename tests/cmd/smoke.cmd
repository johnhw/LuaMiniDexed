# Smoke test for the serial console (phase A of notes/lua-plan.md):
# MIDI injected here goes through the C++ MIDI handler, which traces the
# synthesizer calls, and is copied to the Lua event queue.
echo smoke test start
trace synth on
trace midi on
trace event on
midi 90 3c 64
midi 80 3c 00
midi b0 07 50
midi e0 00 50
midi f0 43 10 04 01 05 f7
lua 1 + 2
lua require("lfs").attributes("SD:/minidexed.ini")
wait 200
stats
trace all off
echo smoke test end
quit 0
