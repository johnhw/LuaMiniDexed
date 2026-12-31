#!/bin/bash
#
# Static checks of the C++, which cost the kernel nothing and find what no test happens to run:
#   - clang-tidy over every file of ours, all the synth cores and what optional parts are here with them (src/.clang-tidy has the checks): values never set, reads past
#     an array's end, NULLs, loops that cannot end, a wrong format. About a minute;
#     a file named, some seconds.
#   - tools/audiopath.py on the last kernel built: nothing on the audio's path allocates, logs or waits.
# The Lua has its own, a host test: tests/host/lualint.
#
# Usage: tools/lint.sh [--all] [FILE...]   (in a clone that has been built; FILE: src/core/minidexed.cpp, say)
#        Not beside a suite in the same clone: it changes src/cores/cores.h for as long as it runs, and a test that builds then builds anew.
#        tools/lint.sh --changed           the files that differ from origin/main (and what is not committed)
#        tools/lint.sh --fetch             gets clang-tidy, into $TOOLCHAIN_DIR (from PyPI, 45 MB)
#   --all: the submodules too (each upstream/), and cores/dexed/synth_dexed, which others wrote and we changed: to read, it fails for ours alone
# clang-tidy: $CLANG_TIDY, or --fetch's, or the one on PATH (another version finds other things).
#
# A finding that was looked at and is no fault goes into tools/lint-known.txt, with why. Else mend it.
# Exit status 0 if there is nothing new, 77 if it cannot run here (it says why).
#
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/tools/toolchain.sh"
VERSION=23.1.8
HOLD=$TOOLCHAIN_DIR/clang-tidy-$VERSION

if [ "$1" = --fetch ]; then
	python3 -I - "$HOLD" "$VERSION" <<'EOF' || exit 1
import hashlib, io, json, os, sys, urllib.request, zipfile
hold, version = sys.argv[1:]
info = json.load(urllib.request.urlopen("https://pypi.org/pypi/clang-tidy/%s/json" % version))
machine = "aarch64" if os.uname().machine in ("aarch64", "arm64") else "x86_64"
f = [f for f in info["urls"] if "manylinux" in f["filename"] and machine in f["filename"]][0]
data = urllib.request.urlopen(f["url"]).read()
if hashlib.sha256(data).hexdigest() != f["digests"]["sha256"]:
	sys.exit("the file fetched is damaged: try again")
zipfile.ZipFile(io.BytesIO(data)).extractall(hold)
os.chmod(os.path.join(hold, "clang_tidy/data/bin/clang-tidy"), 0o755)
print("clang-tidy %s: %s" % (version, hold))
EOF
	exit 0
fi

TIDY=${CLANG_TIDY:-$HOLD/clang_tidy/data/bin/clang-tidy}
[ -x "$TIDY" ] || TIDY=$(command -v clang-tidy) || { echo "no clang-tidy: tools/lint.sh --fetch"; exit 77; }
use_toolchain aarch64-none-elf || { echo "no aarch64-none-elf toolchain (notes/build.md)"; exit 77; }
export PATH
cd "$REPO/src" || exit 1
[ -d ../circle-stdlib/install/aarch64-none-circle ] || { echo "not built for a 64-bit Pi yet: qemu/build.sh, or RPI=4 tools/build.sh"; exit 77; }

WORK=$(mktemp -d)
# (the cores of the last build are written there: put back as it was, or all is built again)
cp -p cores/cores.h "$WORK/cores.h" 2>/dev/null
cp -p .build-options "$WORK/options" 2>/dev/null
trap '[ -f "$WORK/cores.h" ] && cp -p "$WORK/cores.h" cores/cores.h; [ -f "$WORK/options" ] && cp -p "$WORK/options" .build-options
	rm -rf "$WORK"' EXIT

ALL= FILES=()
for a in "$@"; do
	case $a in
	--all) ALL=1 ;;
	--changed)
		CHANGED=1
		# (no origin/main, a clone of a clone: "no C++ changed" would be untrue)
		git -C "$REPO" rev-parse -q --verify origin/main >/dev/null ||
			{ echo "lint: --changed compares with origin/main, which this clone has not: name the files, or no --changed" >&2; exit 2; }
		while read -r f; do FILES+=("$f"); done < <(cd "$REPO" && { git diff --name-only origin/main -- src; git ls-files -o --exclude-standard src; } |
			grep '\.\(cpp\|h\)$' | sort -u) ;;
	*) FILES+=("$a") ;;
	esac
done
[ -n "$CHANGED" ] && [ ${#FILES[@]} -eq 0 ] && { echo "lint: no C++ changed"; exit 0; }

# (and each optional part whose submodule is here: .gitmodules, "only")
while read -r key part; do
	[ -e "$REPO/$(git config -f "$REPO/.gitmodules" "${key%.only}.path")/.git" ] && export "$part=1"
done < <(git config -f "$REPO/.gitmodules" --get-regexp '\.only$')
CORES=$(for c in cores/*/core.mk; do basename "$(dirname "$c")"; done)
SYNTH_CORE="$(echo $CORES)" make -s compile-commands 2>/dev/null | grep -P '^\S+\.o\t' > "$WORK/commands"
python3 "$REPO/tools/lint.py" "$TIDY" "$WORK" "${ALL:-0}" "${FILES[@]}"
STATUS=$?

if [ ${#FILES[@]} -eq 0 ] || [ -n "$CHANGED" ]; then
	python3 "$REPO/tools/audiopath.py"
	case $? in 0|77) ;; *) STATUS=1 ;; esac
fi
exit $STATUS
