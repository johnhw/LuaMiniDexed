#!/bin/bash
#
# Two checks of the synth cores' C and C++ (notes/synthcores.md):
#
# Usage: tools/corecode.sh engine DIR PREFIX
#            DIR, a core's engine/, stands alone: it compiles with nothing but its own files and the C
#            library's headers, has no state outside what it is given, calls only arithmetic and memcpy's like,
#            its public names begin with PREFIX, and it says where it is from (PROVENANCE.md, with the commit)
#        tools/corecode.sh clash CORES [NM]
#            no two cores' objects in CORES (src/cores, after a build with several) define the same thing. The linker
#            says so of functions, but takes one of two classes' inline functions, or tables, without a word.
#            What is the host's, in its headers, they may share. NM: the toolchain's nm (default nm)
#
# Exit status 0 if all is well.
#
. "$(dirname "$0")/toolchain.sh"
STATUS=0
bad() { echo "FAILED: $1"; STATUS=1; }

Headers="float inttypes limits math stdalign stdbool stddef stdint string tgmath cmath cstddef cstdint cstring cfloat climits arm_neon"
Calls="mem(cpy|set|move|cmp)|(sin|cos|sincos|tan|asin|acos|atan|atan2|sinh|cosh|tanh|exp|exp2|expm1|log|log2|log10|log1p|pow|sqrt|cbrt|hypot|fabs|floor|ceil|round|lround|lrint|rint|trunc|fmod|fmin|fmax|ldexp|frexp|copysign)f?"

# Its sources, and with "all" its headers too; not what makes its tables
files() { (cd "$1" && find . -name '*.c' -o -name '*.cpp' -o -name '*.cc' -o -name "${2:+*.h}" | sed 's|^\./||' | grep -v '^tools/'); }

engine() {
	local dir=$1 prefix=$2 f h w to; w=$(mktemp -d); trap 'rm -rf "$w"' RETURN
	for f in README.md LICENSE PROVENANCE.md; do [ -f "$dir/$f" ] || bad "$dir has no $f"; done
	grep -qE '\b[0-9a-f]{40}\b' "$dir/PROVENANCE.md" 2>/dev/null || bad "$dir/PROVENANCE.md does not say which commit it is from"
	cp -r "$dir" "$w/engine"		# (so that ../ leads nowhere)
	while read -r f; do
		while read -r h; do
			[[ " $Headers " == *" ${h%.h} "* ]] || bad "$dir/$f includes <$h>"
		done < <(sed -n 's/^[ \t]*#[ \t]*include[ \t]*<\([^>]*\)>.*/\1/p' "$w/engine/$f")
	done < <(files "$w/engine" all)
	objects "$dir" "$prefix" "$w" ""
	# (and for a Pi, whose NEON code no computer compiles)
	if (use_toolchain aarch64-none-elf) > /dev/null 2>&1; then
		use_toolchain aarch64-none-elf; objects "$dir" "$prefix" "$w" aarch64-none-elf-
	fi
}

objects() {	# DIR PREFIX WORK TOOLCHAIN-
	local dir=$1 prefix=$2 w=$3 to=$4 f; rm -rf "$w/o"; mkdir "$w/o"
	while read -r f; do
		case $f in *.c) set -- "${to}gcc" -std=c99 ;; *) set -- "${to}g++" -std=c++14 -fno-exceptions -fno-rtti ;; esac
		# (Ubuntu's gcc has checks of its C library's put in by itself, as __memcpy_chk; a Pi's has not)
		(cd "$w/engine" && "$@" -O2 -U_FORTIFY_SOURCE -Wall -fno-pie -fno-stack-protector -I. -c -o "$w/o/$(echo "$f" | tr / _).o" "$f") ||
			bad "$dir/$f does not compile by itself${to:+ ($to)}"
	done < <(files "$w/engine")
	compgen -G "$w/o/*.o" > /dev/null || { bad "$dir: nothing compiled"; return; }
	"${to}nm" -C "$w"/o/*.o | awk '$2 ~ /^[bBdDCuV]$/ && !(/ V / && !/guard variable/) { $1 = $2 = ""; print }' | sort -u > "$w/state"
	[ ! -s "$w/state" ] || bad "$dir has state of its own:$(tr '\n' ' ' < "$w/state")"
	"${to}nm" "$w"/o/*.o | awk 'NF == 3 && $2 ~ /^[A-Zu]$/ { print $3 }' | sort -u > "$w/has"
	"${to}nm" -u "$w"/o/*.o | awk '$1 == "U" { print $2 }' | sort -u | comm -23 - "$w/has" | grep -vxE "$Calls" > "$w/needs"
	[ ! -s "$w/needs" ] || bad "$dir needs what it should not:$(printf ' %s' $(cat "$w/needs"))"
	"${to}nm" -C "$w"/o/*.o | awk 'NF >= 3 && $2 ~ /^[TRVW]$/ { $1 = $2 = ""; sub(/^ */, ""); print }' |
		grep -vE "(^| )(${prefix}|${prefix%_}::)" | sort -u > "$w/names"
	[ ! -s "$w/names" ] || bad "$dir: names that do not begin with $prefix:$(printf ' %s' $(cat "$w/names"))"
}

symbols() { sed -E 's/^(typeinfo name|typeinfo|vtable|VTT|guard variable|construction vtable) for //' | sort -u; }

clash() {
	local cores=$1 nm=${2:-nm} c w host n=0; w=$(mktemp -d); trap 'rm -rf "$w"' RETURN
	command -v "$nm" > /dev/null || { bad "no $nm"; return; }
	host=$(cat "$cores"/../{audio,core,support,lua_support}/*.h 2>/dev/null | sed -nE 's/^[ \t]*(template *<[^>]*> *)?(class|struct) ([A-Za-z_0-9]+).*/\3/p' | sort -u | tr '\n' '|')
	for c in "$cores"/*/; do
		[ -n "$(find "$c" -name '*.o' -print -quit)" ] || continue
		n=$((n + 1)); c=${c%/}
		find "$c" -name '*.o' -exec "$nm" -C --defined-only {} + 2>/dev/null |
			awk '$2 ~ /^[A-Zuvw]$/ { $1 = $2 = ""; sub(/^ */, ""); print }' | symbols > "$w/$(basename "$c").all"
		# (upstream's code knows nothing of the host: a class of the host's name there is another class)
		[ ! -d "$c/upstream" ] || find "$c/upstream" -name '*.o' -exec "$nm" -C --defined-only {} + 2>/dev/null |
			awk '$2 ~ /^[A-Zuvw]$/ { $1 = $2 = ""; sub(/^ */, ""); print }' | symbols | grep -E "^(${host%|})(::|<|$)" > "$w/host"
		[ ! -s "$w/host" ] || { bad "$c/upstream has a class of the host's name:"; sed 's/^/  /' "$w/host"; }
		rm -f "$w/host"
	done
	[ $n -ge 2 ] || { bad "$cores: the objects of $n cores: build a kernel with several first"; return; }
	sort "$w"/*.all | uniq -d | grep -vE "^(${host}std|__gnu_cxx|DW\.ref)(::|<|\.|$)" > "$w/both"
	[ ! -s "$w/both" ] || { bad "two synth cores define the same:"; sed 's/^/  /' "$w/both"; }
}

case $1 in
engine) [ $# = 3 ] || exit 2; engine "${2%/}" "$3" ;;
clash) [ $# -ge 2 ] || exit 2; clash "${2%/}" "$3" ;;
*) sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 2 ;;
esac
exit $STATUS
