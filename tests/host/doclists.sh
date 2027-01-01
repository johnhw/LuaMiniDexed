#!/bin/bash
#
# Checks the lists the docs keep by hand against the code:
#   actions      docs/configuring.md's table (Controls) and actions.lua's,
#                with those other modules register
#   modules      src/lua/README.md and src/lua/; the core dexed's README and its lua/
#   patches      notes/upstream_patches.md's table, and the diffs in src/patches/, src/*/patches/ and src/cores/*/patches/;
#                src/patches/series names each diff that tools/patches.sh puts on
#   notes        notes/README.md's tables and notes/*.md; and each note opens with its summary, by the
#                form that notes/README.md gives (Keeping them neat), of 130 words at most
#   host tests   tests/README.md's table and tests/host/
#   READMEs      each folder has a README.md, and each names the files it answers
#                for: those of its folder, and of the folders in it that need none
#   settings     docs/configuring.md's list of what applies at once
#                (Changing settings while running) and the modules'
#                config.on_change
# Exit status 0 if each has what the other has, and no more.
#
# Usage: tests/host/doclists.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
cd "$REPO" || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0

# compare WHAT DOC: $T/code and $T/doc, a name a line
compare() {
	local n
	sort -u -o "$T/code" "$T/code"; sort -u -o "$T/doc" "$T/doc"
	[ -s "$T/code" ] && [ -s "$T/doc" ] || { echo "FAILED: $1: nothing found"; STATUS=1; }
	for n in $(comm -23 "$T/code" "$T/doc"); do echo "FAILED: $1: $n is not in $2 (a module: tools/listnew.py adds it)"; STATUS=1; done
	for n in $(comm -13 "$T/code" "$T/doc"); do echo "FAILED: $1: $2 has $n, the code has not"; STATUS=1; done
	echo "$1: $(wc -l < "$T/code") in the code, $(wc -l < "$T/doc") in $2"
}
names() { grep -o '`[^`]*`' | tr -d '`'; }	# the `names` in a text

# The actions (goto:PATH is goto; what a row has in brackets is about them)
"$LUAJIT" -e '
	local text = io.open("src/lua/actions.lua"):read("*a")
	for e in text:match("M%.MenuEvents = (%b{})"):gmatch("\"([%w_]+)\"") do print(e) end
	local builtin = text:match("\nbuiltin = (%b{})")
	for line in builtin:gmatch("[^\n]+") do
		local name = line:match("^  %[?\"?([%w_]+)\"?%]? = ")
		if name then print(name) end
	end' > "$T/code"
grep -rhoE 'actions\.register\("[a-z_]+"' src/lua | sed 's/.*("//; s/"$//' | grep -v '^name$' >> "$T/code"
sed -n '/^| Group | Actions |/,/^$/p' docs/configuring.md | tail -n +3 | cut -d'|' -f3 |
	sed -E 's/\([^)]*\)//g' | names | sed 's/:.*//' | grep -x '[a-z_]*' > "$T/doc"
# (a reboot into each mode: made from the list of them)
sed -n 's/^  { "\([a-z-]*\)", \(only\|without\) = .*/reboot_\1/p' src/lua/bootmodes.lua | tr - _ >> "$T/code"
compare actions docs/configuring.md

# The modules (3rdparty/ has its own README)
(cd src/lua && find . -name '*.lua' ! -path './3rdparty/*') | sed 's|^\./||; s|\.lua$||' > "$T/code"
grep '^| \[\?`' src/lua/README.md | cut -d'|' -f2 | names > "$T/doc"
echo buildinfo >> "$T/code"	# (made by the build, so perhaps not here yet)
compare modules src/lua/README.md
(cd src/cores/dexed/lua && ls *.lua) | sed 's|\.lua$||' > "$T/code"
sed -n '/^## Its Lua modules/,$p' src/cores/dexed/README.md | grep '^| \[\?`' | cut -d'|' -f2 | names > "$T/doc"
compare "core modules" src/cores/dexed/README.md

ls src/patches/*.diff src/*/patches/*.diff src/cores/*/patches/*.diff | sed 's|.*/||' > "$T/code"
grep '^| \[\?`' notes/upstream_patches.md | cut -d'|' -f2 | names | grep '\.diff$' > "$T/doc"
compare patches notes/upstream_patches.md
ls src/patches/*.diff | sed 's|.*/||' | grep -v '^luajit-' > "$T/code"
cp src/patches/series "$T/doc"
compare "patches in order" src/patches/series

