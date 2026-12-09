# Phase H2: the menu cases (menu-body.cmd) with Lua running the synthesizer
# (synth.lua holds the TG and global state; all MIDI, the UI, the menus and
# the performances in Lua). Every state change is compared with C++'s copy.
synth verify on
synth on
run cmd/menu-body.cmd
synth check
quit 0
