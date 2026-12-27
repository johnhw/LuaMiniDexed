# coremk.sh: sourced by build.sh and tests/native/native.sh: what a synth core compiles, as its core.mk says it to
# src/Makefile. $SRC: the src folder.
#
#   core_mk NAME VARIABLE     the variable as its core.mk leaves it (OBJS, DEFINE; paths from src/)
#   core_files NAME           its sources, whole paths, one a line

core_mk() {
	printf 'include cores/%s/core.mk\nprint-it:\n\t@echo $(%s)\n' "$1" "$2" | make -s --no-print-directory -C "$SRC" -f - print-it
}
core_files() {
	local o f
	for o in $(core_mk "$1" OBJS); do
		f=$(ls "$SRC/${o%.o}".cpp "$SRC/${o%.o}".cc "$SRC/${o%.o}".c 2>/dev/null | head -1)
		[ -n "$f" ] || { echo "$1: nothing to compile for $o" >&2; return 1; }
		echo "$f"
	done
}
