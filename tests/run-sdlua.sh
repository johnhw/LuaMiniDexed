#!/bin/bash
#
# Copies of the Lua modules on the SD card (SD:/lua/, from lua/embed.py
# --sd, which qemu/make-sd.sh puts there with SD_LUA=copies) and the
# built-in ones as the fallback:
#
#   shipped  all of them there, unedited: the built-in ones are used, and that is said once
#   edited   an edited module (main.lua) is the one that runs
#   broken   a module that does not load (midi.lua): logged, and the
#            built-in one is used (not safe mode)
#   wordless a module that fails with an error that is no text
#   looping  config.lua loops at the boot (before the settings are read):
#            the watchdog stops it, and the built-in one is used (as for
#            any card module that fails as it loads; the loop
#            is interpreted: the watchdog cannot stop a compiled one)
#   update   an old build's midi.lua, unedited (as lua.restore_modules wrote it before a kernel update):
#            not used
#   update-edited  ... and edited: used, with a warning
#   stale    copies of lua-1.6, which do not say what they are, with another build's
#            SD:/lua/BUILD, and its MANIFEST: the unedited modules are not used
#   stale-edited  ... and an edited main.lua: that one is used
#   stale-nomanifest  ... without a MANIFEST: a warning, and all are used
#   none     no modules on the SD card: all built in (lua.restore_modules
#            is off: none is written)
#   restore  lua.restore_modules on: the missing modules (midi.lua,
#            inspect.lua) are written, as shipped; an edited one is kept
#   restore-all  ... none there: all are written
#
# Usage: tests/run-sdlua.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"
IMG=$OUT/sd.img

STATUS=0
# check CASE PATTERN...: each pattern is in the log (a leading ! : is not)
check() {
	local name=$1 ok=1 p
	shift
	for p in "$@"; do
		if [ "${p:0:1}" = "!" ]; then
			grep -aq -- "${p:1}" "$OUT/sdlua.log" && { echo "sdlua $name: has '${p:1}'"; ok=0; }
		else
			grep -aq -- "$p" "$OUT/sdlua.log" || { echo "sdlua $name: no '$p'"; ok=0; }
		fi
	done
	[ $ok = 1 ] && echo "sdlua $name: as expected" || STATUS=1
}
# no_modules: SD:/lua/ without the module copies (their folders too)
no_modules() {
	local d
	mdel -i "$IMG" ::/lua/*.lua ::/lua/BUILD
	for d in "$OUT"/sdlua/*/; do
		[ -d "$d" ] && mdeltree -i "$IMG" "::/lua/$(basename "$d")"
	done
}
run() {
	LUA_ERRORS_OK=1 "$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/sdlua.cmd" >/dev/null || STATUS=1
}

SD_LUA=copies card
run
check shipped "has unedited copies" "src	@lua/midi.lua	@lua/main.lua" "safe	0" "!another build" "!does not load"

{ echo 'print("edited main.lua")'; cat "$OUT/sdlua/main.lua"; } > "$OUT/sdlua-main.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-main.lua" ::/lua/main.lua
run
check edited "lua: edited main.lua" "src	@lua/midi.lua	@SD:/lua/main.lua" "safe	0" "!another build"

# (an error that is no text: said to have none, not what is at address 0)
echo 'error({ code = 1 })' > "$OUT/sdlua-midi.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-midi.lua" ::/lua/midi.lua
run
check wordless "SD:/lua/midi.lua failed: (an error with no text)" "src	@lua/midi.lua	@SD:/lua/main.lua" "safe	0"

echo 'local M = {' > "$OUT/sdlua-midi.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-midi.lua" ::/lua/midi.lua
run
check broken "SD:/lua/midi.lua does not load: the built-in module 'midi' is used" \
	"src	@lua/midi.lua	@SD:/lua/main.lua" "safe	0"

SD_LUA=copies card
{ echo 'jit.off(true, true) while true do end'; cat "$OUT/sdlua/config.lua"; } > "$OUT/sdlua-config.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-config.lua" ::/lua/config.lua
run
check looping "watchdog: Lua ran for over" "the built-in module 'config' is used" "safe	0"

