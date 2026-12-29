#!/bin/bash
#
# The quickstart of a synth core (src/cores/quickstart.md), followed to the letter in a copy of the
# repository: tools/new-core.sh makes a core, tools/hear/hear.sh plays it, and the change that it teaches,
# its own code put where it says, gives another voice and leaves the others as they were. Needs g++, python3, a
# host LuaJIT.
#
# Usage: tests/host/quickstart/quickstart-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
export LUAJIT
git -C "$REPO" ls-files -z src tools tests/host | tar -C "$REPO" --null -T - --ignore-failed-read -cf - 2> /dev/null | tar -C "$OUT" -xf -
cd "$OUT"
tools/new-core.sh reed "Reed" > /dev/null
{ grep -q "ParamCount, 32>" src/cores/reed/tonegenerator.h && ! grep -q "tone = " src/cores/reed/lua/reed.lua; } ||
	{ echo "FAILED: a new core's TG has no filter and compressor"; exit 1; }
tools/new-core.sh reed 2> /dev/null && { echo "FAILED: a core made over one that is there"; exit 1; }
tools/new-core.sh waves 2> /dev/null && { echo "FAILED: a core with a module's name"; exit 1; }
for name in string bit log int; do
	tools/new-core.sh $name 2> /dev/null && { echo "FAILED: a core named $name, which Lua or C++ has"; exit 1; }
	[ ! -e src/cores/$name ] || { echo "FAILED: $name: half a core is left"; exit 1; }
done
tools/new-core.sh odd 'R&B / "x" \ y' > /dev/null
"$LUAJIT" -e 'local l = dofile("src/cores/odd/lua/odd.lua").label assert(l == [[R&B / "x" \ y]], l)' || { echo "FAILED: a label of any characters"; exit 1; }
rm -r src/cores/odd
tools/hear/hear.sh reed before.wav | sed '$d' | cut -c1-40 > before
python3 -I - <<'PY'
import re
text = open("src/cores/quickstart.md").read()
blocks = [b for _, b in re.findall(r"```(\w*)\n(.*?)```", text, re.S)]
def block(part): return next(b for b in blocks if part in b)
def edit(path, change):
    s = open(path).read()
    new = change(s)
    assert new != s, "the quickstart's place is not there: " + path
    open(path, "w").write(new)
lua, h, cpp = "src/cores/reed/lua/reed.lua", "src/cores/reed/tonegenerator.h", "src/cores/reed/tonegenerator.cpp"
edit(lua, lambda s: re.sub(r'( *\{ "width".*\n)', lambda m: m[1] + block('{ "sub", "number"'), s))
edit(lua, lambda s: re.sub(r'( *\{ name = "Pulse".*\n)', lambda m: m[1] + block('name = "Deep"'), s))
edit(h, lambda s: re.sub(r"enum TVoiceParam .*\n", lambda m: block("enum TVoiceParam"), s))
edit(h, lambda s: s.replace("\t\tuint32_t nPhase;\n", block("nPhase, nSub")))
edit(cpp, lambda s: re.sub(r'\t"attack",.*\n', lambda m: block('"width", "sub"'), s))
edit(cpp, lambda s: s.replace("\tfor (unsigned i = 0; i < nFrames; i++)\n", block("const float fSub") + "\tfor (unsigned i = 0; i < nFrames; i++)\n", 1))
edit(cpp, lambda s: s.replace("\t\tpBuffer[i] += x *", block("const float y") + "\t\tpBuffer[i] += (x + fSub * y) *"))
PY
tools/hear/hear.sh reed after.wav | sed '$d' | cut -c1-40 > after
grep -q "^Deep .*dB" after || { echo "FAILED: the voice it adds"; cat after; exit 1; }
diff before <(grep -v "^Deep" after) || { echo "FAILED: the voices that were there sound as before"; exit 1; }
# a name that only one side has
sed -i 's/"width", "sub"/"width", "subs"/' src/cores/reed/tonegenerator.cpp
tools/hear/hear.sh reed > said 2>&1 && { echo "FAILED: a wrong name is not seen"; exit 1; }
grep -q "subs: the C++ has it" said || { echo "FAILED: a wrong name:"; cat said; exit 1; }
echo "the quickstart: followed, $(wc -l < after) voices"
