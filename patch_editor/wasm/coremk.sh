# coremk.sh: sourced by build.sh and tests/native/native.sh: what both compile, and what a synth core does, as its
# core.mk says it to src/Makefile. $SRC: the src folder; $WASM: this one; $OUT: where cores/cores.h is.
#
#   ENGINE_FLAGS, ENGINE_FILES     the sound engine's, whichever cores there are (arrays)
#   core_mk NAME VARIABLE     the variable as its core.mk leaves it (OBJS, DEFINE; paths from src/)
#   core_files NAME           its sources, whole paths, one a line (for what is assembler, a .cpp of its name in the core's
#                             editor/); false, and why, if they are not all here. Our diffs are
#                             put on its submodule first, as the build does (src/cores/apply-patches.sh)

ENGINE_FLAGS=(-D__circle__ -I"$WASM/shim" -I"$WASM/shim/cores" -include "$WASM/shim/config_wasm.h" -I"$OUT" -I"$SRC" -I"$SRC/audio"
	-I"$SRC/audio/dsp/compat" -I"$SRC/core" -I"$SRC/support" -std=gnu++17)
ENGINE_FILES=("$WASM/engine.cpp" "$SRC"/core/{synthengine,effects}.cpp "$SRC"/audio/{curves,overdrive,tgfilter,tgtone}.cpp "$SRC"/audio/effect_*.cpp)

core_mk() {
	printf 'include cores/%s/core.mk\nprint-it:\n\t@echo $(%s)\n' "$1" "$2" | make -s --no-print-directory -C "$SRC" -f - print-it
}
core_files() {
	local o f
	if [ -f "$SRC/cores/$1/patches/series" ]; then
		[ -e "$SRC/cores/$1/upstream/.git" ] || { echo "$1: its submodule, src/cores/$1/upstream, is not checked out" >&2; return 1; }
		[ "$(sh "$SRC/cores/apply-patches.sh" "$1")" = yes ] || { echo "$1: our diffs do not go on its upstream/" >&2; return 1; }
	fi
	for o in $(core_mk "$1" OBJS); do
		f=$(ls "$SRC/cores/$1/editor/$(basename "${o%.o}")".cpp "$SRC/${o%.o}".cpp "$SRC/${o%.o}".cc "$SRC/${o%.o}".c 2>/dev/null | head -1)
		[ -n "$f" ] || { echo "$1: nothing to compile for $o" >&2; return 1; }
		echo "$f"
	done
}
