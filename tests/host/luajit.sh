# tests/host/luajit.sh: sourced by the host tests and tools that run Lua on
# the host. Sets LUAJIT to a host LuaJIT, the first found of:
#   $LUAJIT                          (set by the caller)
#   src/luajit-host/src/luajit       (the build makes it, for the modules'
#                                     bytecode: src/LuaJIT.mk; or
#                                     make -C src luajit-host/src/luajit)
#   ~/build/luajit-host/src/luajit   (a plain clone of the same LuaJIT commit)
#   luajit on PATH
# and exits the caller with status 1 if there is none.
if [ -z "$LUAJIT" ]; then
	for LUAJIT in "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/src/luajit-host/src/luajit" \
		"$HOME/build/luajit-host/src/luajit" "$(command -v luajit)"; do
		[ -x "$LUAJIT" ] && break
	done
fi
if [ ! -x "$LUAJIT" ]; then
	echo "no host LuaJIT: build first (qemu/build.sh, or make -C src luajit-host/src/luajit), or set LUAJIT" >&2
	exit 1
fi
