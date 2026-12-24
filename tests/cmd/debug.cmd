# The demo (debug.demo, set by tests/run-debug.sh) plays; a note on stops
# it (C#: a note the scale does not have). Then the log levels.
trace synth on
wait 2500
midi 90 3d 64
wait 600
midi 80 3d 00
wait 200
trace all off
log warning
echo hidden-at-warning
log off
echo hidden-at-off
log debug
echo shown-at-debug
demo on 17
demo on 2 100
wait 350
demo off
quit 0
