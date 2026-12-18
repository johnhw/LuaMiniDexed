# Smoke test for the serial console (notes/design.md):
# MIDI injected here goes through the Lua event queue to midi.lua, which
# makes the synthesizer calls (traced).
echo smoke test start
trace synth on
trace midi on
trace event on
midi 90 3c 64
midi 80 3c 00
# (the key up applied before the channel change below: else the TG still holds
# the note as far as it knows, and the change releases it: a race)
wait 50
midi b0 07 50
midi e0 00 50
midi f0 43 10 04 01 05 f7
lua 1 + 2
lua require("lfs").attributes("SD:/minidexed.lua")
wait 200
stats
trace all off
echo smoke test end
quit 0
