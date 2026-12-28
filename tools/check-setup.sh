#!/bin/bash
#
# Whether this computer has what the build and the tests need (notes/build.md, One-time setup), by what needs
# it: a missing piece is found here in a second, not as a test that fails an hour into a tranche with words that
# point elsewhere ("QEMU printed nothing", "cannot create directory").
#
# Usage: tools/check-setup.sh [--fetch] [light | medium | full | release]     (default: full; each includes those before it)
#   --fetch   first get what needs no root: the Arm toolchains, clang-tidy, and for a release Emscripten (some
#             minutes, 1.5 GB with Emscripten). Packages are the system's: it names them, with apt's line
#
# Exit status 0 if all that the tranche asked for needs is there; 1 if not (each missing piece is named, with
# how to get it).
#
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/tools/toolchain.sh"
FETCH=
[ "$1" = --fetch ] && { FETCH=1; shift; }
WANT=${1:-full}
case $WANT in light) LEVEL=1 ;; medium) LEVEL=2 ;; full) LEVEL=3 ;; release) LEVEL=4 ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 1 ;; esac
MISSING=0

if [ -n "$FETCH" ] && [ "$LEVEL" -ge 2 ]; then
	for t in aarch64-none-elf $([ "$LEVEL" -ge 3 ] && echo arm-none-eabi); do
		(use_toolchain "$t") || fetch_toolchain "$t" || echo "check-setup: the $t toolchain did not come" >&2
	done
	"$REPO/tools/lint.sh" --fetch >/dev/null || echo "check-setup: clang-tidy did not come" >&2
	E=${EMSDK:-$HOME/build/emsdk}
	if [ "$LEVEL" -ge 4 ] && ! command -v emcc >/dev/null && [ ! -f "$E/emsdk_env.sh" ]; then
		{ git clone -q --depth 1 https://github.com/emscripten-core/emsdk "$E" && "$E/emsdk" install latest >/dev/null &&
		  "$E/emsdk" activate latest >/dev/null; } || echo "check-setup: Emscripten did not come" >&2
	fi
fi

# need LEVEL WHAT HOW CHECK...: CHECK run; it fails: WHAT missing, for that tranche and after
need() {
	local level=$1 what=$2 how=$3
	shift 3
	[ "$level" -gt "$LEVEL" ] && return
	if "$@" >/dev/null 2>&1; then echo "ok       $what"
	else echo "MISSING  $what: $how"; MISSING=1; fi
}
has() { command -v "$1"; }
Apt="sudo apt-get install -y"

need 1 "make, gcc, g++, git, python3, gzip" "$Apt make gcc g++ git python3 gzip" bash -c 'command -v make && command -v gcc && command -v g++ && command -v git && command -v python3 && command -v gzip'
# (node --test: 20 or newer. Ubuntu 22.04's own nodejs is 12)
need 1 "node 20 or newer (the patch editor's tests)" "NodeSource's package (https://github.com/nodesource/distributions) or nvm; not Ubuntu 22.04's nodejs, which is 12" \
	bash -c 'v=$(node --version | sed "s/^v\([0-9]*\).*/\1/"); [ "${v:-0}" -ge 20 ]'
need 1 "mtools (cards for the tests)"  "$Apt mtools"                     has mcopy
# (on the PATH: the scripts call it by name. Debian gives a user's PATH no /usr/sbin)
need 1 "mkfs.vfat, on the PATH"        "$Apt dosfstools; if it is in /usr/sbin, put that on the PATH" has mkfs.vfat
need 1 "g++ with AddressSanitizer"     "$Apt g++ (libasan comes with it)" bash -c 'echo "int main(){}" | g++ -fsanitize=address,undefined -x c++ - -o /tmp/check-setup.$$ && rm -f /tmp/check-setup.$$'
need 2 "aarch64-none-elf toolchain"    "tests/test.sh --fetch-toolchain, or notes/build.md (Toolchains)"  use_toolchain aarch64-none-elf
need 2 "clang-tidy $(sed -n 's/^VERSION=//p' "$REPO/tools/lint.sh")" "tools/lint.sh --fetch" \
	bash -c '[ -n "$CLANG_TIDY" ] || ls "$0"/clang-tidy-*/ >/dev/null 2>&1 || command -v clang-tidy' "$TOOLCHAIN_DIR"
need 3 "valgrind"                      "$Apt valgrind"                   has valgrind
need 2 "makeinfo (circle-stdlib's newlib)" "$Apt texinfo"                bash -c 'echo "\\input texinfo
@node Top
@top T
@bye" > /tmp/check-setup.$$.texi && makeinfo -o /dev/null /tmp/check-setup.$$.texi; s=$?; rm -f /tmp/check-setup.$$.texi; exit $s'
need 3 "arm-none-eabi toolchain (Pi 1, 2)" "notes/build.md (Toolchains)"  use_toolchain arm-none-eabi
need 3 "gcc -m32 (LuaJIT's tools for Pi 1, 2)" "$Apt gcc-multilib"      bash -c 'echo "int main(){return 0;}" | gcc -m32 -x c - -o /tmp/check-setup.$$ && /tmp/check-setup.$$; s=$?; rm -f /tmp/check-setup.$$; exit $s'
# (6.2, Ubuntu 22.04's, boots the kernel and prints nothing: every test fails with "QEMU printed nothing")
need 3 "qemu-system-aarch64 8.2 or newer" "$Apt qemu-system-arm on Ubuntu 24.04; on 22.04 build it (notes/build.md)" \
	bash -c 'v=$(qemu-system-aarch64 --version | sed -n "1s/.*version \([0-9]*\)\.\([0-9]*\).*/\1 \2/p"); set -- $v; [ "${1:-0}" -gt 8 ] || { [ "${1:-0}" -eq 8 ] && [ "${2:-0}" -ge 2 ]; }'
need 3 "QEMU's usb-redir (usbmidi, remote)" "a QEMU built with libusbredirparser (Ubuntu's has it)" \
	bash -c 'qemu-system-aarch64 -device help | grep -q usb-redir'
need 4 "sfdisk, zip, on the PATH (the release's image and zips)" "$Apt fdisk zip; sfdisk in /usr/sbin: put that on the PATH" bash -c 'command -v sfdisk && command -v zip'
need 4 "Emscripten (the patch editor's engine, when the sound code changed)" \
	"git clone https://github.com/emscripten-core/emsdk ~/build/emsdk && ~/build/emsdk/emsdk install latest && ~/build/emsdk/emsdk activate latest" \
	bash -c 'command -v emcc || [ -f "${EMSDK:-$HOME/build/emsdk}/emsdk_env.sh" ]'

if [ "$MISSING" = 1 ]; then echo "check-setup: not all that $WANT needs is here"; exit 1; fi
echo "check-setup: all that $WANT needs is here"
