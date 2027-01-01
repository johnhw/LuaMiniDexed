# core-dexed.sh: the DX7's core, described by data as every other (src/cores/dexed/lua/dexed.lua), in
# a kernel: what it did not have before that: the user's ways with its parameters, and its
# description changed on the card. Its sound, files and SysEx have tests of their own (dx7store,
# patch, opstore, extsysex, sidecar, kept, ...). Run by tests/run-core.sh, with SYNTH_CORE=dexed.
#
D=$OUT/core-dexed
mkdir -p "$D"
play() {	# NAME: its commands on stdin
	{ echo 'wait until 9000 require("main").settled'; cat; echo 'quit 0'; } > "$D/$1.cmd"
	"$TESTS/run-qemu.sh" -t 90 "$D/$1.cmd" > "$D/$1.out" 2>&1 || { STATUS=1; tail -5 "$D/$1.out"; }
}
Show='function show(...) print(..., M.path(), (table.concat({ M.shown_text() }, "|"):gsub(" +", " "))) end'

card
{ cat "$OUT/minidexed.lua"; cat <<'EOF2'; } > "$D/minidexed.lua"
synth.params = {
  ["op.level"] = { label = "Volume", max = 90, init = 77 }, ["op.wave"] = { init = "W5" },
  algorithm = { init = 5 }, ["op.key_curve"] = { hide = true }, feedback = { step = 3 },
  ["op.eg_shift"] = { init = 48 }, ["lfo.wave"] = { init = "round" }, level = { init = 3 },
}
EOF2
mcopy -o -i "$OUT/sd.img" "$D/minidexed.lua" ::/minidexed.lua
play dxmine <<EOF2
lua M, S, T = require "menu", require "synth", require "targets" $Show
lua S.voice_set(1, "op2.level", 99) M.go("/TG1/Edit Voice/OP2/Volume") show "DXLABEL"
lua local t = T.find("tg1.op2.level") print("DXMAX", t.max, t.from_cc(127), t.get(1), M.go("/TG1/Edit Voice/OP2/Key Curve"))
lua print("DXINIT", S.voice_init(1), S.voice_get(1, "algorithm"), S.voice_get(1, "op4.level"), S.wave(1, 6), require("patch").get(1).ops[3].eg_shift, S.voice_name(1))
lua M.go("/TG1/Edit Voice/Feedback") M.event("up") show "DXSTEP"
lua require("waves").define("mine_wave", function() return { 1, 0.5 } end, nil, "Mine") M.go("/TG1/Edit Voice/OP1/Wave") for _ = 1, 40 do M.event("up") end show "DXWAVE" print("DXFILE", require("performance").text():match('mine_wave'))
lua M.undo() print("DXUNDO", S.wave(1, 1))
lua for _, p in ipairs(require("fault").problems) do print("SAID", p.text) end
EOF2
L=$OUT/dxmine.log
check "dexed: the user's label" "$L" "DXLABEL	/TG1/Edit Voice/OP2/Volume	TG1 OP2[|]Volume[|]99"
check "dexed: their limit is the knobs', not the voice's; a parameter hidden" "$L" "DXMAX	90	90	99	nil"
check "dexed: a new voice, their way" "$L" "DXINIT	true	4	77	W5.*	48	INIT VOICE"
check "dexed: their step" "$L" "DXSTEP	/TG1/Edit Voice/Feedback	TG1[|]Feedback[|]3"
check "dexed: a script's wave, in the list as it is defined" "$L" "DXWAVE	/TG1/Edit Voice/OP1/Wave	TG1 OP1[|]Wave[|]Mine"
check "dexed: and in the file, by its name" "$L" "DXFILE	mine_wave"
check "dexed: undone" "$L" "DXUNDO	W5"
check "dexed: a value that is none, said" "$L" "SAID	lfo.wave.init: round is not a value of it"
check "dexed: no such parameter, said" "$L" "SAID	level: this synth has no such parameter"

# The description on the card, changed; and a wrong one: the kernel's own
Own="$REPO/src/cores/dexed/lua/dexed.lua"
for change in 's/label = "Algorithm"/label = "Routing"/' 's/label = "Algorithm"/lable = "Routing"/'; do
	card
	mmd -D s -i "$OUT/sd.img" ::/lua 2> /dev/null
	sed -e "$change" "$Own" > "$D/core.lua"
	mcopy -o -i "$OUT/sd.img" "$D/core.lua" ::/lua/dexed.lua
	LUA_ERRORS_OK=1 play dxedited <<'EOF2'
lua print("DXCARD", require("menu.layout").range_of(require("targets").find("tg1.voice.algorithm")).name)
lua for _, p in ipairs(require("fault").problems) do print("SAID", p.text) end
EOF2
	case $change in
	*lable*)
		check "dexed: a wrong description on the card: the kernel's" "$OUT/dxedited.log" "DXCARD	Algorithm"
		check "dexed: and why" "$OUT/dxedited.log" "SAID	algorithm: no field lable: the built-in one is used" ;;
	*) check "dexed: the card's description" "$OUT/dxedited.log" "DXCARD	Routing" ;;
	esac
done
