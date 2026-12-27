#!/bin/bash
#
# Copies of the Lua modules on the SD card (SD:/lua/, from lua/embed.py
# --sd, which qemu/make-sd.sh puts there with SD_LUA=copies) and the
# built-in ones as the fallback:
#
#   shipped  all modules from the SD card, no warning
#   edited   an edited module (main.lua) is the one that runs
#   broken   a module that does not load (midi.lua): logged, and the
#            built-in one is used (not safe mode)
#   wordless a module that fails with an error that is no text
#   looping  config.lua loops at the boot (before the settings are read):
#            the watchdog stops it, and the built-in one is used (as for
#            any card module that fails as it loads; the loop
#            is interpreted: the watchdog cannot stop a compiled one)
#   stale    SD:/lua/BUILD of another build, with its MANIFEST: the
#            unedited modules are not used (the built-in ones are)
#   stale-edited  ... and an edited main.lua: that one is used
#   stale-nomanifest  ... without a MANIFEST: a warning, and all are used
#   none     no modules on the SD card: all built in (lua.restore_modules
#            is off: none is written)
#   restore  lua.restore_modules on: the missing modules (midi.lua,
#            inspect.lua) are written, as shipped; an edited one is kept
#   restore-all  ... none there: all are written, and SD:/lua/BUILD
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
check shipped "src	@SD:/lua/midi.lua	@SD:/lua/main.lua" "safe	0" "!another build" "!does not load"

{ echo 'print("edited main.lua")'; cat "$OUT/sdlua/main.lua"; } > "$OUT/sdlua-main.lua"
mcopy -o -i "$IMG" "$OUT/sdlua-main.lua" ::/lua/main.lua
run
check edited "lua: edited main.lua" "src	@SD:/lua/midi.lua	@SD:/lua/main.lua" "safe	0"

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

SD_LUA=copies card
echo 00000000 > "$OUT/sdlua-build"
mcopy -o -i "$IMG" "$OUT/sdlua-build" ::/lua/BUILD
run
check stale "SD:/lua/ has the modules of another build (00000000" "the unedited ones are not used" \
	"SD:/lua/midi.lua is build 00000000's, unedited" "src	@lua/midi.lua	@lua/main.lua" \
	"!is edited" "safe	0"
mcopy -o -i "$IMG" "$OUT/sdlua-main.lua" ::/lua/main.lua
run
check stale-edited "SD:/lua/main.lua is edited, or not build 00000000's: it is used" \
	"lua: edited main.lua" "src	@lua/midi.lua	@SD:/lua/main.lua" "safe	0"
mdel -i "$IMG" ::/lua/MANIFEST
run
check stale-nomanifest "SD:/lua/ has the modules of another build (00000000" "if they fail, copy" \
	"src	@SD:/lua/midi.lua	@SD:/lua/main.lua" "!unedited" "safe	0"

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
diff -r "$OUT/sdlua" "$OUT/sdlua-back/lua" > /dev/null || { echo "sdlua restore-all: SD:/lua/ is not as shipped"; STATUS=1; }

card	# back to the default (no copies)
exit $STATUS
