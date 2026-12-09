# Phase H1: the MIDI dispatch cases of midi-cpp.cmd, handled by Lua, with
# Lua owning the performances (lua/performance.lua; Lua's menus too)
route * on
perf on
run cmd/midi-body.cmd
quit 0
