# core-sid.sh: what the core sid is the first to have (src/cores/sid): a TG's setting of
# the core's own, in a file, the menus and as a target; and what the controllers move.
# Run by tests/run-core.sh, with its kernel.
#
D=$OUT/core-sid
mkdir -p "$D"
cat > "$D/performance.lua" <<'EOF2'
return { tg = {
  { channel = 1, core = { sid = { voice = 3, chip = "8580" } } },
  { channel = 2, core = { sid = { voice = 5 } } },
  { channel = 3, core = { sid = { chip = "6582", voice = 2 }, square = { voice = 4 } } },
} }
EOF2
card
mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
cat > "$D/own.cmd" <<'EOF2'
wait until 9000 require("main").settled
lua S = require "synth" N = require "native" M = require "menu" T = require "targets"
lua function engine(tg) local s for _, l in ipairs(S.dump()) do if l:match("^engine tg" .. tg .. " ") then s = l:match("sid (%d+)") end end return s end
lua print("OWN1", S.get(1, "sid.chip"), S.get(2, "sid.chip"), S.get(3, "sid.chip"), engine(1), engine(2), S.voice_name(1))
lua for _, p in ipairs(require("fault").problems) do print("SAID", p.text) end
lua print("OWN2", S.set(2, "sid.chip", "8580"), engine(2), S.set(2, "sid.chip", "8581"))
lua print("OWN3", T.find("tg2.sid.chip").set(2, "6581"), engine(2), T.find("chip") == nil)
lua print("OWN4", M.go("/TG2/Chip"), (table.concat({ M.shown_text() }, "|"):gsub(" +", " "))) M.event("up") print("OWN5", engine(2), S.get(2, "sid.chip")) M.undo() print("OWN6", engine(2))
lua S.load_bank_voice(2, 1, 9) S.set(1, "sid.chip", "6581") S.voice_random(1) S.set(1, "sid.chip", "8580") S.load_bank_voice(1, 1, 1) print("OWN7", engine(1), engine(2))
lua local f = require "perffile" local r = f.run(require("performance").text(), "x") print("OWN8", r.tg[1].core.sid.chip, r.tg[2].core.sid.chip, r.tg[3].core.sid.chip, r.tg[3].core.square.voice, r.tg[1].sid)
lua local J = require "perfjson" local r = J.read(require("performance").export_text(1), "tg") print("OWN9", r and r.core.sid.chip)
lua local n = {} for _, it in ipairs(M.menus.modulation_parameters) do n[#n + 1] = it.name end print("WHEEL1", table.concat(n, ","), M.go("/TG1/Modulation/Mod. Wheel/Cutoff"))
lua print("WHEEL2", M.go("/TG1/Response/Mod. Wheel"), M.go("/All TGs/Chip"))
lua M.go("/TG1/Edit Voice/Osc 2/Wave") for _ = 1, 9 do M.event("up") end print("WAVES", (table.concat({ M.shown_text() }, "|"):gsub(" +", " ")))
lua for tg = 1, N.md_tg_count() do S.load_bank_voice(tg, 1, tg) for n = 1, 20 do S.note_on(tg, 40 + n * 2, 100) end end
wait 1000
lua print("NOTES", N.md_tg_count(), S.voice_count(1), S.voice_count(8), N.md_tg_voices(1), N.md_fx_not_finite())
quit 0
EOF2
"$TESTS/run-qemu.sh" -t 90 "$D/own.cmd" > "$D/own.out" 2>&1 || { STATUS=1; tail -5 "$D/own.out"; }
L=$OUT/own.log
check "sid: a TG's own setting, from a file" "$L" "OWN1	8580	6581	6581	8580	6581	Filter Bass"
check "sid: one it does not know, said" "$L" "SAID	.*sid.chip"
check "sid: set, and a wrong one refused" "$L" "OWN2	true	8580	nil	sid.chip: 8581 is not a value of it"
check "sid: as a target" "$L" "OWN3	true	6581	true"
check "sid: in the menus" "$L" "OWN4	true	TG2[|]Chip[|]6581"
check "sid: stepped" "$L" "OWN5	8580	8580"
check "sid: and undone" "$L" "OWN6	6581"
check "sid: it stays, whatever the voice" "$L" "OWN7	8580	6581"
check "sid: saved, the one not known too, and another core's" "$L" "OWN8	8580	nil	6582	4	nil"
check "sid: in the patch editor's JSON" "$L" "OWN9	8580"
check "sid: what the controllers move" "$L" "WHEEL1	Range,Vibrato,Cutoff	true"
check "sid: their responses, and every TG's chip" "$L" "WHEEL2	true	true"
check "sid: every wave" "$L" "WAVES	TG1 Osc 2[|]Wave[|]Noise"
check "sid: every TG, all its notes" "$L" "NOTES	[0-9]*	16	16	16	0"

# A group's parameters in the menus: from one of it to the next
play() {	# NAME: its commands on stdin
	{ echo 'wait until 9000 require("main").settled'; cat; echo 'quit 0'; } > "$D/$1.cmd"
	"$TESTS/run-qemu.sh" -t 90 "$D/$1.cmd" > "$D/$1.out" 2>&1 || { STATUS=1; tail -5 "$D/$1.out"; }
}
card
echo 'return { tg = { { channel = 1, core = { sid = { voice_data = { name = "Mine", osc1 = { wave = "saw" } } } } }, { channel = 2 } } }' > "$D/performance.lua"
mcopy -o -i "$OUT/sd.img" "$D/performance.lua" ::/performance.lua
mcopy -o -i "$OUT/sd.img" "$OUT/core-minidexed.lua" ::/minidexed.lua
play groups <<'EOF2'
lua M = require "menu" function show(...) print(..., M.path(), (table.concat({ M.shown_text() }, "|"):gsub(" +", " "))) end
lua M.go("/TG1/Edit Voice/Osc 2/Sustain") M.event("up") show "GROUP1"
lua M.event("press_up") show "GROUP2" M.event("press_up") show "GROUP3"
lua M.go("/TG2/Edit Voice/Chip Filter/Resonance") M.event("up") M.event("press_down") show "GROUP4"
lua M.go("/TG1/Edit Voice/Osc 3/Wave") M.event("up") show "GROUP5" M.undo() show "GROUP6"
lua print("GROUP7", require("performance").text():match("osc2 = %b{}"):gsub("%s+", " "):gsub(", }", " }"), require("targets").find("tg1.voice.osc2.sustain").part.label)
EOF2
L=$OUT/groups.log
check "sid: a group's parameter, by the menus" "$L" "GROUP1	/TG1/Edit Voice/Osc 2/Sustain	TG1 Osc 2[|]Sustain[|]13"
check "sid: press and turn: the next of them" "$L" "GROUP2	/TG1/Edit Voice/Osc 3/Sustain	TG1 Osc 3[|]Sustain[|]12"
check "sid: and no more after the last" "$L" "GROUP3	/TG1/Edit Voice/Osc 3/Sustain"
check "sid: a group of one: press and turn is the TG's" "$L" "GROUP4	/TG1/Edit Voice/Chip Filter/Resonance	TG1[|]Resonance"
check "sid: a choice in a group" "$L" "GROUP5	/TG1/Edit Voice/Osc 3/Wave	TG1 Osc 3[|]Wave[|]Triangle"
check "sid: undone" "$L" "GROUP6	/TG1/Edit Voice/Osc 3/Wave	TG1 Osc 3[|]Wave[|]Off"
check "sid: saved" "$L" "GROUP7	osc2 = { sustain = 13 }	Osc 2"

# A description on the card by which a voice would sound different: the kernel's own is used
# (corespec.unlike). The chip's register for a saw is 2. Each: NAME, what is said
python3 - "$REPO/src/cores" "$D" <<'EOF2'
import re, sys
cores, out = sys.argv[1:]
own = open(cores + "/sid/lua/sid.lua").read()
def write(name, text):
    assert text != own
    open(f"{out}/{name}.lua", "w").write(text)
write("order", own.replace('"off", "triangle", "saw"', '"off", "saw", "triangle"'))
write("default", own.replace('"cutoff", "number", 1024', '"cutoff", "number", 200'))
write("another", open(cores + "/dexed/lua/dexed.lua").read())
# (one from before the filter's cutoff was a parameter)
older = re.sub(r'\n +\{ "cutoff", "number", 1024.*', '', re.sub(r'\n  (cc|feel) = .*', '', own))
older = re.sub(r'\bcutoff = \d+(, )?(?=[^\n]*\})', '', older)
older = re.sub(r'(,\s*)?filter = \{ *\}', '', older).replace('target = "filter.cutoff"', 'target = "fine"')
write("older", older)
write("label", own.replace('label = "Cutoff", step = 16, move = "note" },\n      { "resonance"', 'label = "Brightness", step = 16, move = "note" },\n      { "resonance"'))
EOF2
mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
while IFS=: read -r name said; do
	mcopy -o -i "$OUT/sd.img" "$D/$name.lua" ::/lua/sid.lua
	LUA_ERRORS_OK=1 play "$name" <<'EOF2'
lua local S = require "synth" for _, l in ipairs(S.dump()) do if l:match("^engine tg1 ") then print("PLAYS", require("cores").first.Name, S.voice_name(1), l:match("waves (%d+)"), l:match("cutoff (%d+)"), require("menu.layout").range_of(require("targets").find("tg1.voice.filter.cutoff")).name) end end
lua for _, p in ipairs(require("fault").problems) do print("SAID", p.text) end
EOF2
	if [ "$name" = label ]; then
		check "sid: a card's label" "$OUT/$name.log" "PLAYS	sid	Mine	2	1024	Brightness"
		grep -a "SAID	.*built-in one is used" "$OUT/$name.log" && { echo "sid: a card's label: FAILED (not used)"; STATUS=1; }
	else
		check "sid: a card's description that is not like the kernel's ($name): how it plays" "$OUT/$name.log" "PLAYS	sid	Mine	2	1024	Cutoff"
		check "sid: and it is said" "$OUT/$name.log" "SAID	.*$said.*: the built-in one is used"
	fi
done <<'EOF2'
order:osc1.wave: other choices
default:filter.cutoff: another default
older:filter.cutoff: missing
another:it is the synth dexed's
label:
EOF2
