#!/bin/bash
#
# A USB drive with sounds on it (stick.lua), as a real drive to the kernel (QEMU; the rest is in the Lua test "stick"): a bank, a
# controller file, a bank of voices and a script. They are there when it is mounted, one of its performances loads, the
# script does not run; Install copies them to the card. The drive is pulled out: its bank goes, what plays plays on.
#
# Usage: tests/run-hotstick.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"

STATUS=0
IMG=$OUT/hotstick.img
PACK=$(mktemp -d)
mkdir -p "$PACK/performance/001_Gig Night" "$PACK/controllers" "$PACK/sysex/Mine" "$PACK/lua/library"
echo 'return { name = "Opener", tg = { { channel = 1, volume = 61 } }, load_scripts = "stickscript" }' >"$PACK/performance/001_Gig Night/000001_Opener.lua"
echo 'return { usb = "7777:0001", controls = { knob1 = { cc = 20 } } }' >"$PACK/controllers/stickkeys.lua"
echo 'return {}' >"$PACK/lua/library/stickscript.lua"
python3 - "$PACK/sysex/Mine/stick.syx" <<'PY'	# (32 voices, all alike but their names)
import sys
voices = b"".join(bytes([50] * 14 + [90, 0, 2]) * 6 + bytes([50] * 4 + [50] * 4 + [4, 0, 30, 0, 0, 0, 0, 24]) + b"STICK %-4d" % i for i in range(1, 33))
open(sys.argv[1], "wb").write(bytes([0xF0, 0x43, 0, 9, 0x20, 0]) + voices + bytes([-sum(voices) & 127, 0xF7]))
PY
rm -f "$IMG"
truncate -s 64M "$IMG"
mkfs.vfat -F 32 -n GIGSTICK "$IMG" >/dev/null || { echo "hotstick: mkfs.vfat failed"; exit 1; }
mcopy -s -i "$IMG" "$PACK"/* ::/ || { echo "hotstick: mcopy failed"; exit 1; }
rm -r "$PACK"

cat > "$OUT/hotstick.cmd" <<EOF
wait until 30000 require("performance").bank_valid(129)
lua print("BANK", require("performance").bank_name(129))
lua print("KEYS", require("controllers").of_usb(1, 20, "7777:0001") ~= nil)
lua require("performance").select(1, function(ok, why) _G.LOADED = tostring(ok) end, nil, 129)
wait until 30000 _G.LOADED
lua print("LOADED", _G.LOADED, require("performance").name(), require("synth").get(1, "volume"), require("scripts").is_loaded("stickscript"))
lua local l = require("synth").library() l.open() _G.L = l
wait until 60000 _G.L.ready()
lua local where = "none" for i = 1, _G.L.count() do if _G.L.where(i):find("GIGSTICK", 1, true) then where = _G.L.where(i) break end end print("VOICES", where)
lua require("stick").install("USB:", function(ok, why) _G.DONE = tostring(ok) .. " " .. tostring(why) end)
wait until 60000 _G.DONE
lua print("INSTALLED", _G.DONE, require("lfs").attributes("SD:/sysex/library/GIGSTICK/Mine/stick.syx", "size"), require("lfs").attributes("SD:/lua/library/stickscript.lua", "mode"))
lua print("PULLIT")
wait until 30000 not require("storage").mounted("USB:") and not require("performance").bank_valid(129)
lua print("GONE", require("performance").bank_valid(129), require("synth").get(1, "volume"), require("stick").drives()[1])
quit 0
EOF
card
LOG=$OUT/hotstick.log
rm -f "$LOG"
MON=$(mktemp -u "${TMPDIR:-/tmp}/hotstick.XXXXXX")
{
	for _ in $(seq 700); do grep -aq "lua: PULLIT" "$LOG" 2>/dev/null && break; sleep 0.2; done
	sleep 1
	python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.2)
s.sendall(b"device_del usbstick\n")
time.sleep(0.5)' "$MON"
} &
RUN_OPTS="-u $IMG -m $MON" "$TESTS/run-qemu.sh" -t 150 "$OUT/hotstick.cmd" >/dev/null 2>&1 || STATUS=1
wait
rm -f "$MON" "$IMG"
check "its bank, after the card's" "$LOG" "BANK	Gig Night"
check "its controller file" "$LOG" "KEYS	true"
check "a performance of it, and no script of it" "$LOG" "LOADED	true	Opener	61	false"
check "its voices in the library" "$LOG" "VOICES	.*GIGSTICK"
check "Install" "$LOG" "INSTALLED	true 3 copied, 0 there	4104	nil"
check "taken out: its bank gone, what plays plays on" "$LOG" "GONE	false	61	nil"
exit $STATUS
