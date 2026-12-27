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
STATUS=0
bad() { echo "FAILED: $1"; STATUS=1; }

Headers="assert float inttypes limits math stdalign stdbool stddef stdint string tgmath cmath cstddef cstdint cstring cfloat climits"
Calls="mem(cpy|set|move|cmp)|(sin|cos|tan|asin|acos|atan|atan2|sinh|cosh|tanh|exp|exp2|expm1|log|log2|log10|log1p|pow|sqrt|cbrt|hypot|fabs|floor|ceil|round|lround|lrint|rint|trunc|fmod|fmin|fmax|ldexp|frexp|copysign)f?"

engine() {
	local dir=$1 prefix=$2 f o w; w=$(mktemp -d); trap 'rm -rf "$w"' RETURN
	for f in README.md LICENSE PROVENANCE.md; do [ -f "$dir/$f" ] || bad "$dir has no $f"; done
	grep -qE '\b[0-9a-f]{40}\b' "$dir/PROVENANCE.md" 2>/dev/null || bad "$dir/PROVENANCE.md does not say which commit it is from"
	cp -r "$dir" "$w/engine"		# (so that ../ leads nowhere)
	while read -r f; do
		while read -r h; do
			h=${h%.h}; [[ " $Headers " == *" $h "* ]] || bad "$dir/$f includes <$h>"
		done < <(sed -n 's/^[ \t]*#[ \t]*include[ \t]*<\([^>]*\)>.*/\1/p' "$w/engine/$f")
	done < <(cd "$w/engine" && find . -name '*.[ch]' -o -name '*.cpp' | sed 's|^\./||' | grep -v '^tools/')
	mkdir "$w/o"
	while read -r f; do
		o=$w/o/$(echo "$f" | tr / _).o
		case $f in *.c) set -- gcc -std=c99 ;; *) set -- g++ -std=c++14 -fno-exceptions -fno-rtti ;; esac
		(cd "$w/engine" && "$@" -O2 -Wall -fno-pie -fno-stack-protector -I. -c -o "$o" "$f") || bad "$dir/$f does not compile by itself"
	done < <(cd "$w/engine" && find . -name '*.c' -o -name '*.cpp' | sed 's|^\./||' | grep -v '^tools/')
	compgen -G "$w/o/*.o" > /dev/null || { bad "$dir: nothing compiled"; return; }
	nm -C "$w"/o/*.o | awk '$2 ~ /^[bBdDC]$/ { $1 = $2 = ""; print }' | sort -u > "$w/state"
	[ ! -s "$w/state" ] || bad "$dir has state of its own:$(tr '\n' ' ' < "$w/state")"
	nm "$w"/o/*.o | awk 'NF == 3 && $2 ~ /^[A-Z]$/ { print $3 }' | sort -u > "$w/has"
	nm -u "$w"/o/*.o | awk '$1 == "U" { print $2 }' | sort -u | comm -23 - "$w/has" | grep -vxE "$Calls" > "$w/needs"
	[ ! -s "$w/needs" ] || bad "$dir needs what it should not:$(printf ' %s' $(cat "$w/needs"))"
	nm -C "$w"/o/*.o | awk 'NF >= 3 && $2 ~ /^[TRVW]$/ { $1 = $2 = ""; sub(/^ */, ""); print }' | grep -v "^$prefix" | sort -u > "$w/names"
	[ ! -s "$w/names" ] || bad "$dir: names that do not begin with $prefix:$(printf ' %s' $(cat "$w/names"))"
}

clash() {
	local cores=$1 nm=${2:-nm} c w host; w=$(mktemp -d); trap 'rm -rf "$w"' RETURN
	host=$(cat "$cores"/../{audio,core,support,lua_support}/*.h 2>/dev/null | sed -nE 's/^[ \t]*(class|struct) ([A-Za-z_]+).*/\2/p' | sort -u | tr '\n' '|')
	for c in "$cores"/*/; do
		find "$c" -name '*.o' -exec "$nm" -C --defined-only {} + 2>/dev/null |
			awk '$2 ~ /^[A-Zuvw]$/ { $1 = $2 = ""; sub(/^ */, ""); print }' | sort -u
	done | sort | uniq -d | sed -E 's/^(typeinfo name|typeinfo|vtable|VTT|guard variable) for //' |
		grep -vE "^(${host}std|__gnu_cxx|DW\.ref)(::|<|\.|$)" | sort -u > "$w/both"
	[ ! -s "$w/both" ] || { bad "two synth cores define the same:"; sed 's/^/  /' "$w/both"; }
}

case $1 in
engine) [ $# = 3 ] || exit 2; engine "${2%/}" "$3" ;;
clash) [ $# -ge 2 ] || exit 2; clash "${2%/}" "$3" ;;
*) sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 2 ;;
esac
exit $STATUS
