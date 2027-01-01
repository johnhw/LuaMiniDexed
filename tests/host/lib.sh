# tests/host/lib.sh: sourced by the host tests in folders
# (tests/host/NAME/NAME-test.sh). Turns on set -e and sets:
#   HERE   the test's folder
#   REPO, SRC (REPO/src), DEXED (the DX7's engine), CIRCLE
#   OUT    a work folder, removed at the end
#   Dexed, Engine   the sources of the DX7's engine alone, and of the sound engine
#   HostFlags   g++'s for code that needs Circle's headers: the render tool's
#               (tools/render/hostinc) stand in for them; Synth_Dexed's, and src/audio (its overdrive.h)
# Then:
#   need_upstream CORE   that core's submodule, src/cores/CORE/upstream, patched as the build does;
#                 the test is skipped (77) if it is not checked out.
#   need_cores NAME...   cores/cores.h for a build with these synth cores, in OUT, which goes
#                 before SRC among g++'s -I; and
#   TGNotes       what g++ is given for a synth core on audio/tgnotes.h beside its own files: the folders
#                 with the headers, and the host's C++ it needs
#   Cores         every synth core there is (src/cores/*/core.mk), the DX7's too
#   core_sources NAME...   the files that these compile, a line each, as their core.mk say: all but the natives for
#                 their own Lua (coreapi.cpp, coretest.cpp), which need the kernel. Not for the DX7's: Dexed has them
#   need_circle   the same for Circle, whose committed files a test reads
#                 (its working tree is not touched), with
#   "$PATCHES" copy circle DIR PATH...    those files and folders of it as we build them, in DIR; or
#   "$PATCHES" upstream circle ...        as they are without our diffs (tools/patches.sh)
#   make_api      OUT/api.lua, what the made-up Pis (menus/world.lua, perfs/world.lua) know from C++: world/api.cpp.
#                 After need_cores

set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
SRC=$REPO/src
DEXED=$REPO/src/cores/dexed/synth_dexed
CIRCLE=$REPO/circle-stdlib/libs/circle
PATCHES=$REPO/tools/patches.sh
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
# The DX7's engine (Synth_Dexed), and the host's files it uses: the overdrive and the filter; and the sound engine's
# (core/synthengine.cpp), whichever cores there are, the DX7's own not among them
mapfile -t Dexed < <(ls "$DEXED"/*.cpp; sh "$SRC/audio/sources.sh" fx)
mapfile -t Engine < <(ls "$SRC"/core/{synthengine,effects}.cpp "$SRC"/audio/effect_*.cpp; sh "$SRC/audio/sources.sh" engine)
HostFlags=(-O2 -std=c++14 -w -D__circle__ -DRASPPI=4 -I"$REPO/tools/render/hostinc" -I"$SRC/audio/dsp/compat" -I"$DEXED" -I"$SRC/audio")

Cores=$(ls "$SRC"/cores/*/core.mk | sed 's|/core\.mk$||; s|.*/||' | tr '\n' ' ')

skip() { echo "skipped: $1"; exit 77; }

core_sources() {
	local c o e f
	for c in "$@"; do
		for o in $(cd "$SRC" && printf 'include cores/%s/core.mk\nall_objects: ; @echo $(OBJS)\n' "$c" | make -s --no-print-directory -f - all_objects); do
			case $o in */coreapi.o|*/coretest.o) continue ;; esac
			f=
			for e in cpp cc c S; do [ -e "$SRC/${o%.o}.$e" ] && { f=$SRC/${o%.o}.$e; break; }; done
			[ -n "$f" ] || { echo "FAILED: src/cores/$c/core.mk: $o is made of no file" >&2; return 1; }
			echo "$f"
		done
	done
}

need_upstream() {
	[ -e "$SRC/cores/$1/upstream/.git" ] || skip "the submodule src/cores/$1/upstream is not checked out"
	[ "$(sh "$SRC/cores/apply-patches.sh" "$1")" = yes ] || {
		echo "FAILED: src/cores/$1: the diffs do not go on its upstream/"
		exit 1
	}
}

need_cores() {
	mkdir -p "$OUT/cores"
	sh "$SRC/cores/cores.sh" "$SRC/cores" "$@" > "$OUT/cores/cores.h"
	TGNotes=(-I"$REPO/tests/host/tgqueue/inc" -I"$REPO/tools/render/hostinc" -I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC"
		$(sh "$SRC/audio/sources.sh" tg))
}

need_circle() {
	git -C "$CIRCLE" cat-file -e HEAD:addon/display/chardevice.cpp 2>/dev/null ||
		skip "the Circle submodule is not checked out"
}

make_api() {
	need_circle
	[ -e "$CIRCLE/addon/wlan/hostap/wpa_supplicant" ] || skip "Circle's submodule hostap is not checked out"
	"$PATCHES" copy circle "$OUT/circle" include addon
	g++ -std=gnu++17 -w -D__circle__=1 -DRASPPI=4 -DAARCH=64 -DSTDLIB_SUPPORT=3 -DARM_ALLOW_MULTI_CORE -I"$REPO/tests/hostkernel/inc" \
		-I"$OUT" -I"$SRC/audio/dsp/compat" -I"$SRC" -I"$SRC"/{core,audio,midi,support,lua_support} -I"$OUT"/circle/{include,addon} -idirafter "$CIRCLE/addon" \
		"$REPO/tests/host/world/api.cpp" -o "$OUT/api"
	"$OUT/api" > "$OUT/api.lua"
}
