# tools/circle-build.sh: sourced by tools/build.sh, qemu/build.sh and
# tools/submod.sh (bash, at the top of the repository, with set -e and the
# toolchain on PATH): circle-stdlib with MiniDexed's changes and options. Sets CIRCLE_OPTIONS (every model's); then:
#
#   build_circle ARGS...      puts our diffs on (tools/patches.sh), configures circle-stdlib
#                             with ARGS and CIRCLE_OPTIONS, builds it and
#                             Circle's addons, and keeps the stamp
#   circle_is_built ARGS...   0 if the last build_circle had these ARGS,
#                             these options and these diffs
#   make_kernel               MiniDexed's own make, in src/; ended after BUILD_LIMIT (60m, say: the tests' set one)
# JOBS=N: N jobs at once in each make (default: as many as there are processors)
#   circle_own_paths          (run at once) a copied clone's paths made its own
#   circle_forget             the stamp gone: the next build is a whole one

CIRCLE_OPTIONS=(
	-o USE_PWM_AUDIO_ON_ZERO -o SAVE_VFP_REGS_ON_IRQ -o REALTIME
	-o SCREEN_DMA_BURST_LENGTH=1
	# Circle's delay loop calibration (a quarter of a second at boot)
	# only logs a "SpeedFactor"
	-o NO_CALIBRATE_DELAY
	# the SD card and USB drivers yield to other tasks while they wait, so
	# the main loop keeps playing during an FTP upload or a file save (all
	# of MiniDexed's file and USB work is in tasks on core 0)
	-o NO_BUSY_WAIT
	# Circle's USB audio driver is left out: some interfaces' descriptors
	# reach asserts in it (a halt, at every boot while plugged in). Ours is
	# src/audio/usbsound.h (notes/usb-audio.md)
	-o EXCLUDE_USB_AUDIO
	# nor is any of these: a mouse's or a touch panel's descriptors reach
	# asserts as well (a monitor with a touch panel, its USB lead plugged in)
	-o EXCLUDE_USB_TOUCHSCREEN -o EXCLUDE_USB_MOUSE -o EXCLUDE_USB_PRINTER
	-o EXCLUDE_USB_BLUETOOTH -o EXCLUDE_USB_SERIAL
	# Circle's own repeat of a PC keyboard's keys: Lua does its own
	-o NO_REPEAT_ENABLE
	# the heap's block sizes: a freed block bigger than the largest is lost
	# (Circle's heap), so Lua's are kept to 16 MB (luaengine.cpp)
	-o HEAP_BLOCK_BUCKET_SIZES=0x40,0x400,0x1000,0x4000,0x10000,0x40000,0x80000,0x100000,0x180000,0x200000,0x300000,0x400000,0x600000,0x800000,0xC00000,0x1000000
	--kernel-max-size 8	# (MB)
)

circle_stamp_file() { (cd circle-stdlib && realpath "$(git rev-parse --git-path minidexed-build)"); }

circle_stamp() {
	{
		echo "$@" "${CIRCLE_OPTIONS[@]}"
		git -C circle-stdlib rev-parse HEAD
		git -C circle-stdlib/libs/circle rev-parse HEAD
		git -C circle-stdlib/libs/circle/addon/wlan/hostap rev-parse HEAD
		cat src/patches/{series,{stdlib,circle,hostap}-*.diff}
	} | git hash-object --stdin
}

# circle-stdlib's Config.mk files hold the clone's own path. In one that was copied it is the other's, and a build
# here emptied that one's C library: made this one's (with their times, or make builds it all again)
circle_own_paths() {
	local here=$PWD was f time
	was=$(sed -n 's#^CIRCLEHOME = \(.*\)/circle-stdlib/libs/circle$#\1#p' circle-stdlib/Config.mk 2>/dev/null) || return 0	# (none yet: a fresh clone)
	[ -n "$was" ] && [ ! "$was" -ef "$here" ] || return 0
	echo "*** This clone was copied from $was: its paths made its own"
	time=$(mktemp)
	for f in circle-stdlib/Config.mk circle-stdlib/libs/circle/Config.mk; do
		[ -f "$f" ] || continue
		touch -r "$f" "$time"
		sed -i "s#$was/#$here/#g" "$f"
		touch -r "$time" "$f"
	done
	rm -f "$time"
}
circle_own_paths

circle_is_built() {
	[ -f circle-stdlib/libs/circle/Config.mk ] \
		&& [ "$(cat "$(circle_stamp_file)" 2>/dev/null)" = "$(circle_stamp "$@")" ]
}

make_kernel() {
	timeout --foreground "${BUILD_LIMIT:-0}" make -j"${JOBS:-$(nproc)}" && return
	local status=$?
	[ $status != 124 ] || echo "error: make was ended after $BUILD_LIMIT (BUILD_LIMIT): it hung, or this computer is very busy" >&2
	return $status
}

circle_forget() { rm -f "$(circle_stamp_file)"; }

build_circle() {
	circle_forget
	tools/patches.sh apply
	(cd circle-stdlib && (make mrproper || true) && ./configure "$@" "${CIRCLE_OPTIONS[@]}" && make -j"${JOBS:-$(nproc)}")
	local addon
	for addon in display wlan Properties; do
		(cd "circle-stdlib/libs/circle/addon/$addon" && (make clean || true) && make -j"${JOBS:-$(nproc)}")
	done
	circle_stamp "$@" > "$(circle_stamp_file)"
}
