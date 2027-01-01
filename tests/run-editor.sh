#!/bin/bash
# Suite: host only
#
# The patch editor on the simulated Pi: the page that users get, in a headless Chromium, worked by a person's hands
# (patch_editor/tests/hands.mjs), and joined to the host kernel's serial MIDI (panel.cpp's HOST_MIDI), by the commands that a sock
# puppet has (tests/personas/box.py: tested by this too). A voice edited and sent, and the Pi has it; one changed there and got back;
# a file saved and opened; the page's own sound; the live page, both ways. Nothing may be thrown or logged as an error in the page.
# The host kernel's only (tests/run-all.sh --host editor). With no Chromium it is skipped, and says so.
#
# Usage: tests/run-all.sh --host editor
#
. "$(dirname "$0")/lib.sh"
[ -n "$HOST_CARD" ] || { echo "editor: the host kernel's only (tests/run-all.sh --host editor)" >&2; exit 1; }
command -v node > /dev/null && node --input-type=module -e "
import { findBrowser } from '$REPO/patch_editor/tests/browser.mjs';
process.exit(findBrowser() ? 0 : 1);" || { echo "editor: skipped (no Chromium on this computer (\$CHROME says where one is), or no Node 22)"; exit 0; }

# (a person's hands do not wait for valgrind, some thirty times slower: the plain kernel then. Light has it with the sanitizers)
[ "$HOSTCHECK" = valgrind ] && export HOSTCHECK=
STATUS=0
BOX=$OUT/box
rm -rf "$BOX"; mkdir -p "$BOX/sim"
cd "$BOX" || exit 1
echo "{ \"repo\": \"$REPO\", \"port\": $((30000 + 4 * ($$ % 7000))), \"ways\": [\"console\", \"editor\"] }" > box.json
box() { timeout 150 python3 "$TESTS/personas/box.py" "$@" > "$OUT/editor-$NAME.txt" 2>&1; }
# does NAME COMMAND...: what it says in $OUT/editor-NAME.txt; ed: the same, to the editor's page; has LABEL PATTERN: the last said it
does() { NAME=$1; shift; box "$@"; }
ed() { does "$1" editor "${@:2}"; }
has() { check "$1" "$OUT/editor-$NAME.txt" "$2"; }
# shows NAME PART PATTERN: the part is looked at until the Pi has told the page this, a minute at most (it tells the
# values one after the other, and on a busy computer that takes a while); has then says if it did
shows() {
	local end=$((SECONDS + 60))
	while ed "$1" look "$2"; ! grep -Eq "$3" "$OUT/editor-$1.txt" && [ $SECONDS -lt $end ]; do sleep 1; done
}
# (the kernel's own words where run-all.sh looks for the sanitizers')
trap 'NAME=end; box editor quit; box off; cp out.txt "$OUT/editor.log"; rm -rf sim sound.wav' EXIT

