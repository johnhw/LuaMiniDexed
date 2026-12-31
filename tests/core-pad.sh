# core-pad.sh: what the core pad has of its own (src/cores/pad): waves made in steps while the TG plays on,
# from files on the card and from shapes, and shared. Run by tests/run-core.sh, with its kernel.
#
D=$OUT/core-pad
rm -f "$D"/*.wav
mkdir -p "$D"
python3 -I - "$D" <<'E2'
import array, math, sys, wave
def write(name, hz, seconds, rate=44100):
    w = wave.open(sys.argv[1] + "/" + name, "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(rate)
    w.writeframes(array.array("h", (int(9000 * sum(math.sin(2 * math.pi * n * hz * i / rate) / n for n in range(1, 9)))
                                    for i in range(int(seconds * rate)))).tobytes()); w.close()
write("low_string.wav", 110, 2)
write("reed.wav", 311, 1)
write("cycle.wav", 100, 0.01)
E2
echo "not a sound at all" > "$D/text.wav"
cat > "$D/performance.lua" <<'E2'
return { tg = {
  { channel = 1, core = { pad = { voice_data = { name = "Mine", wave = { file = "low_string.wav", bandwidth = 30 }, level = -3 } } } },
  { channel = 2, core = { pad = { voice = 3 } } },
  { channel = 3, core = { pad = { voice_data = { name = "Gone", wave = { file = "not there.wav" } } } } },
  { channel = 4, core = { pad = { voice = 3 } } },
  { channel = 5, core = { pad = { voice_data = { name = "No sound", wave = { file = "text.wav" } } } } },
} }
E2
card
mmd -D s -i "$OUT/sd.img" ::/samples ::/samples/more_of_it
mcopy -o -i "$OUT/sd.img" "$D/low_string.wav" "$D/text.wav" ::/samples/
mcopy -o -i "$OUT/sd.img" "$D/reed.wav" "$D/cycle.wav" ::/samples/more_of_it/
mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
mcopy -o -i "$OUT/sd.img" "$TESTS/core-pad.lua" ::/lua/padtest.lua
cat > "$D/own.cmd" <<'E2'
wait until 9000 require("main").settled
lua T = require "padtest"
wait until 20000 T.ready()
lua T.boot()
wait 400
lua T.change()
wait until 9000 T.ready()
wait 300
lua T.changed()
lua T.passed()
wait until 9000 T.ready()
lua T.menus()
lua T.saved()
lua T.routes()
midi 90 3c 64
wait 1500
lua T.unpressed()
midi a0 3c 7f
wait 400
lua N = require("native") N.md_tg_peak(1)
wait 300
lua T.pressed()
midi 80 3c 00
lua T.all()
wait until 30000 T.ready()
lua T.notes()
wait 500
lua T.playing()
lua T.other()
wait 1500
wait until 20000 T.ready()
lua T.its()
reset
wait 300
lua T = require "padtest"
wait until 20000 T.ready()
lua T.again()
quit 0
E2
"$TESTS/run-qemu.sh" -t 160 "$D/own.cmd" > "$D/own.out" 2>&1 || { STATUS=1; tail -5 "$D/own.out"; }
L=$OUT/own.log
check "pad: the card's banks" "$L" "BANKS	Pads|Samples|more of it	low string	cycle"
check "pad: a file that is no sound, said" "$L" "SAID	text.wav: it is no WAV file"
check "pad: one that is not there" "$L" "SAID	not there.wav: it is not on the card"
check "pad: a file's pitch; a shape's; in place of one gone, the kernel's" "$L" "BOOT	true	110	Mine	true	true	Gone"
check "pad: the same wave made once" "$L" "SHARED	true	true"
check "pad: a changed one is made while the old one plays" "$L" "CHANGE	true	true	true	true"
check "pad: then it is there, a note going on" "$L" "CHANGED	true	true	-3"
check "pad: a knob that goes on" "$L" "PASSED	true"
check "pad: the file in the menu" "$L" "MENU	true	TG1|File|low string"
check "pad: its root" "$L" "ROOT	TG1|Root|Found"
check "pad: the shape" "$L" "SHAPE	TG1|Shape|Saw"
for LINE in "Source.EG 1" "By.Off" "Target.Filter Cutoff" "Depth.54 semitones"; do
	check "pad: a route in the menus: ${LINE%%.*}" "$L" "ROUTE	TG1 Route 1.$LINE"
done
check "pad: its depth in its target's unit" "$L" "ROUTE2	TG1 Route 2.Depth.7\\.5 cents"
check "pad: a route in a file" "$L" "ROUTEFILE	aftertouch	nil	fine	7.5"
check "pad: an LFO in time with the tempo" "$L" "SYNC	TG1 LFO 2.Sync.1/8 dotted	1/8d"
check "pad: one key pressed, over MIDI" "$L" "PRESSED	true	true"
check "pad: saved by name, the one gone too" "$L" "SAVED	low_string.wav	60	true	not there.wav"
check "pad: every TG with a wave" "$L" "NOTES	true	true"
check "pad: another performance: the kernel's wave until its own is there" "$L" "OTHER	true	Mine	true	true	-3"
check "pad: and then that" "$L" "ITS	true	false"
check "pad: after a full reset" "$L" "AGAIN	true	Mine"
