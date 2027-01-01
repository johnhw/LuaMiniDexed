# core-showcase.sh: the release's showcase (examples/performances/126_Showcase, examples/scripts/showcase.lua) in a kernel of several synths: those of its
# performances that the kernel has the synths for load with nothing to complain of, play by themselves, and give the tune to who strikes a
# key; Next passes over the others. Run by tests/run-core.sh, with its kernel. (ALL: the kernel's synths)
#
N=0 FILES=
for f in "$REPO"/examples/performances/126_Showcase/*.lua; do
	HAS=1
	for s in $(sed -n 's/.*synth = "\([a-z0-9_]*\)".*/\1/p' "$f"); do [[ " $ALL " == *" $s "* ]] || HAS=; done
	[[ " $ALL " == *" dexed "* ]] || grep -q 'synth = "' "$f" || HAS=
	[ -z "$HAS" ] || { N=$((N + 1)); FILES="$FILES $(basename "$f" | sed 's/^0*\([0-9]*\)_.*/\1/')"; }
done
if [ "$N" -ge 2 ]; then
	card
	mmd -D s -i "$OUT/sd.img" ::/performance/126_Showcase
	mcopy -o -i "$OUT/sd.img" "$REPO"/examples/performances/126_Showcase/*.lua ::/performance/126_Showcase/
	mcopy -o -i "$OUT/sd.img" "$TESTS/core-showcase.lua" ::/lua/showtest.lua
	{
		echo 'wait until 9000 require("main").settled'
		echo 'lua T = require "showtest"'
		for n in $FILES; do
			echo "lua T.load($n)"
			echo 'wait until 20000 T.loaded()'
			echo 'wait 4500'
			echo 'lua T.playing()'
			echo 'midi 90 3c 64'
			echo 'wait 300'
			echo 'lua T.mine()'
			echo 'midi 80 3c 00'
		done
		echo 'lua T.next()'
		echo 'wait 1500'
		echo 'wait until 20000 T.loaded()'
		echo 'lua T.nexted()'
		echo 'quit 0'
	} > "$OUT/showcase.cmd"
	"$TESTS/run-qemu.sh" -t 200 "$OUT/showcase.cmd" > "$OUT/showcase-run.log" 2>&1 || { STATUS=1; tail -5 "$OUT/showcase-run.log"; }
	for n in $FILES; do
		check "$ALL: showcase $n: loaded, nothing to complain of" "$OUT/showcase.log" "SHOW	$n	0	"
		# (a value in its file that is the default as it is does that: Load asks "Reload it?", and no one touched it)
		check "$ALL: showcase $n: as it is in its file" "$OUT/showcase.log" "EDITED	$n	false"
		check "$ALL: showcase $n: it plays by itself" "$OUT/showcase.log" "PLAYS	$n	true	true"
		check "$ALL: showcase $n: and gives you the tune" "$OUT/showcase.log" "MINE	$n	true"
	done
	check "$ALL: showcase: round to the first" "$OUT/showcase.log" "NEXT	${FILES:1:1}$"
fi
