#!/bin/bash
#
# A new synth core (src/cores/quickstart.md): src/cores/NAME, made of new-core/ with its names (@NAME@,
# @LABEL@ there), that builds and plays as it is.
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

command -v g++ > /dev/null || { echo "new-core.sh needs g++ (to see that the name is free in C++)" >&2; exit 1; }
# (a library of LuaJIT's, which require would give; a name that C++'s own headers have)
case " string table math os io bit debug package coroutine jit ffi native " in *" $NAME "*) taken=1 ;; esac
if [ -n "$taken" ] || ! echo "namespace $NAME {}" |
	g++ -include math.h -include stdio.h -include stdlib.h -include string.h -fsyntax-only -xc++ - 2> /dev/null; then
	echo "$NAME: that name is Lua's or C++'s: another" >&2
	exit 1
fi
LABEL=$(printf %s "$LABEL" | sed 's/[\\"]/\\&/g; s/[&/\\]/\\&/g')	# (as text in Lua, then as sed's)

TEMPLATE=$(cd "$(dirname "$0")" && pwd)/new-core
mkdir -p "$CORES/$NAME/lua"
cd "$CORES/$NAME"
for f in "$TEMPLATE"/*; do
	to=${f##*/}
	[ "$to" != core.lua ] || to=lua/$NAME.lua
	sed "s/@NAME@/$NAME/g; s/@LABEL@/$LABEL/" "$f" > "$to"
done
cat > README.md <<EOF
# The synth core \`$NAME\`

<!-- In the lists: what it is, in a few words -->
What it sounds like, what it is made of, and what it cannot do. It is a draft.

| File | What |
|---|---|
| [\`core.mk\`](core.mk) | what to compile |
| [\`lua/$NAME.lua\`](lua/$NAME.lua) | the description, and the factory voices |
| [\`tonegenerator\`](tonegenerator.h) | the sound |
| \`params.h\` | its parameters' numbers and names for the C++, made of the Lua at each build |
EOF
echo "src/cores/$NAME. To hear it: tools/hear/hear.sh $NAME; in the synth: SYNTH_CORE=$NAME tests/run-core.sh"
