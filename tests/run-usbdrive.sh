#!/bin/bash
#
# USB drives (storage.lua, Circle's USB mass storage, circle-usb-storage.diff):
# QEMU with a USB drive of a FAT32 image. It is mounted as it is found
# (USB:, the storage.changed hook, hardware.usb("storage")); a recording is
# saved to it (record.target "auto" picks it) and read back there, then the
# image is read on the host (mtools): the file, its size, RIFF. It is pulled
# out while a task reads it. A save with a full reset as it begins (Lua mounted
# the drive again under it: the file was empty) is finished, and its end said. Recordings in the
# background: whole, cut by the power, the drive pulled out. Two drives, the second chosen. Then a
# drive with no file system: not mounted, the reason logged, recordings to the card.
#
# Usage: tests/run-usbdrive.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"

STATUS=0

IMG=$OUT/usbdrive.img
rm -f "$IMG"
truncate -s 64M "$IMG"
mkfs.vfat -F 32 -n USBTEST "$IMG" >/dev/null || { echo "usbdrive: mkfs.vfat failed"; exit 1; }

# (2 s, 768 KB in one piece: far past what one USB transfer can say; the main loop saves
# it, as ever)
AGAIN='lua local r=require("record") local n=require("native") local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 2, "auto", "basic", false r.configure({record=c}) r.start() local t=tonumber(n.md_clock_us()) while tonumber(n.md_clock_us())-t<300000 do end r.stop() print("USBAGAIN", r.save()) n.md_system_reset(0)'
cat > "$OUT/usbdrive.cmd" <<EOF
lua _G.SEEN = {} require("hooks").on("storage.changed", function(v, m) _G.SEEN[#_G.SEEN + 1] = v .. "=" .. tostring(m) end)
wait until 30000 require("storage").mounted("USB:")
lua local s=require("storage") print("USBSTATE", s.mounted("USB:"), (require("hardware").usb("storage")), table.concat(_G.SEEN, ","))
lua local r=require("record") local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 10, "auto", "basic", false r.configure({record=c}) r.start()
wait until 60000 require("record").status().seconds > 2
lua local r=require("record") r.stop() _G.OK, _G.PATH = r.save()
wait until 100000 require("record").status().state == "saved"
lua print("USBSAVE", _G.OK, _G.PATH, require("record").status().state, require("lfs").attributes(_G.PATH or "", "size"))
lua require("record").configure(require("config").current) print("USBDONE")
$AGAIN
wait 6000
lua print("USBRESET", require("storage").mounted("USB:"), require("record").status().file, require("lfs").attributes("USB:/recordings/0002.wav", "size"))
quit 0
EOF

card
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 270 "$OUT/usbdrive.cmd" >/dev/null 2>&1 || true
LOG=$OUT/usbdrive.log
check "mounted, the hook, hardware.usb" "$LOG" "USBSTATE	true	true	(USB:=true)?$"
check "saved to the drive" "$LOG" "USBSAVE	true	USB:/recordings/0001.wav	saved	[0-9]+"
check "read back on the host" <(mdir -i "$IMG" -b ::/recordings 2>&1) "0001.wav"
GOT=$(grep -a "lua: USBSAVE" "$LOG" | awk '{print $NF}' | tr -d '\r')
mcopy -o -i "$IMG" ::/recordings/0001.wav "$OUT/usbdrive.wav" 2>/dev/null
if [ -s "$OUT/usbdrive.wav" ] && [ "$(head -c 4 "$OUT/usbdrive.wav")" = RIFF ] &&
   [ "$(stat -c %s "$OUT/usbdrive.wav")" = "$GOT" ] && [ "$GOT" -gt 600000 ]; then
	echo "usbdrive: the file on the host, its size: as expected"
else
	echo "usbdrive: the file on the host, its size: FAILED ($(stat -c %s "$OUT/usbdrive.wav" 2>/dev/null) bytes, the Pi said $GOT)"
	STATUS=1
fi
check "a full reset as a save begins: finished" "$LOG" "USBRESET	true	USB:/recordings/0002.wav	[1-9][0-9]{3,}"

# Pulled out while a task reads it (FTP's would): the task ends, the main loop
# goes on
cat > "$OUT/usbdrive-pulled.cmd" <<EOF
wait until 30000 require("storage").mounted("USB:")
lua print("USBREADING", require("native").test.md_test_usb_reader())
wait until 30000 require("storage").mounted("USB:") == nil
wait 4000
lua print("USBPULLED", require("storage").mounted("USB:"))
quit 0
EOF
LOG=$OUT/usbdrive-pulled.log
rm -f "$LOG"
MON=$(mktemp -u "${TMPDIR:-/tmp}/usbdrive.XXXXXX")
{
	for _ in $(seq 600); do grep -aq "lua: USBREADING" "$LOG" 2>/dev/null && break; sleep 0.2; done
	sleep 1
	python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.2)
s.sendall(b"device_del usbstick\n")
time.sleep(0.5)' "$MON"
} &
RUN_OPTS="-u $IMG -m $MON" "$TESTS/run-qemu.sh" -t 120 "$OUT/usbdrive-pulled.cmd" >/dev/null 2>&1 || STATUS=1
wait
rm -f "$MON"
check "pulled out while it is read: the reader ends" "$LOG" "usbreader: ended after [0-9]+ reads"
check "pulled out while it is read: the rest goes on" "$LOG" "USBPULLED	nil"

# In the background (record.save), by the task beside the main loop: a recording to the drive while notes come; it is
# whole on the host. Then one whose power goes in the middle (QEMU killed): the next start says so, and what
# there is of it, all that its header had said, is as long as it says. Then one whose drive is pulled out: told, and the rest goes on
BEGIN='lua local c=require("util").copy(require("config").current.record) c.mode, c.save, c.target, c.naming = "once", "background", "auto", "basic" require("record").configure({record=c}) print("BEGUN", require("record").start())'
# (what Problems says of a recording, with these words in it)
SAID='lua function _G.SAID(words) for _, p in ipairs(require("fault").problems) do local t = tostring(type(p) == "table" and p.text or p) if t:find("recordings/", 1, true) and t:find(words or "", 1, true) then return t end end end'
fetch() { mcopy -o -i "$IMG" "$1" "$2" 2>/dev/null; }
wav_ok() {	# FILE SECONDS: a WAV as long as its header says, of so many seconds at least
	python3 - "$1" "$2" <<'PY'
import struct, sys
b = open(sys.argv[1], "rb").read()
n = struct.unpack("<I", b[1020:1024])[0]
rate = struct.unpack("<I", b[24:28])[0] * struct.unpack("<H", b[32:34])[0]
print("  %d bytes, %.1f s" % (len(b), n / rate))
sys.exit(not (b[:4] == b"RIFF" and b[1016:1020] == b"data" and len(b) == 1024 + n and n / rate >= float(sys.argv[2])))
PY
}
rm -f "$IMG"
truncate -s 64M "$IMG"
mkfs.vfat -F 32 -n USBTEST "$IMG" >/dev/null
card
cat > "$OUT/usbdrive-background.cmd" <<EOF
$SAID
wait until 30000 require("storage").mounted("USB:")
$BEGIN
lua local n=require("native") _G.P = 0 for i=1,20 do require("sched").after(i*200, function() require("midi").note_on(1, 48+i, 100) end) end
wait until 60000 require("record").status().seconds > 5
lua print("WHILE", require("record").status().state, require("record").status().writing, require("lfs").attributes("USB:/recordings/0001.wav", "size") > 1000000)
lua print("STOP", require("record").stop())
wait until 60000 not require("rectake").busy() and not require("jobs").busy()
lua print("AFTER", require("record").status().state, require("record").status().file, _G.SAID())
quit 0
EOF
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 200 "$OUT/usbdrive-background.cmd" >/dev/null 2>&1 || STATUS=1
LOG=$OUT/usbdrive-background.log
check "in the background: on the drive as it goes on" "$LOG" "WHILE	recording	USB:/recordings/0001.wav	true"
check "in the background: saved" "$LOG" "AFTER	saved	USB:/recordings/0001.wav.?$"
fetch ::/recordings/0001.wav "$OUT/usbdrive.wav"
if wav_ok "$OUT/usbdrive.wav" 5 && mdir -i "$IMG" -b ::/recordings | grep -q 0001.mid && ! mdir -i "$IMG" -b ::/ | grep -q unfinished; then
	echo "usbdrive: in the background: the file on the host, its MIDI file: as expected"
else
	echo "usbdrive: in the background: the file on the host, its MIDI file: FAILED"
	STATUS=1
fi

cat > "$OUT/usbdrive-cut.cmd" <<EOF
wait until 30000 require("storage").mounted("USB:")
$BEGIN
wait until 90000 require("record").status().seconds > 13
lua print("NOW IT GOES")
wait 100000
quit 0
EOF
LOG=$OUT/usbdrive-cut.log
rm -f "$LOG"
{
	for _ in $(seq 900); do grep -aq "lua: NOW IT GOES" "$LOG" 2>/dev/null && break; sleep 0.2; done
	pkill -9 -f "^qemu-system-aarch64.*$IMG"
} &
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 200 "$OUT/usbdrive-cut.cmd" >/dev/null 2>&1 || true
wait
cat > "$OUT/usbdrive-mend.cmd" <<EOF
$SAID
wait until 30000 _G.SAID()
lua print("SAID", _G.SAID())
quit 0
EOF
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 100 "$OUT/usbdrive-mend.cmd" >/dev/null 2>&1 || true
check "the power gone: said at the next start" "$OUT/usbdrive-mend.log" "USB:/recordings/0002.wav: cut off as it was written .*: it has 0:(0[89]|1[0-9])"
fetch ::/recordings/0002.wav "$OUT/usbdrive.wav"
if wav_ok "$OUT/usbdrive.wav" 8 && fsck.vfat -n "$IMG" | grep -q "0002" ; then
	echo "usbdrive: the power gone: the file system complains of the file: FAILED"
	STATUS=1
elif wav_ok "$OUT/usbdrive.wav" 8 >/dev/null; then
	echo "usbdrive: the power gone: at most ten seconds lost, the rest whole: as expected"
else
	echo "usbdrive: the power gone: at most ten seconds lost, the rest whole: FAILED"
	STATUS=1
fi

cat > "$OUT/usbdrive-gone.cmd" <<EOF
wait until 30000 require("storage").mounted("USB:")
$BEGIN
wait until 60000 require("record").status().seconds > 3
lua print("PULLIT")
$SAID
wait until 60000 _G.SAID("ended early")
wait until 10000 not require("storage").mounted("USB:")
wait 2000
lua print("GONE", require("record").status().state, require("storage").mounted("USB:"), _G.SAID("ended early"))
lua print("AGAIN", require("record").start(), require("record").status().writing) require("record").stop()
wait until 60000 not require("rectake").busy() and not require("jobs").busy()
lua print("CARD", require("record").status().file)
quit 0
EOF
LOG=$OUT/usbdrive-gone.log
MON=$(mktemp -u "${TMPDIR:-/tmp}/usbdrive.XXXXXX")
for _ in 1 2 3; do	# (QEMU itself ends on an assert at times, as a device goes that is in a transfer: again)
	rm -f "$LOG"
	{
		for _ in $(seq 900); do grep -aq "lua: PULLIT" "$LOG" 2>/dev/null && break; sleep 0.2; done
		python3 -c '
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.connect(sys.argv[1])
time.sleep(0.2)
s.sendall(b"device_del usbstick\n")
time.sleep(0.5)' "$MON"
	} &
	RUN_OPTS="-u $IMG -m $MON" "$TESTS/run-qemu.sh" -t 200 "$OUT/usbdrive-gone.cmd" >/dev/null 2>&1 || true
	wait
	grep -aq "usb/core.c.*Assertion" "$LOG" || break
done
rm -f "$MON"
check "pulled out while it is recorded: told, and let go" "$LOG" "GONE	(idle|saved)	nil	.*USB:/recordings/000[3-5].wav ended early: .* It has 0:0[1-9]"
check "pulled out while it is recorded: the next goes to the card" "$LOG" "AGAIN	true	.*SD:/recordings/0001.wav"

# Two drives: the second is recorded to if record.target says so
IMG2=$OUT/usbdrive2.img
for i in "$IMG:USBTEST" "$IMG2:MYTAKES"; do rm -f "${i%:*}"; truncate -s 64M "${i%:*}"; mkfs.vfat -F 32 -n "${i##*:}" "${i%:*}" >/dev/null; done
cat > "$OUT/usbdrive-two.cmd" <<EOF
wait until 30000 require("storage").mounted("USB:") and require("storage").mounted("USB2:")
lua local r=require("record") local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 10, "USB2:", "basic", false r.configure({record=c}) r.start()
wait until 60000 require("record").status().seconds > 1
lua local r=require("record") r.stop() _G.OK, _G.PATH = r.save()
wait until 100000 require("record").status().state == "saved"
lua print("TWO", _G.OK, _G.PATH)
lua local r=require("record") local c=require("util").copy(require("config").current.record) c.mode, c.target, c.naming = "once", "MyTakes", "basic" r.configure({record=c}) print("NAMED", r.status().next_file) c.target = "Nobody" r.configure({record=c}) print("NOBODY", r.next_file())
quit 0
EOF
RUN_OPTS="-u $IMG -u $IMG2" "$TESTS/run-qemu.sh" -t 200 "$OUT/usbdrive-two.cmd" >/dev/null 2>&1 || true
check "two drives: saved to the second" "$OUT/usbdrive-two.log" "TWO	true	USB2:/recordings/0001.wav"
check "two drives: one by its name" "$OUT/usbdrive-two.log" "NAMED	USB2:/recordings/0002.wav"
check "two drives: a name that none has: refused, and why" "$OUT/usbdrive-two.log" "NOBODY	nil	no USB drive called Nobody"
check "two drives: read back on the host" <(mdir -i "$IMG2" -b ::/recordings 2>&1) "0001.wav"
rm -f "$IMG2"

# A drive with no file system
rm -f "$IMG"
truncate -s 16M "$IMG"
cat > "$OUT/usbdrive-blank.cmd" <<EOF
wait 8000
lua local s=require("storage") local m, why = s.mounted("USB:") print("USBBLANK", m, why)
lua local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 2, "auto", "basic", false require("record").configure({record=c}) print("USBNEXT", require("record").status().next_file)
lua require("record").configure(require("config").current) print("USBDONE")
quit 0
EOF
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 120 "$OUT/usbdrive-blank.cmd" >/dev/null 2>&1 || true
LOG=$OUT/usbdrive-blank.log
check "no file system: not mounted, why" "$LOG" "USBBLANK	false	[a-z]"
check "no file system: the log says so" "$LOG" "storage: USB: \(umsd1\) not mounted"
check "no file system: recordings to the card" "$LOG" "USBNEXT	SD:/recordings/0002.wav"
rm -f "$IMG"
exit $STATUS
