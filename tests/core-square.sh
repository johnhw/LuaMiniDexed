# core-square.sh: a core that is described by data (src/lua/synthcore.lua), in a kernel:
# the card's description and the user's settings, files of other versions and cores, and few notes.
# Run by tests/run-core.sh, with the core square's kernel.
#
D=$OUT/core-square
mkdir -p "$D"

# A card with this performance (on stdin), and nothing else of the last test's
fresh() {
	card
	cat > "$D/performance.lua"
	mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
	mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
	mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
}
play() {	# NAME: its commands on stdin
	{ echo 'wait until 9000 require("main").settled'; cat; echo 'quit 0'; } > "$D/$1.cmd"
	"$TESTS/run-qemu.sh" -t 90 "$D/$1.cmd" > "$D/$1.out" 2>&1 || { STATUS=1; tail -5 "$D/$1.out"; }
}
Problems='lua for _, p in ipairs(require("fault").problems) do print("SAID", p.text) end'

# The user's ways with the parameters: no code. A voice past their limit is as it is
fresh <<< 'return { tg = { { channel = 1, core = { square = { voice_data = { name = "Wide", width = 80 } } } } } }'
{ cat "$OUT/core-minidexed.lua"; cat <<'EOF2'; } > "$D/minidexed.lua"
synth.params = {
  width = { label = "Duty", init = 20, max = 60, step = 5 }, release = { hide = true },
  attack = { init = 500, colour = 1 }, wdith = { init = 3 },
}
EOF2
mcopy -o -i "$OUT/sd.img" "$D/minidexed.lua" ::/minidexed.lua
play mine <<EOF2
lua S = require "synth" T = require("targets").find("tg1.voice.width") print("MINE", require("menu.layout").range_of(T).name, T.max, T.from_cc(127), S.voice_get(1, "width"), require("performance").text():match("width = %d+"))
lua local has = {} for _, x in ipairs(require("menu.layout").Menus.edit_voice) do has[type(x) == "string" and x or 1] = true end print("SHOWN", has.release, has.attack)
lua print("INIT", S.voice_init(1), S.voice_get(1, "width"), S.voice_name(1))
$Problems
EOF2
check "square: the user's label and limit; the voice as it is" "$OUT/mine.log" "MINE	Duty	60	60	80	width = 80"
check "square: a parameter hidden" "$OUT/mine.log" "SHOWN	nil	true"
check "square: a new voice, the user's way" "$OUT/mine.log" "INIT	true	20	Init"
check "square: a wrong value said" "$OUT/mine.log" "SAID	attack.init: 500 is not a value of it"
check "square: a wrong field said" "$OUT/mine.log" "SAID	attack.colour: not one of"
check "square: no such parameter said" "$OUT/mine.log" "SAID	wdith: this synth has no such parameter"

# The description changed on the card, with no build
Own="$REPO/src/cores/square/lua/square.lua"
fresh <<< 'return { tg = { { channel = 1, core = { square = { voice = 2 } } } } }'
sed -e 's/label = "Width"/label = "Duty"/; s/{ name = "Pulse", width = 20 }/{ name = "Thin", width = 3 }/' "$Own" > "$D/core.lua"
mcopy -o -i "$OUT/sd.img" "$D/core.lua" ::/lua/square.lua
play edited <<'EOF2'
lua S = require "synth" print("EDITED", require("menu.layout").range_of(require("targets").find("tg1.voice.width")).name, S.voice_name(1), S.voice_get(1, "width"))
EOF2
check "square: the card's description" "$OUT/edited.log" "EDITED	Duty	Thin	3"

# The user's own voices, in a file with mistakes: what is right plays, and the file is not lost by a Store
fresh <<< 'return { tg = { { channel = 1, core = { square = { bank = 128, voice = 5 } } } } }'
mmd -D s -i "$OUT/sd.img" ::/voices 2> /dev/null
echo 'return { [5] = { name = "Mine", width = 9 }, [200] = { name = "Far" }, note = "by hand" }' > "$D/voices.lua"
mcopy -o -i "$OUT/sd.img" "$D/voices.lua" ::/voices/square.lua
play own <<EOF2
lua S = require "synth" print("MINE", S.voice_name(1), S.voice_get(1, "width"), S.keep_voice(1))
lua S.voice_set(1, "width", 33) print("STORED", S.store_voice(1, 128, 1), S.store_voice(1, 3, 1))
lua local f = io.open("SD:/voices/square.lua.bad") print("BAD", f and f:read("*a"):match("by hand"), S.bank_voice_name(128, 1), S.bank_voice_name(128, 5))
$Problems
EOF2
check "square: a voice of the user's own" "$OUT/own.log" "MINE	Mine	9	128	5	true"
check "square: stored, and not where the voices are built in" "$OUT/own.log" "STORED	true	nil	bank 3 is not"
check "square: a file with mistakes put aside, its good voices kept" "$OUT/own.log" "BAD	by hand	Mine	Mine"
check "square: and said" "$OUT/own.log" "SAID	.*200.*not a voice"

