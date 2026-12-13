# Event queue: 600 messages within one main-loop pass overflow the queue
# (512 entries, the last 64 kept for messages that end sound, which CCs
# 1 are not: 448 taken); the rest must be counted as dropped, then the queue works
# again. SysEx longer than 4 bytes uses the separate byte ring.
lua n = require "native"; ffi = require "ffi"; m = ffi.new("uint8_t[3]", 0xB0, 1, 0)
lua for i = 1, 600 do m[2] = i % 128; n.md_midi_inject("umidi1", m, 3, 0) end
wait 100
stats
midi f0 43 10 01 1b 05 f7
midi f0 7f 7f 04 01 00 40 f7
wait 100
trace event on
midi f0 43 10 01 1b 05 f7
wait 100
stats
quit 0
