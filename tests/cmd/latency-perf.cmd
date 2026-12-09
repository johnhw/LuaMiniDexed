# Phase H1: latency.cmd with Lua owning the performances, so that loads and
# saves run in steps between which the notes are handled. Latency of note
# on/off played by Lua, from the (timer) IRQ that delivers the message to
# keydown/keyup. A kernel timer stands in for a USB MIDI device: one message
# every 10 ms (one timer tick).
route * on
perf on
# idle
latency reset
gen umidi1 10 300
wait 3500
echo latency idle
latency
# performance loads (Soundplantage bank 1) while notes play
latency reset
gen umidi1 10 300
wait 200
perf load 1
wait 600
perf load 2
wait 600
perf load 3
wait 600
perf load 0
wait 1500
echo latency during performance loads
latency
# performance saves while notes play
latency reset
gen umidi1 10 300
wait 200
perf save
wait 700
perf save
wait 700
perf save
wait 1800
echo latency during performance saves
latency
stats
perf stats
quit 0
