#!/bin/bash
#
# USB drives (storage.lua, Circle's USB mass storage, circle-usb-storage.diff):
# QEMU with a USB drive of a FAT32 image. It is mounted as it is found
# (USB:, the storage.changed hook, hardware.usb("storage")); a recording is
# saved to it (record.target "auto" picks it) and read back there, then the
# image is read on the host (mtools): the file, its size, RIFF. A second save
# with a full reset as it begins (Lua mounted the drive again under it: the file
# was empty) is finished, and its end said. Then a
# drive with no file system: not mounted, the reason logged, recordings to
# the card.
#
# Usage: tests/run-usbdrive.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"

STATUS=0

IMG=$OUT/usbdrive.img
rm -f "$IMG"
truncate -s 64M "$IMG"
mkfs.vfat -F 32 -n USBTEST "$IMG" >/dev/null || { echo "usbdrive: mkfs.vfat failed"; exit 1; }

SAVE='lua local r=require("record") local n=require("native") local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 2, "auto", "basic", false r.configure({record=c}) r.start() local t=tonumber(n.md_clock_us()) while tonumber(n.md_clock_us())-t<300000 do end r.stop() local ok,p=r.save() while n.test.md_test_record_slice()==1 do end r.poll() print("USBSAVE", ok, p, r.status().state, require("lfs").attributes(p, "size"))'
AGAIN='lua local r=require("record") local n=require("native") local c=require("util").copy(require("config").current.record) c.mode, c.seconds, c.target, c.naming, c.save_on_stop = "once", 2, "auto", "basic", false r.configure({record=c}) r.start() local t=tonumber(n.md_clock_us()) while tonumber(n.md_clock_us())-t<300000 do end r.stop() print("USBAGAIN", r.save()) n.md_system_reset(0)'
cat > "$OUT/usbdrive.cmd" <<EOF
lua _G.SEEN = {} require("hooks").on("storage.changed", function(v, m) _G.SEEN[#_G.SEEN + 1] = v .. "=" .. tostring(m) end)
wait 8000
lua local s=require("storage") print("USBSTATE", s.mounted("USB:"), (require("hardware").usb("storage")), table.concat(_G.SEEN, ","))
$SAVE
lua require("record").configure(require("config").current) print("USBDONE")
$AGAIN
wait 6000
lua print("USBRESET", require("storage").mounted("USB:"), require("record").status().file, require("lfs").attributes("USB:/recordings/0002.wav", "size"))
quit 0
EOF

card
RUN_OPTS="-u $IMG" "$TESTS/run-qemu.sh" -t 240 "$OUT/usbdrive.cmd" >/dev/null 2>&1 || true
LOG=$OUT/usbdrive.log
check "mounted, the hook, hardware.usb" "$LOG" "USBSTATE	true	true	(USB:=true)?$"
check "saved to the drive" "$LOG" "USBSAVE	true	USB:/recordings/0001.wav	saved	[0-9]+"
check "read back on the host" <(mdir -i "$IMG" -b ::/recordings 2>&1) "0001.wav"
GOT=$(grep -a "lua: USBSAVE" "$LOG" | awk '{print $NF}' | tr -d '\r')
mcopy -o -i "$IMG" ::/recordings/0001.wav "$OUT/usbdrive.wav" 2>/dev/null
if [ -s "$OUT/usbdrive.wav" ] && [ "$(head -c 4 "$OUT/usbdrive.wav")" = RIFF ] &&
   [ "$(stat -c %s "$OUT/usbdrive.wav")" = "$GOT" ]; then
	echo "usbdrive: the file on the host, its size: as expected"
else
	echo "usbdrive: the file on the host, its size: FAILED ($(stat -c %s "$OUT/usbdrive.wav" 2>/dev/null) bytes, the Pi said $GOT)"
	STATUS=1
fi
check "a full reset as a save begins: finished" "$LOG" "USBRESET	true	USB:/recordings/0002.wav	[1-9][0-9]{3,}"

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
