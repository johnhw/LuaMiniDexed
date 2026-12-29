#!/bin/bash
#
# A new synth core (src/cores/quickstart.md): src/cores/NAME, a copy of the core square with
# its names, that builds and plays as it is.
#
# Usage: tools/new-core.sh NAME ["Label"]
#   NAME    small letters and digits, a letter first: its folder, its namespace in C++, the module
#           with its description, and its name in performance files, so for ever
#   Label   what people read (default: Name)
#
set -e
NAME=$1
LABEL=${2:-${NAME^}}
CORES=$(cd "$(dirname "$0")/../src/cores" && pwd)
[[ $NAME =~ ^[a-z][a-z0-9]*$ ]] || { sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 1; }
[ ! -e "$CORES/$NAME" ] || { echo "$CORES/$NAME is there already" >&2; exit 1; }
for d in "$CORES/../lua" "$CORES"/*/lua; do
	[ ! -e "$d/$NAME.lua" ] || { echo "$NAME: a Lua module has that name ($d)" >&2; exit 1; }
done

# (a library of LuaJIT's, which require would give; a name that C++'s own headers have)
case " string table math os io bit debug package coroutine jit ffi native " in *" $NAME "*) taken=1 ;; esac
if [ -n "$taken" ] || ! echo "namespace $NAME {}" |
	g++ -include math.h -include stdio.h -include stdlib.h -include string.h -fsyntax-only -xc++ - 2> /dev/null; then
	echo "$NAME: that name is Lua's or C++'s: another" >&2
	exit 1
fi
LABEL=$(printf %s "$LABEL" | sed 's/[\\"]/\\&/g; s/[&/\\]/\\&/g')	# (as text in Lua, then as sed's)

mkdir -p "$CORES/$NAME/lua"
cd "$CORES/$NAME"
cat > core.mk <<EOF
#
# The core $NAME (included by ../../Makefile)
#

OBJS += cores/$NAME/tonegenerator.o
EOF
# (the square's number of notes is a macro, for a test of its own: here a number. And it alone has no filter
# and compressor for all its notes: a new core has them, as every other)
for f in tonegenerator.h tonegenerator.cpp; do
	sed -e '/^#ifndef SQUARE_VOICES/,/^#endif/d' -e '/^\/\/ (false, false: /d' -e 's/SQUARE_VOICES, false, false/32/; s/SQUARE_VOICES/32/g' \
	    -e "s/namespace square/namespace $NAME/; s/SYNTH_CORE (square)/SYNTH_CORE ($NAME)/; s/(the core square)/(the core $NAME)/" \
	    -e "s/\"square %g/\"$NAME %g/; s/TSquareParam/TVoiceParam/" ../square/$f > $f
done
sed -e "s/^-- square.lua (the core square): .*/-- $NAME.lua (the core $NAME): what it is. Data only: what each/" \
    -e "s/name = \"square\", label = \"Pulse wave\"/name = \"$NAME\", label = \"$LABEL\"/" \
    -e '/^  tone = false,/d' -e 's/{ name = "Square", voices/{ name = "Factory", voices/; s/{ name = "Square" }/{ name = "Plain" }/' ../square/lua/square.lua > "lua/$NAME.lua"
cat > README.md <<EOF
# The synth core \`$NAME\`

What it sounds like, what it is made of, and what it cannot do. It is a draft.

| File | What |
|---|---|
| [\`core.mk\`](core.mk) | what to compile |
| [\`lua/$NAME.lua\`](lua/$NAME.lua) | the description, and the factory voices |
| [\`tonegenerator\`](tonegenerator.h) | the sound |
EOF
echo "src/cores/$NAME. To hear it: tools/hear/hear.sh $NAME; in the synth: SYNTH_CORE=$NAME tests/run-core.sh"
