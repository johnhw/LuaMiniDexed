# coremk.sh: sourced by build.sh and tests/native/native.sh: what a synth core compiles, as its core.mk says it to
# src/Makefile. $SRC: the src folder.
#
#   core_mk NAME VARIABLE     the variable as its core.mk leaves it (OBJS, DEFINE; paths from src/)
#   core_files NAME           its sources, whole paths, one a line; false, and why, if they are not all here. Our diffs are
#                             put on its submodule first, as the build does (src/cores/apply-patches.sh)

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
		f=$(ls "$SRC/${o%.o}".cpp "$SRC/${o%.o}".cc "$SRC/${o%.o}".c 2>/dev/null | head -1)
		[ -n "$f" ] || { echo "$1: nothing to compile for $o" >&2; return 1; }
		echo "$f"
	done
}