(cd notes && ls ./*.md) | sed 's|^\./||' | grep -vx README.md > "$T/code"
sed -n '/^## How it is built/,/^## Elsewhere/p' notes/README.md | grep '^| \[\?`' | cut -d'|' -f2 | names > "$T/doc"
compare notes notes/README.md
# (a quote under the title, "> **Read it** ... **State:** ... **In short:** ...")
python3 -I - <<'PY' || STATUS=1
import re
from pathlib import Path

NotYet = set()	# (being written: take a name out as its note gets one)
bad = 0
for f in sorted(Path("notes").glob("*.md")):
	if f.stem == "README" or f.stem in NotYet:
		continue
	quote = re.match(r"# .+\n\n((?:> .*\n)+)\n", f.read_text(encoding="utf-8"))
	text = quote[1].replace("\n> ", " ") if quote else ""
	words = len(re.sub(r"\]\([^)]*\)", "]", text).split())
	why = ("no summary under its title" if not re.match(r"> \*\*Read it\*\* .+\*\*State:\*\* .+\*\*In short:\*\* .+", text)
	       else f"its summary has {words} words, over 130" if words > 130 else None)
	if why:
		bad += 1
		print(f"FAILED: notes: {f}: {why} (notes/README.md, Keeping them neat)")
raise SystemExit(bad > 0)
PY

bash "$HOST/run.sh" --list > "$T/code"
sed -n '/^### Host tests/,/^\[\?`tests\/run-all.sh`/p' tests/README.md | grep '^| \[\?`' | cut -d'|' -f2 | names > "$T/doc"
compare "host tests" tests/README.md

# Each expected output of an in-kernel test has its test
(. tests/lib.sh; inkernel_names) > "$T/tests"
for n in $(cd tests/expected && ls test-*.gz | sed 's/^test-//; s/\.gz$//'); do
	grep -qx "$n" "$T/tests" || { echo "FAILED: tests/expected/test-$n.gz: no such test"; STATUS=1; }
done

# The folders' READMEs. A file is named by its name without the ending, in
# backticks (`arena` for arena.h and .cpp); that what they link to is there,
# doclinks checks
python3 -I - <<'PY' || STATUS=1
import re
import subprocess
from pathlib import PurePosixPath as Path

# Folders that need none: only part of a path, one test's, or described in the README above
NoReadme = re.compile(r"(.*/)?(inc|hostinc|shim|compat)(/.*)?|src/(cores/)?\w+/(lua|patches|editor|engine/tools|port(/.*)?)|tests/host/.+|examples/performances/.+|tests/(cmd|data)|"
	r"docs/images|notes/hdmi-layout|patch_editor/site(/.*)?|patch_editor/tests/(vectors|native)(/.*)?|\.github(/.*)?")
# (one made for each synth core that the patch editor has)
Made = {"patch_editor/site/cores", "patch_editor/tests/vectors/cores"}
# READMEs that do not name every file: another list has them, or a pattern does
NotAll = {".", "notes", "examples/performances",	# (names with spaces: links there, which doclinks checks)
	  "src/patches", "tests", "tests/host", "tests/expected",
	  "src/lua/menu"}	# (src/lua/README.md has the menu's modules)

entries = subprocess.check_output(["git", "ls-files", "-s"], text=True).splitlines()
files = [Path(e.split("\t")[1]) for e in entries if not e.startswith("160000")]	# (not the submodules)
folders = {d for f in files for d in f.parents}
readmes = {f.parent for f in files if f.name == "README.md"}
bad = [f"{d}/ has no README.md" for d in folders - readmes if not NoReadme.fullmatch(str(d))]
named = {d: {w for code in re.findall(r"`([^`\n]+)`", open(d / "README.md").read())
	     for w in re.split(r"[^\w-]+", code)} for d in readmes}
for f in files:
	d = next(d for d in f.parents if d in readmes)
	if str(f.parent) not in Made and f.name[0] != "." and f.name not in ("README.md", "series") and f.suffix != ".diff" and str(d) not in NotAll and f.name.split(".")[0] not in named[d]:
		bad.append(f"{d}/README.md does not name {f}")
for b in sorted(bad):
	print("FAILED: READMEs:", b)
print(f"READMEs: {len(readmes)}, for {len(folders)} folders")
raise SystemExit(bool(bad))
PY

# The settings that apply at once: a schema row is live if it says so or a
# module's config.on_change has it or its section, or it is an effect's (fx.lua: each effect's
# section). The docs' list: what each item names, less what it names after "but not"; an item
# that names "the effects" has every effect's section
cat > "$T/live.lua" <<'LUA'
	package.path = "src/lua/?.lua;src/cores/dexed/lua/?.lua;" .. package.path
	local code, doc = {}, {}
	local all = io.popen("cat src/lua/*.lua src/cores/dexed/lua/*.lua"):read("*a")
	for args in all:gmatch("on_change(%b())") do
		-- (up to the function: its own strings are not settings)
		for path in args:gsub("function.*", ""):gmatch("\"([%w_.]+)\"") do code[path] = true end
	end
	code[all:match("local Slot = \"([%w_.]+)\"")] = true	-- (screenui.lua)
	local effects = {}
	for _, e in ipairs(require "fxparams") do effects[#effects + 1] = e.section end
	for _, s in ipairs(effects) do code[s] = true end
	local text = io.open("docs/configuring.md"):read("*a")
	text = text:match("These apply at once:\n(.-)\n\nThe others")
	local but = {}
	for item in (text .. "\n- "):gmatch("(.-)\n%- ") do
		local yes, no = item:match("^(.-)but not(.*)$")
		for path in (yes or item):gmatch("`([%w_.]+)`") do doc[path] = true end
		if (yes or item):match("the effects") then
			for _, s in ipairs(effects) do doc[s] = true end
		end
		for path in (no or ""):gmatch("`([%w_.]+)`") do but[path] = true end
	end
	local function has(set, path)
		while path do
			if set[path] then return true end
			path = path:match("^(.*)%.")
		end
	end
	local f = { code = io.open(arg[1], "w"), doc = io.open(arg[2], "w") }
	for _, row in ipairs(require("configschema").schema) do
		local path = row[1]
		if row.live or has(code, path) then f.code:write(path, "\n") end
		if has(doc, path) and not has(but, path) then f.doc:write(path, "\n") end
	end
LUA
"$LUAJIT" "$T/live.lua" "$T/code" "$T/doc" || STATUS=1
compare "settings applied at once" docs/configuring.md
exit $STATUS
