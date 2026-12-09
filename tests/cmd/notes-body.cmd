# Note on/off cases, run by notes.cmd (C++ plays them) and notes-lua.cmd
# (Lua plays them): the synth trace lines must be the same.
trace synth on
# channels: TG1 ch 1, TG2 and TG3 ch 2, TG4 ch 16 (TX816 SysEx, played by C++)
midi f0 43 10 04 01 00 f7
midi f0 43 11 04 01 01 f7
midi f0 43 12 04 01 01 f7
midi f0 43 13 04 01 0f f7
midi 90 3c 64
midi 80 3c 40
midi 91 40 7f
midi 91 40 00
midi 9f 00 01
midi 8f 00 00
midi 92 30 50
midi 82 30 50
# a 2-byte note, a velocity above 127 and a note number above 127
midi 90 3c
midi 90 3c 80
midi 90 ff 40
midi 80 ff 40
# other messages are still C++'s
midi b1 07 50
midi e0 00 40
midi 90 3e 64
midi 90 3e 00
wait 100
trace all off