# as_built TEXT: with the last line of a copy that nobody edited
as_built() {
	python3 -c 'import sys; h = 2166136261
for b in sys.argv[1].encode(): h = ((h ^ b) * 16777619) & 0xFFFFFFFF
print(sys.argv[1] + "--@ as built: %08X" % h)' "$1"
}
SD_LUA=copies card
as_built 'print("an old midi.lua")
return {}
' > "$OUT/sdlua-midi.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-midi.lua" ::/lua/midi.lua
run
check update "src	@lua/midi.lua	@lua/main.lua" "!an old midi.lua" "safe	0"
{ echo 'print("edited midi.lua")'; sed '$d' "$OUT/sdlua/midi.lua"; echo '--@ as built: 12345678'; } > "$OUT/sdlua-midi.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-midi.lua" ::/lua/midi.lua
run
check update-edited "SD:/lua/midi.lua was edited from another build's" "edited midi.lua" \
	"src	@SD:/lua/midi.lua	@lua/main.lua" "safe	0"

SD_LUA=copies card
rm -rf "$OUT/sdlua-old" && cp -r "$OUT/sdlua" "$OUT/sdlua-old"
(cd "$OUT/sdlua-old" && rm BUILD MANIFEST && find . -name '*.lua' -exec sed -i '$d' {} + &&
	find . -name '*.lua' -exec sha1sum {} + | sed 's|  ./|  |' > MANIFEST)
mcopy -s -o -i "$IMG" "$OUT"/sdlua-old/* ::/lua/
echo 00000000 > "$OUT/sdlua-build"
mcopy -o -i "$IMG" "$OUT/sdlua-build" ::/lua/BUILD
run
check stale "SD:/lua/ has the modules of another build (00000000" "has unedited copies" \
	"src	@lua/midi.lua	@lua/main.lua" "safe	0"
{ echo 'print("edited main.lua")'; cat "$OUT/sdlua-old/main.lua"; } > "$OUT/sdlua-oldmain.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-oldmain.lua" ::/lua/main.lua
run
check stale-edited "lua: edited main.lua" "src	@lua/midi.lua	@SD:/lua/main.lua" "safe	0"
mdel -i "$IMG" ::/lua/MANIFEST
run
check stale-nomanifest "SD:/lua/ has the modules of another build (00000000" "If they fail, start again" \
	"src	@SD:/lua/midi.lua	@SD:/lua/main.lua" "!has unedited copies" "safe	0"

SD_LUA=copies card
no_modules
run
check none "src	@lua/midi.lua	@lua/main.lua" "safe	0" "!another build" "!restored"

SD_LUA=copies card LuaRestoreModules=1
mdel -i "$IMG" ::/lua/midi.lua ::/lua/inspect.lua
mcopy -o -i "$IMG" "$OUT/sdlua-main.lua" ::/lua/main.lua
run
check restore "restored SD:/lua/midi.lua" "restored SD:/lua/inspect.lua" "!restored SD:/lua/main.lua" \
	"lua: edited main.lua" "safe	0"
rm -rf "$OUT/sdlua-back" && mkdir -p "$OUT/sdlua-back"
mcopy -i "$IMG" ::/lua/midi.lua ::/lua/inspect.lua ::/lua/main.lua "$OUT/sdlua-back/"
for f in midi inspect; do
	cmp -s "$OUT/sdlua/$f.lua" "$OUT/sdlua-back/$f.lua" || { echo "sdlua restore: $f.lua differs"; STATUS=1; }
done
cmp -s "$OUT/sdlua-main.lua" "$OUT/sdlua-back/main.lua" || { echo "sdlua restore: main.lua not kept"; STATUS=1; }

SD_LUA=copies card LuaRestoreModules=1
no_modules
run
check restore-all "restored SD:/lua/synth.lua" "src	@lua/midi.lua	@lua/main.lua" "safe	0"
rm -rf "$OUT/sdlua-back" && mkdir -p "$OUT/sdlua-back"
mcopy -s -i "$IMG" ::/lua "$OUT/sdlua-back/"
rm -rf "$OUT/sdlua-back/lua/tests" "$OUT/sdlua-back/lua/library"	# (the card's, not modules)
diff -r -x BUILD -x MANIFEST "$OUT/sdlua" "$OUT/sdlua-back/lua" > /dev/null || { echo "sdlua restore-all: SD:/lua/ is not as shipped"; STATUS=1; }

card	# back to the default (no copies)
exit $STATUS
