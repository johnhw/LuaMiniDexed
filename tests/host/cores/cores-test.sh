#!/bin/bash
#
# The seam between the host and the synth cores (src/cores/README.md):
#   - the host's C++ includes no core's header by name but the three a core may have,
#     and names no class of Synth_Dexed's;
#   - the host's Lua requires no module of a core's but core, and knows no operators;
#   - each core has the files, and gives the functions, that the host uses; its
#     description is right (tools/corecheck.lua), and the square's has the square's C++'s names;
#   - all of a core is in its folder, by the names notes/synthcores.md has, and no core names another's files;
#   - the patch editor's modules import only core.js of site/js/core/;
#   - a TG that goes to another synth gives back what its voice had named (leave-test.lua);
#   - the core square's sound (cores-test.cpp): pitch, envelope, pedals, panic.
# Needs g++ and a host LuaJIT.
#
# Usage: tests/host/cores/cores-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
STATUS=0
bad() { echo "FAILED: $1"; STATUS=1; }

cd "$SRC"
HOST_CPP=$(git ls-files core audio lua_support midi net support | grep -E '\.(h|hpp|cpp|c)$')
Shared="coreparams.h coreapi.h"
for c in cores/*/; do
	c=${c%/}
	for f in core.mk tonegenerator.h "lua/${c#cores/}.lua"; do [ -f "$c/$f" ] || bad "$c has no $f"; done
	for f in $(cd "$c" && ls ./*.h | sed 's|^\./||'); do
		case " $Shared " in *" $f "*) continue ;; esac
		# shellcheck disable=SC2086
		grep -nE "#include *[\"<]$f[\">]" $HOST_CPP && bad "the host includes $c/$f"
	done
	for m in $(cd "$c/lua" && ls ./*.lua | sed 's|^\./||; s|\.lua$||'); do
		[ "$m" = "${c#cores/}" ] && continue
		grep -nE "require *\(?[\"']$m[\"']" lua/*.lua lua/menu/*.lua && bad "the host requires $c's $m"
	done
	"$LUAJIT" - "$c" <<'LUA' || STATUS=1
	package.path = "lua/?.lua;" .. arg[1] .. "/lua/?.lua;" .. package.path
	SYNTH_CORE = arg[1]:match("[^/]*$")
	local core, bad = require("cores").first, false
	for name, kind in pairs { Name = "string", NameSize = "number", MaxBank = "number", PerBank = "number",
		TGRows = "table", check = "table", CC = "table", VoiceKeys = "table", plays = "nil", read_tg = "function",
		write_tg = "function", json_voice = "function", voice = "function", sysex = "function",
		menus = "function", voice_target = "function", engine_target = "function" } do
		if type(core[name]) ~= kind then print(("FAILED: %s: %s is not a %s"):format(arg[1], name, kind)) bad = true end
	end
	if "cores/" .. core.Name ~= arg[1] then print("FAILED: " .. arg[1] .. ": its Name is " .. core.Name) bad = true end
	package.preload.lfs = function() return {} end
	require "perffile"			-- (its rows go in)
	os.exit(bad and 1 or 0)
LUA
	"$LUAJIT" "$REPO/tools/corecheck.lua" . "${c#cores/}" || bad "$c: its description"
done
# (each module of a kernel's by its name alone, whoever's it is)
for m in $({ ls lua/*.lua lua/3rdparty/*.lua cores/*/lua/*.lua ./*/lua/*.lua; } | sed 's|.*/||' | sort | uniq -d); do bad "two Lua modules are $m"; done
# (comments aside: they may take an operator as their example)
grep -nE "op%d|in_operator|[\"']OP[%\"']|\{op\}" lua/*.lua lua/menu/*.lua | grep -vE "^[^:]*:[0-9]+: *--" && bad "the host knows operators"
# shellcheck disable=SC2086
grep -nE '\b(Dexed::|FmCore|FmOpKernel|Dx7Note|synth_dexed\.h|dexed\.h|fm_[a-z_]+\.h)' $HOST_CPP && bad "the host names Synth_Dexed's"

# Where things are (notes/synthcores.md): a core's submodule is its upstream/, our diffs to it its patches/, and
# scavenged code its engine/ (the DX7's engine, ours since, is synth_dexed/); what is not a core's is none of these
layout() {	# (in src/ of a tree)
	local c d p
	while read -r p; do
		case $p in
		circle-stdlib|LuaJIT|src/*/upstream) ;;
		*) bad "the submodule $p: what others wrote is src/cores/NAME/upstream, or src/NAME/upstream" ;;
		esac
	done < <(cd .. && git ls-files -s | sed -n 's/^160000.*\t//p')
	for p in $(git ls-files patches | grep '\.diff$'); do
		case ${p#patches/} in circle-*|hostap-*|stdlib-*|luajit-*) ;; *) bad "src/$p is not the host's: a core's is in its patches/" ;; esac
	done
	for c in $(git ls-files -s cores | cut -f2 | cut -d/ -f2-3 | grep / | cut -d/ -f1 | sort -u); do
		for d in $(git ls-files -s "cores/$c" | cut -f2 | cut -d/ -f3- | sed 's|/.*|/|' | sort -u); do
			case $d in lua/|patches/|engine/|editor/|upstream) ;; synth_dexed/) [ "$c" = dexed ] || bad "src/cores/$c/$d: the DX7's" ;; */) bad "src/cores/$c/$d: not a folder that a core has" ;; esac
		done
		d=" $(git ls-files -s "cores/$c" | cut -f2 | cut -d/ -f3 | sort -u | tr '\n' ' ')"
		[[ $d == *" upstream "* && $d == *" engine "* ]] && bad "src/cores/$c has an upstream/ and an engine/"
		[[ $d == *" patches "* && $d != *" upstream "* ]] && bad "src/cores/$c has patches/ and no upstream/"
		git grep -hE '^[ \t]*#[ \t]*include' -- "cores/$c/*.h" "cores/$c/*.cpp" "cores/$c/*.S" "cores/$c/*.c" | grep -oE '(cores|\.\.)/[a-z0-9]+/' |
			grep -vx "cores/$c/" && bad "the core $c includes another's files"
		git grep -hoE "cores/[a-z0-9]+/" -- "cores/$c/core.mk" | grep -vx "cores/$c/" && bad "the core $c builds another's files"
		p=$(git ls-files "cores/*/lua/*.lua" | grep -v "^cores/$c/" | sed 's|.*/||; s|\.lua$||' | paste -sd '|')
		[ -n "$p" ] && git grep -nE "require *\\(?[\"']($p)[\"']" -- "cores/$c/lua/*.lua" && bad "the core $c requires another's module"
		[[ $d == *" patches "* && "$(git ls-files "cores/$c/patches/*.diff" | sed 's|.*/||' | sort)" != "$(sort "cores/$c/patches/series" 2>/dev/null)" ]] &&
			bad "src/cores/$c/patches/series does not name each diff there, and no other"
	done
	return 0
}
layout
# (it finds what is wrong: in a small tree, one of each)
W=$OUT/layout; mkdir -p "$W/src/patches" "$W"/src/cores/{a/{engine,patches,stuff},b/patches}
(cd "$W" && git init -q . && touch src/patches/{circle-x,a-x}.diff src/cores/a/{engine,patches,stuff}/x src/cores/b/patches/x &&
	mkdir -p src/cores/{a,b}/lua && echo '#include "../a/x.h"' > src/cores/b/b.cpp && echo 'require "amod"' > src/cores/b/lua/b.lua && touch src/cores/a/lua/amod.lua src/cores/b/patches/x.diff && git add . &&
	for p in LuaJIT a-lib src/cores/a/upstream; do git update-index --add --cacheinfo "160000,$(printf '%040d' 1),$p"; done)
FOUND=$(cd "$W/src" && layout | grep -c '^FAILED')
[ "$FOUND" = 8 ] || bad "the layout's check finds $FOUND of 8 mistakes"

# The patch editor: only core/core.js of its core's files
grep -nE "from '(\./|\.\./)core/" "$REPO"/patch_editor/site/js/*.js "$REPO"/patch_editor/site/js/ui/*.js | grep -v "core/core.js" &&
	bad "the patch editor imports a core's own file"

"$LUAJIT" "$HERE/leave-test.lua" || STATUS=1

need_cores square
g++ -O2 -std=c++14 -Wall -Icores/square "${TGNotes[@]}" \
	-o "$OUT/cores-test" "$HERE/cores-test.cpp" cores/square/tonegenerator.cpp
"$OUT/cores-test" || STATUS=1
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . square $("$OUT/cores-test" names) || bad "square: its names"
"$LUAJIT" "$REPO/tools/corecheck.lua" . square attack 2> /dev/null && bad "corecheck: names that are missing are not seen"
"$LUAJIT" "$REPO/tools/corecheck.lua" . square attack sustain decay release width 2>&1 | grep -q "decay: the C++ has sustain in its place (number 1)" || bad "corecheck: another order is not seen"
mkdir -p "$OUT/taken/cores/mono/lua" && ln -s "$SRC/lua" "$OUT/taken/lua"
echo 'return { name = "mono", name_size = 8, voice = { { "decay", "number", 1, min = 0, max = 9 } }, banks = { { name = "A", voices = { { name = "B" } } } } }' > "$OUT/taken/cores/mono/lua/mono.lua"
"$LUAJIT" "$REPO/tools/corecheck.lua" "$OUT/taken" mono 2>&1 | grep -q "a TG's setting" || bad "corecheck: a synth named as a TG's setting"
exit $STATUS
