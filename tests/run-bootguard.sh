#!/bin/bash
#
# Boot-loop guard test (src/support/bootguard.h): on one card, boots that
# halt (a data abort from Lua, through the FFI) are counted, and the next
# boots are safe ones, level 1 then 2, each told why the last boot ended (the
# exception, written to the boot record at the halt), and one at level 2 that
# nobody uses restarts, but not one that was played; the same for a halt in
# another task, and for a task out of stack. Boots that end with no
# reason (a power cut) count a half. Then a boot that runs
# 60 s clears the count and keeps the settings as the last good ones, as there are none
# (not 60 s after a full reset, which may have brought in others that C++ does not have), and
# the boot after it is a normal one. Lua that cannot run at all: the Pi
# restarts by itself, that boot counted too.
# (The counting itself, in every order: tests/host/bootguard.)
#
# (Level 3 is every setting's default: the PWM sound device, which QEMU does
# not have; tests/host/safeboot.sh checks its settings.)
#
# Usage: tests/run-bootguard.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"
export RUN_OPTS="-a bootguard=1"	# (QEMU counts the boots, but is safe only so)

STATE='lua local n=require("native"); local ffi=require("ffi"); print(("BOOTSTATE %d %d %s"):format(n.md_boot_level(), n.test.md_test_boot_unfinished(), ffi.string(n.md_boot_reason())))'
printf '%s\nwait 200\nlua local ffi=require("ffi"); ffi.cast("volatile int *", 0xFFFFFFF000)[0] = 1\nwait 3000\nquit 0\n' "$STATE" > "$OUT/bootguard-crash.cmd"
printf '%s\nwait 63000\nlua local f=io.open("SD:/minidexed.last-good.lua","rb"); print("KEPT", f ~= nil); if f then f:close() end\nlua os.remove("SD:/minidexed.last-good.lua")\nreset\nwait 100\nwait 63000\nlua print("KEPT AGAIN", io.open("SD:/minidexed.last-good.lua","rb") ~= nil)\nquit 0\n' "$STATE" > "$OUT/bootguard-stable.cmd"
printf '%s\nquit 0\n' "$STATE" > "$OUT/bootguard-state.cmd"
printf '%s\nlua require("main").SafeBootMs = 3000\nwait 9000\nquit 0\n' "$STATE" > "$OUT/bootguard-unused.cmd"
printf '%s\nlua require("main").SafeBootMs = 3000\nmidi 90 45 64\nmidi 80 45 00\nwait 9000\necho STILL HERE\nquit 0\n' "$STATE" > "$OUT/bootguard-used.cmd"

STATUS=0

card
for want in "0 0 $" "0 1 except: Synchronous exception" "1 2 except: Synchronous exception" \
	     "2 3 except: Synchronous exception"; do
	level=${want%% *}
	run=crash
	[ "$level" = 2 ] && run=used		# (once played, it does not restart: main.SafeBootMs)
	# (a halt ends the run before its quit: not a failure here)
	"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-$run.cmd" >/dev/null 2>&1 || true
	log="$OUT/bootguard-$run.log"
	check "boot at level $level" "$log" "BOOTSTATE $want"
	if [ "$level" != 0 ]; then
		check "level $level: the settings say so" "$log" "a safe boot \(level $level\)"
		check "level $level: the reason a problem" "$log" "boot: the last boot ended: except:"
	fi
done
check "level 2, played: it stays" "$log" "lua: STILL HERE"
"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-unused.cmd" >/dev/null 2>&1 || true
check "level 2, not used: a normal boot is tried" "$OUT/bootguard-unused.log" "a safe boot not used for 3 s"

# A halt in a Circle task: no other task goes on while the reason is written
# (the card's driver yields as it waits: the main loop ran on, and a task out
# of stack panicked again before the sector was written)
card
for how in 0 1; do
	printf 'lua require("native").test.md_test_task_fail(%s)\nwait 500\necho -- THE MAIN LOOP RAN ON\nquit 0\n' $how > "$OUT/bootguard-task.cmd"
	"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-task.cmd" >/dev/null 2>&1 || true
	if grep -q "lua: -- THE MAIN LOOP" "$OUT/bootguard-task.log"; then
		echo "bootguard: a halt in a task: FAILED (the main loop ran on)"
		STATUS=1
	fi
	"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-state.cmd" >/dev/null 2>&1 || true
	case $how in
	0) check "a panic in a task: the reason" "$OUT/bootguard-state.log" "BOOTSTATE 0 1 failing: A task's panic" ;;
	1) check "a task out of stack: the reason" "$OUT/bootguard-state.log" "BOOTSTATE [01] [23] sched: Task failing ran out of stack" ;;
	esac
done

# Boots that end with no reason written (a power cut; here a quit) count
# a half each: 4 of them for level 1
card
for want in "0 0 $" "0 1 $" "0 1 $" "0 2 $" "1 2 $"; do
	"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-state.cmd" >/dev/null 2>&1 || true
	check "silent endings: $want" "$OUT/bootguard-state.log" "BOOTSTATE $want"
done
# Counted down: the boot that halted before this one is cleared after 60 s
card
"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-crash.cmd" >/dev/null 2>&1 || true
"$TESTS/run-qemu.sh" -t 200 "$OUT/bootguard-stable.cmd" >/dev/null 2>&1 || STATUS=1
check "a boot after one that halted" "$OUT/bootguard-stable.log" "BOOTSTATE 0 1 except:"
check "60 s: the settings kept" "$OUT/bootguard-stable.log" "KEPT	true"
check "60 s after a full reset: its settings not" "$OUT/bootguard-stable.log" "KEPT AGAIN	false"
"$TESTS/run-qemu.sh" -t 40 "$OUT/bootguard-state.cmd" >/dev/null 2>&1 || STATUS=1
check "after a stable boot: normal" "$OUT/bootguard-state.log" "BOOTSTATE 0 0 $"

# Lua that stops again and again (its third time within 60 s, in safe mode):
# the Pi restarts by itself 10 s later, a boot that failed. The new boot says
# so (boot.cmd: what was typed is lost). (No banks nor screen: on a busy host
# a reset with them took most of the 10 s. On a very busy one it does without: run
# it again then)
card screen.enabled=false
mdeltree -i "$OUT/sd.img" ::/sysex ::/performance
cat > "$OUT/bootguard-boot.cmd" <<'EOF2'
lua if require("ffi").string(require("native").md_boot_reason()) ~= "" then print("RESTARTED", require("native").md_boot_level(), require("native").test.md_test_boot_unfinished()) require("console").execute("quit 0") end
EOF2
mmd -D s -i "$OUT/sd.img" ::/test 2>/dev/null
mcopy -o -i "$OUT/sd.img" "$OUT/bootguard-boot.cmd" ::/test/boot.cmd
for _ in 1 2 3; do printf "lua require('main').loop.ticks = 'x'\nwait 50\n"; done > "$OUT/bootguard-lua.cmd"
LUA_ERRORS_OK=1 LUA_STOP_OK=1 "$TESTS/run-qemu.sh" -t 90 "$OUT/bootguard-lua.cmd" >/dev/null || STATUS=1
check "Lua stopped for good: said" "$OUT/bootguard-lua.log" "Lua stopped again within 60 s, in safe mode: MIDI is not played. The Pi restarts in 10 s"
check "Lua stopped for good: the Pi restarts" "$OUT/bootguard-lua.log" "The last boot ended: Lua stopped again within 60 s, in safe mode"
check "Lua stopped for good: counted" "$OUT/bootguard-lua.log" "RESTARTED	0	1"

card	# (a fresh boot record for the tests after)
exit $STATUS
