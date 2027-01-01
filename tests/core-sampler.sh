# core-sampler.sh: what the core sampler is the first to have (src/cores/sampler): voice banks
# from files on the card (soundfonts; WAV files: one, and a folder of them), voices that name one, and that file got ready in steps while the TG
# plays on (lua/prepare.lua); stereo TGs. Run by tests/run-core.sh, with its kernel.
#
SF2=$REPO/src/cores/sampler/upstream/examples/florestan-subset.sf2
D=$OUT/core-sampler
mkdir -p "$D"
cat > "$D/performance.lua" <<'EOF2'
return { tg = {
  { channel = 1, core = { sampler = { bank = 2, voice = 1, voice_data = { name = "Mine", font = { file = "Small_Set.sf2", program = 40 }, level = -3 } } } },
  { channel = 2, core = { sampler = { voice = 5 } } },
  { channel = 3, core = { sampler = { voice_data = { name = "Gone", font = { file = "not there.sf2", program = 73 } } } } },
} }
EOF2
head -c 300000 "$SF2" > "$D/half.sf2"
echo "not a soundfont at all" > "$D/text.sf2"
card
mmd -D s -i "$OUT/sd.img" ::/soundfonts ::/soundfonts/more
mcopy -o -i "$OUT/sd.img" "$SF2" "::/soundfonts/Small_Set.sf2"
mcopy -o -i "$OUT/sd.img" "$SF2" "::/soundfonts/more/again.sf2"
mcopy -o -i "$OUT/sd.img" "$D/half.sf2" "$D/text.sf2" ::/soundfonts/
mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
python3 -I "$TESTS/host/sampler/waves.py" "$D/waves"
mmd -D s -i "$OUT/sd.img" ::/samples ::/samples/kit ::/samples/tuned 2> /dev/null
mcopy -o -i "$OUT/sd.img" "$D/waves/form24.wav" "$D/waves/steps.wav" "$D/waves/text.wav" ::/samples/
mcopy -o -i "$OUT/sd.img" "$D/waves/kit/"*.wav ::/samples/kit/
mcopy -o -i "$OUT/sd.img" "$D/waves/tuned/"*.wav ::/samples/tuned/
mmd -D s -i "$OUT/sd.img" ::/soundfonts/rig ::/soundfonts/rig/waves 2> /dev/null
printf '<control> default_path=waves\\\n<group> key=c4 seq_length=2\n<region> sample=kick.wav\n<region> sample=SNARE.wav seq_position=2 lfo01_freq=3\n' > "$D/Round Robin.sfz"
mcopy -o -i "$OUT/sd.img" "$D/Round Robin.sfz" ::/soundfonts/rig/
mcopy -o -i "$OUT/sd.img" "$D/waves/kit/1 kick.wav" ::/soundfonts/rig/waves/kick.wav
mcopy -o -i "$OUT/sd.img" "$D/waves/kit/2 snare.wav" ::/soundfonts/rig/waves/snare.wav
mcopy -o -i "$OUT/sd.img" "$TESTS/core-sampler.lua" ::/lua/samplertest.lua
cat > "$D/own.cmd" <<'EOF2'
wait until 9000 require("main").settled
lua T = require "samplertest"
wait until 9000 T.ready()
lua T.boot()
wait 200
lua T.load()
wait until 9000 T.ready()
wait 50
lua T.loaded()
wait until 9000 T.ready()
wait 1500
lua T.kept()
lua T.menus()
wait until 9000 T.ready()
lua T.steps()
wait until 9000 T.ready()
lua T.saved()
lua T.passed()
wait until 9000 T.ready()
lua T.opened()
lua T.all()
wait until 9000 T.ready()
lua T.notes()
wait 500
lua T.playing()
wait 300
lua T.quiet()
lua T.pans(64, 0)
wait 700
lua T.pans(0, 0)
wait 700
lua T.pans(127, 1)
wait 700
lua T.record_save()
wait until 9000 require("record").status().state == "saved"
lua T.sfz()
wait until 9000 T.ready()
lua T.sfz_ready()
wait 100
lua T.sfz_heard()
lua T.waves()
wait until 9000 T.ready()
lua T.kit()
wait 300
lua T.kit_heard()
wait until 9000 T.ready()
lua T.turned()
wait until 9000 T.ready()
lua T.take()
wait until 9000 T.ready()
lua T.taken()
wait 200
lua T.take_heard()
reset
wait 300
lua T = require "samplertest"
wait until 9000 T.ready()
lua T.again()
quit 0
EOF2
"$TESTS/run-qemu.sh" -t 120 "$D/own.cmd" > "$D/own.out" 2>&1 || { STATUS=1; tail -5 "$D/own.out"; }
L=$OUT/own.log
check "sampler: the card's banks" "$L" "BANKS	Built-in[|]again[|]Small Set[|]SFZ[|]Kits[|]Samples	Piano	true"
check "sampler: half a file, said" "$L" "SAID	half.sf2: a part of it is missing"
check "sampler: one that is no soundfont" "$L" "SAID	text.sf2: no soundfont"
check "sampler: one that is not there" "$L" "SAID	not there.sf2: it is not on the card"
check "sampler: a performance's, and in place of one gone, the kernel's" "$L" "BOOT	1:40	Mine	0:24	0:72	Gone"
check "sampler: while it is read the old one plays" "$L" "LOAD	true	0	Piano	2"
check "sampler: then the new, a note going on" "$L" "LOADED	true	true	true"
check "sampler: shared" "$L" "SHARED	false	true"
check "sampler: its memory given back" "$L" "GIVENBACK	true"
check "sampler: a preset by its name" "$L" "PRESET	true	TG2[|]Preset[|]3 Piano"
check "sampler: the files in the menu" "$L" "FILE	TG2[|]File[|]again	TG2[|]File[|]Small Set	true"
check "sampler: the kernel's at once" "$L" "BUILTIN	TG2[|]File[|]Built-in	false	0:0"
check "sampler: undone" "$L" "UNDONE	true	more/again.sf2"
check "sampler: voices stepped over the gaps" "$L" "STEP	2	3	Piano"
check "sampler: a program that is not there" "$L" "NEAREST	39	"
check "sampler: saved by name, the one gone too" "$L" "SAVED	more/again.sf2	not there.sf2	73	Gone"
check "sampler: one passed over is not read" "$L" "PASSED	true	1	true"
check "sampler: every TG, all its notes" "$L" "NOTES	[0-9]*	16	true	true	0"
check "sampler: silenced" "$L" "QUIET	0	0"
check "sampler: an SFZ file, its voice" "$L" "SFZ	Round Robin	soundfonts/rig/Round Robin.sfz"
check "sampler: its samples, whatever the case, and what it has more" "$L" "SFZREADY	true	Round Robin.sfz: not played here: lfoN_freq"
check "sampler: it is heard" "$L" "SFZHEARD	true"
check "sampler: WAV files: the kits and the samples" "$L" "WAVES	kit	tuned	form24	steps"
check "sampler: a kit, of which a file is none: said" "$L" "KIT	true	0 broken.wav: a part of it is missing"
check "sampler: its drum sounds, and a WAV file's voice" "$L" "KITHEARD	true	true"
check "sampler: one that is no WAV file" "$L" "TEXT	true	samples/text.wav: it is no WAV file"
check "sampler: backwards is another" "$L" "TURNED	true	true"
check "sampler: what was just recorded" "$L" "TAKE	true	TG3[|]Last Take[|]Use sampler"
check "sampler: plays, its name in the voice, and undone" "$L" "TAKEN	true	recordings/sampler.wav	true"
check "sampler: the voice is named after it, and the display says so" "$L" "TAKENAME	Take sampler	Taken"
check "sampler: and is heard" "$L" "TAKEHEARD	true	samples/form24.wav"
check "sampler: after a full reset" "$L" "AGAIN	true	Mine	true	again"
rm -f "$D/sampler.wav"
mcopy -n -i "$OUT/sd.img" ::/recordings/sampler.wav "$D/sampler.wav" 2> /dev/null
python3 -I - "$D/sampler.wav" > "$D/pans.txt" 2>&1 <<'EOF2'
import array, re, sys, wave
w = wave.open(sys.argv[1])
x = array.array("h", w.readframes(w.getnframes()))
n, out = w.getframerate() // 20, ""
for i in range(0, len(x) - 2 * n, 2 * n):              # (each 50 ms: B both, L, R, - neither. A pan is a ramp: at most two have both)
    l, r = max(map(abs, x[i:i + 2 * n:2])), max(map(abs, x[i + 1:i + 2 * n:2]))
    same = x[i:i + 2 * n:2] == x[i + 1:i + 2 * n:2]
    out += "=" if same and l else "B" if l > 20 and r > 20 else "L" if l > 20 else "R" if r > 20 else "-"
print(out, bool(re.match("^[B-]*B.?L+.{0,2}R+", out)))
EOF2
check "sampler: recorded" "$L" "RECORDED	true"
check "sampler: both sides, not the same; the left's alone; the right's alone" "$D/pans.txt" "True"
