# tools/circle-build.sh: sourced by tools/build.sh, qemu/build.sh and
# tools/submod.sh (bash, at the top of the repository, with set -e and the
# toolchain on PATH): circle-stdlib with MiniDexed's changes and options. Sets CIRCLE_OPTIONS (every model's); then:
#
#   build_circle ARGS...      applies the patches, configures circle-stdlib
#                             with ARGS and CIRCLE_OPTIONS, builds it and
#                             Circle's addons, and keeps the stamp
#   circle_is_built ARGS...   0 if the last build_circle had these ARGS,
#                             these options and these patches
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
	# USB audio is not used: left out of Circle (some audio interfaces'
	# descriptors reach asserts in Circle's USB audio parser: a halt, at
	# every boot while plugged in)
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
	-o KERNEL_MAX_SIZE=0x600000
)

# The patches (src/patches, described in notes/upstream_patches.md): each
# tree's tracked files are reset, then all applied in order: every change in
# it is these patches', and a patch changed since a tree had it, or one on
# top of another, could be neither taken off nor applied
apply_circle_patches() {
	local patches=$PWD/src/patches set dir p
	for set in stdlib:circle-stdlib circle:circle-stdlib/libs/circle \
		   hostap:circle-stdlib/libs/circle/addon/wlan/hostap; do
		dir=${set#*:}
		git -C "$dir" checkout -q -- .
		for p in "$patches/${set%%:*}"-*.diff; do
			git -C "$dir" apply "$p"
		done
	done
}

circle_stamp_file() { (cd circle-stdlib && realpath "$(git rev-parse --git-path minidexed-build)"); }

circle_stamp() {
	{
		echo "$@" "${CIRCLE_OPTIONS[@]}"
		git -C circle-stdlib rev-parse HEAD
		git -C circle-stdlib/libs/circle rev-parse HEAD
		cat src/patches/{stdlib,circle,hostap}-*.diff
	} | git hash-object --stdin
}

circle_is_built() {
	[ -f circle-stdlib/libs/circle/Config.mk ] \
		&& [ "$(cat "$(circle_stamp_file)" 2>/dev/null)" = "$(circle_stamp "$@")" ]
}

circle_forget() { rm -f "$(circle_stamp_file)"; }

build_circle() {
	circle_forget
	apply_circle_patches
	(cd circle-stdlib && (make mrproper || true) && ./configure "$@" "${CIRCLE_OPTIONS[@]}" && make -j)
	local addon
	for addon in display wlan Properties; do
		(cd "circle-stdlib/libs/circle/addon/$addon" && (make clean || true) && make -j)
	done
	circle_stamp "$@" > "$(circle_stamp_file)"
}
