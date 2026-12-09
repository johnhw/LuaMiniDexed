# Phase H2: the MIDI dispatch cases of midi-cpp.cmd with Lua running the
# synthesizer (synth.lua). Every state change is compared with C++'s copy.
synth verify on
synth on
run cmd/midi-body.cmd
synth check
quit 0
