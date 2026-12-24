#!/bin/bash
#
# USB drives (storage.lua, Circle's USB mass storage, circle-usb-storage.diff):
# QEMU with a USB drive of a FAT32 image. It is mounted as it is found
# (USB:, the storage.changed hook, hardware.usb("storage")); a recording is
# saved to it (record.target "auto" picks it) and read back there, then the
# image is read on the host (mtools): the file, its size, RIFF. It is pulled
# out while a task reads it. A save with a full reset as it begins (Lua mounted
# the drive again under it: the file was empty) is finished, and its end said. Then a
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
check "no file system: recordings to the card" "$LOG" "USBNEXT	SD:/recordings/0001.wav"
rm -f "$IMG"
exit $STATUS
