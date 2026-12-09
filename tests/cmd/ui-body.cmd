# UI input cases (phase E), run by ui-cpp.cmd (C++ handles the buttons and
# encoder) and ui-lua*.cmd (Lua does); the trace lines must be the same.
trace menu on
trace synth on
# MIDI buttons as CCs (MIDIButton* = 46..56 by default): press and release
midi b0 2e 7f
wait 30
midi b0 2e 00
wait 30
midi b0 2f 7f
wait 30
midi b0 2f 00
wait 30
midi b0 30 7f
wait 30
midi b0 30 00
wait 30
midi b0 31 7f
wait 30
midi b0 31 00
wait 30
midi b0 32 7f
wait 30
midi b0 32 00
wait 30
midi b0 33 7f
wait 30
midi b0 33 00
wait 30
midi b0 34 40
wait 30
midi b0 34 3f
wait 30
midi b0 35 7f
wait 30
midi b0 35 00
wait 30
midi b0 36 7f
wait 30
midi b0 36 00
wait 30
midi b0 37 7f
wait 30
midi b0 37 00
wait 30
midi b0 38 7f
wait 30
midi b0 38 00
wait 30
# value 63 is not a press; another channel; a held button (no long press)
midi b0 2e 3f
wait 30
midi b5 2f 7f
wait 30
midi b5 2f 00
wait 30
midi b0 31 7f
wait 800
midi b0 31 00
wait 30
# MIDI buttons as notes (for MIDIButtonNotes=1 settings)
midi 91 3c 64
wait 30
midi 81 3c 00
wait 30
midi 91 3e 64
wait 30
midi 91 3e 00
wait 30
midi 91 40 64
wait 30
midi 81 40 40
wait 30
midi 90 41 64
wait 30
midi 80 41 00
wait 30
# the encoder: turn, press and turn, hold (no reboot below 120 s)
encoder cw
encoder cw
encoder ccw
encoder down
encoder cw
encoder ccw
encoder up
encoder ccw
encoder hold 5
wait 100
trace all off
