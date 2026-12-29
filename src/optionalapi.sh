#!/bin/sh
#
# optionalapi.h, for a kernel with these optional parts (notes/optional-parts.md): the types and natives that each gives to
# Lua, from its NAME/NAMEapi.h, for lua_support/luaapi.h. src/Makefile writes it; with no part there is none.
# (Not "features.h": the C library has one, and src/ is on the include path)
#
# Usage: optionalapi.sh NAME...	(in src/; to stdout)
#
echo "// Made by src/optionalapi.sh: do not edit"
TYPES= FUNCTIONS=
for f in "$@"; do
	[ -f "$f/${f}api.h" ] || continue
	NAME=$(echo "$f" | tr a-z A-Z)
	echo "#include \"$f/${f}api.h\""
	TYPES="$TYPES ${NAME}_TYPES" FUNCTIONS="$FUNCTIONS ${NAME}_FUNCTIONS (X)"
done
echo "#define FEATURE_TYPES$TYPES"
echo "#define FEATURE_FUNCTIONS(X)$FUNCTIONS"