# Fewer controls
fresh <<< 'return { tg = { { channel = 1 }, { channel = 2 } } }'
sed -e 's/^return {/&\n  uses = { "portamento", "mono", "sustain" },/' "$Own" > "$D/core.lua"
mcopy -o -i "$OUT/sd.img" "$D/core.lua" ::/lua/square.lua
play fewer <<'EOF2'
lua M = require "menu" print("FEWER", M.go("/TG1/Detune"), M.go("/TG1/Pitch Bend"), M.go("/TG1/Portamento"), (M.go("/All TGs/Detune")))
EOF2
check "square: no menu of a control that it does not obey" "$OUT/fewer.log" "FEWER	nil.*nil.*true	nil"

# A wrong one on the card: the kernel's own plays
for bad in 's/label = "Width"/lable = "Width"/' 's/return {/return {{/' 's/"width", "number", 50/"width", "number", 500/' \
	   's/^return {/error("a slip")\n&/' 's/^\(  *\)banks = {/\1banks = { 5,/'; do
	fresh <<< 'return { tg = { { channel = 1 } } }'
	sed -e "$bad" "$Own" > "$D/core.lua"
	mcopy -o -i "$OUT/sd.img" "$D/core.lua" ::/lua/square.lua
	LUA_ERRORS_OK=1 play wrong <<EOF2
midi 90 45 64
wait 200
lua print("WRONG", require("synth").voice_count(1), require("synth").bank_voice_name(1, 2), require("fault").problem_count > 0)
$Problems
EOF2
	check "square: a wrong description on the card ($bad)" "$OUT/wrong.log" "WRONG	1	.*Pulse	true"
done

# A newer version's voice, the DX7's settings and another core's: played, said, and saved
fresh <<'EOF2'
return { tg = {
  { channel = 1, core = { square = { voice_data = { name = "New", width = 30, sub = 7, decay = 400 } } } },
  { channel = 2, bank = 3, voice = 20, cutoff = 50, filter = { mode = "ladder" }, volume = 90 },
  { channel = 3, core = { sid = { chip = "8580", voice_data = { cutoff = 9 } } } },
} }
EOF2
play others <<EOF2
lua S = require "synth" print("NEWER", S.voice_name(1), S.voice_get(1, "decay"), S.voice_name(2), S.get(2, "volume"), S.voice_name(3))
lua local p = require("performance") p.reload(function() p.save_as(false, function(ok, why) print("SAVED", ok, why) end) end)
wait 2500
lua local p, f = require("performance"), require("perffile") local r = f.run(p.text(), "x") _G.R = r local a, b, c = r.tg[1].core.square.voice_data, r.tg[2], r.tg[3] print("KEPT", a.sub, a.decay, b.bank, b.voice, b.cutoff, b.filter.mode, b.core.square.voice_data.name, c.core.sid.chip, c.core.sid.voice_data.cutoff)
lua local t = S.voice_copy(1) S.load_bank_voice(1, 1, 2) print("OTHER", require("performance").text():match("sub = %d+")) S.voice_paste(1, t) print("PASTED", require("performance").text():match("sub = %d+"))
midi 90 45 64
wait 200
lua print("STILL", (S.voice_count(1)))
$Problems
EOF2
L=$OUT/others.log
check "square: a newer voice, a DX7's TG, a SID's: what plays" "$L" "NEWER	New	99	Square	90	Square"
check "square: saved" "$L" "SAVED	true"
check "square: and all of it kept" "$L" "KEPT	7	400	3	20	50	ladder	Square	8580	9"
check "square: another voice has none of it" "$L" "OTHER	nil"
check "square: a copy has" "$L" "PASTED	sub = 7"
check "square: whose they are is said" "$L" "SAID	.*another synth, dexed, sid"
check "square: and it plays" "$L" "STILL	1"

# A core with three notes a TG, and with one (a native SID, a mono synth): the same test
for n in 3 1; do
	rm -f "$REPO/src/cores/square/tonegenerator.o"
	if SQUARE_VOICES=$n build square; then
		fresh <<< 'return { tg = { { channel = 1 } } }'
		play voices <<'EOF2'
test core
lua print("VOICES", require("native").md_tg_voices(1), require("synth").set(1, "polyphony", 64), require("native").md_tg_voices(1))
EOF2
		check "square: with $n notes: what every core must do" "$OUT/voices.log" "test core: PASS"
		check "square: with $n notes: and no more" "$OUT/voices.log" "VOICES	$n	true	$n"
	else
		echo "core: square: with $n notes: FAILED (it does not build)"
		STATUS=1
	fi
done
rm -f "$REPO/src/cores/square/tonegenerator.o"
