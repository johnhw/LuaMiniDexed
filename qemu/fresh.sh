#!/bin/bash
#
# Whether QEMU's kernel (src/kernel8.img) has the source as it is now: the Lua is inside it, so after an edit in src/
# a run without a build shows what the old code did. Names some of the files that are newer than the kernel.
#
# Usage: qemu/fresh.sh     Exit status 0 if it has, 1 if not, or if there is no kernel
#
cd "$(dirname "$0")/../src" || exit 1
[ -f kernel8.img ] || { echo "no QEMU kernel (src/kernel8.img): run qemu/build.sh" >&2; exit 1; }
# (not what others wrote, changed by our diffs alone, nor what a build makes; config/ goes on the card)
NEWER=$(find . \( -name upstream -o -name luajit-host -o -name luaz -o -path ./config \) -prune -o -type f \
	\( -name '*.lua' -o -name '*.cpp' -o -name '*.cc' -o -name '*.c' -o -name '*.h' -o -name '*.S' -o -name '*.mk' -o -name Makefile -o -name '*.diff' -o -name series \) \
	! -name luamodules.S ! -name buildinfo.lua ! -name cores.h ! -name optionalapi.h ! -name fm_fast_loops.S -newer kernel8.img -print | sed 's|^\./||')
[ -z "$NEWER" ] && exit 0
echo "src/kernel8.img is older than $(echo "$NEWER" | head -3 | paste -sd' ')$([ "$(echo "$NEWER" | wc -l)" -le 3 ] || echo " ..."): run qemu/build.sh (the Lua is inside the kernel)" >&2
exit 1
