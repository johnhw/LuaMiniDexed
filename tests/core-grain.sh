# core-grain.sh: what the core grain has of its own (src/cores/grain): sounds read from the card in steps while the TG plays on, computed ones,
# and shared; and a script's own grains. Run by tests/run-core.sh, with its kernel.
#
D=$OUT/core-grain
rm -rf "$D"
mkdir -p "$D"
python3 -I - "$D" <<'E2'
import array, math, sys, wave
def write(name, channels, seconds, rate=44100):
    w = wave.open(sys.argv[1] + "/" + name, "wb"); w.setnchannels(channels); w.setsampwidth(2); w.setframerate(rate)
    w.writeframes(array.array("h", (int(9000 * math.sin(2 * math.pi * 220 * (c + 1) * i / rate))
                                    for i in range(int(seconds * rate)) for c in range(channels))).tobytes()); w.close()
write("a_long_note.wav", 1, 4)
write("stereo.wav", 2, 2)
E2
echo "not a sound at all" > "$D/text.wav"
cat > "$D/performance.lua" <<'E2'
return { tg = {
  { channel = 1, core = { grain = { voice_data = { name = "Mine", sound = { file = "a_long_note.wav" }, grain = { rate = 33 } } } } },
  { channel = 2, core = { grain = { voice = 3 } } },
  { channel = 3, core = { grain = { voice_data = { name = "Gone", sound = { file = "not there.wav" } } } } },
  { channel = 4, core = { grain = { voice = 4 } } },
  { channel = 5, core = { grain = { voice_data = { name = "No sound", sound = { file = "text.wav" } } } } },
} }
E2
card
mmd -D s -i "$OUT/sd.img" ::/samples ::/samples/more_of_it
mcopy -o -i "$OUT/sd.img" "$D/a_long_note.wav" "$D/text.wav" ::/samples/
mcopy -o -i "$OUT/sd.img" "$D/stereo.wav" ::/samples/more_of_it/
mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
mcopy -o -i "$OUT/sd.img" "$TESTS/core-grain.lua" ::/lua/graintest.lua
cat > "$D/own.cmd" <<'E2'
wait until 9000 require("main").settled
lua T = require "graintest"
wait until 20000 T.ready()
lua T.boot()
lua T.change()
wait until 9000 T.ready()
wait 400
lua T.changed()
lua T.menus()
lua T.saved()
wait until 9000 T.quiet()
lua T.taken()
wait until 9000 T.quiet()
lua T.live()
wait until 9000 T.ready()
lua T.live_notes()
wait until 9000 T.quiet()
lua T.single()
wait until 9000 T.quiet()
lua T.notes()
wait 800
lua T.playing()
quit 0
E2
"$TESTS/run-qemu.sh" -t 160 "$D/own.cmd" > "$D/own.out" 2>&1 || { STATUS=1; tail -5 "$D/own.out"; }
L=$OUT/own.log
check "grain: the card's banks" "$L" "BANKS	Clouds[|]Samples[|]more of it	a long note	stereo"
check "grain: a file that is no sound, said" "$L" "SAID	text.wav: it is no WAV file"
check "grain: one that is not there" "$L" "SAID	not there.wav"
check "grain: a file; in place of one gone, the kernel's" "$L" "BOOT	176400	Mine	true	Gone"
check "grain: a computed sound, made once" "$L" "SHARED	true	true	192000"
check "grain: while a file is read the old one plays" "$L" "CHANGE	true	true	true"
check "grain: then it is there, a note going on" "$L" "CHANGED	true	88200	true	true"
check "grain: the file in the menu" "$L" "MENU	true	TG1[|]File[|]stereo"
check "grain: its root" "$L" "ROOT	TG1[|]Root[|]Its Own"
check "grain: the scan" "$L" "SCAN	TG1[|]Scan[|]0%"
check "grain: saved by name, the one gone too" "$L" "SAVED	more_of_it/stereo.wav	33	not there.wav"
check "grain: a script's own" "$L" "SINGLE	true	true	2"
check "grain: and what it may not say" "$L" "WRONG	nil	size: a number"
check "grain: nor ask of no TG" "$L" "WRONG2	nil"
check "grain: no more than there may be" "$L" "MOST	[0-9]"
check "grain: another TG's sound, turned down; frozen; over" "$L" "LIVE	true	true	true	true	Cloud of TG 1"
check "grain: taken from another performance with its TG; one whose TG stays behind" "$L" "TAKEN	true	6	7"
check "grain: which, in the menu" "$L" "LIVETG	TG5[|]TG[|]TG4"
check "grain: every TG, all its notes" "$L" "NOTES	true	false"