ed open open
has "the page, as it is read" "^  \|TG 1 · E\.PIANO 1, shown\|"
ed edit set OP1/Level 50
has "a voice's value typed in" "^  Level 50$"
has "and the step, by its name" "tg1\.op1\.level"
ed pi click "Pi over MIDI"
ed off click "Send this one"
has "with the Pi off: said" "Not sent: no answer from the Pi"
does on on
ed send click "Send this one"
has "sent" "^  Sent: .E\.Piano unison. is playing on the Pi\.$"
does there say 'lua print("HAS", require("targets").find("tg1.op1.level").get(1))'
has "the Pi has it" "HAS	50$"
does change say 'lua require("targets").find("tg1.op1.level").set(1, 61)'
ed get click "Get the Pi's"
has "the Pi's got" "Got .* from the Pi"
ed close click Close
ed name set "Performance name" "Beat One"
ed again click "Pi over MIDI"
ed save set "When sent, also save it" on
ed store click "Send this one"
has "saved there: its bank and number" "Beat One. is playing on the Pi, and is saved there as number [0-9]+ of bank [0-9]+\."
ed back click "Get the Pi's"
has "and got back by its name" "Got .Beat One. from the Pi"
ed closed click Close
ed got look OP1
has "with what was changed there" "   Level 61   "
ed which click Import
has "a button that is there twice: asked which" "there are 2: \"Top/Import…\", \"TG 1/Import…\""
ed banks click "DX7 bank"
ed fill click "All of them"
has "a DX7 bank of the TGs' voices" "8 voices are in, from place 1"
ed ask click Export
has "what a DX7 file leaves out: said first" "Place 1 \(E\.PIANO 1\): the TG.s detune"
ed export yes
has "a file saved" "^The browser saved .*\.syx in this folder\.$"
ed closed click Close
ed import click "Top/Import"
has "a file asked for" "^A window opens: which file"
ed import file none
ed reset click Reset
has "a question" "^The page asks: Go back to the demo"
ed reset no
ed midi click "MIDI in"
ed note note C4
has "the page's own sound, from a MIDI keyboard" "^Meanwhile, the page: sound"
ed live open live
ed live click Connect
has "the live page: connected" "(Volume 27 .*|^  )DX7, "
shows live Voice "Voice: E\.PIANO 1 "
has "a voice that is not the bank's of its number" "Voice: E\.PIANO 1 \(the performance's own\)"
ed live set Voice/Voice "15 BASS 1"
shows live Voice "Name: .BASS"
has "and one that is, picked" "Voice: 15 BASS 1 .*Name: .BASS"
ed live set "OP2/Output Level" 40
does live say 'lua print("LIVE", require("targets").find("tg1.op2.level").get(1)); require("targets").find("tg1.op2.level").set(1, 33)'
has "a value moved there is the Pi's" "LIVE	40$"
shows live OP2 "^  Output Level 33 "
has "one moved on the Pi is the page's" "^  Output Level 33 "

# the same by the network: a real WebSocket to the kernel's own service, which a page from a file may use
WEB=$((30000 + 4 * ($$ % 7000) + 2))
does web say "lua native = require 'native'; print('WEB', native.md_net_webmidi($WEB, ''))"
has "the page's port opens" "WEB	1"
ed live open live
ed live set "Connected by" Network
ed live set "The Pi's address" "127.0.0.1:1"		# (Enter in it connects)
shows live "" "Not connected: no answer"		# (a busy browser takes its time)
has "the live page: no Pi at that address" "Not connected: no answer from 127\.0\.0\.1:1"
ed live set "The Pi's address" "127.0.0.1:$WEB"
shows live OP2 "^  Output Level 33 "
has "the live page by the network: a value" "^  Output Level 33 "
ed live set "OP2/Output Level" 44
does live say 'lua print("LIVE", require("targets").find("tg1.op2.level").get(1), require("net").clients("web")); require("targets").find("tg1.op2.level").set(1, 35)'
has "a value moved there is the Pi's" "LIVE	44	1$"
shows live OP2 "^  Output Level 35 "
has "one moved on the Pi is the page's" "^  Output Level 35 "

if grep -aE "tg\.[0-9]|\(the page's errors|it failed" "$BOX/log.txt"; then echo "editor: FAILED: a path inside, or an error in the page (above)"; STATUS=1; fi
NAME=lines; box editor quit; box off
echo '{ "repo": "", "port": 0, "ways": [] }' > box.json
does without editor open
grep -qi "editor" "$OUT/editor-without.txt" && { echo "editor: FAILED: a persona that has not the editor is told of it"; STATUS=1; }
# (a command a line, as docker/mdx sim --editor has it)
NAME=lines
printf 'look\neditor open\nnonsense "\ndo right\nquit\n' | box -i "$BOX" $((30000 + 4 * ($$ % 7000)))
has "commands from a pipe: the page" "^  \|TG 1 · E\.PIANO 1, shown\|"
has "  and the box after it" "^Meanwhile: "
exit $STATUS
