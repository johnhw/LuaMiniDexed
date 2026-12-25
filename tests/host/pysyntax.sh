#!/bin/bash
#
# Every Python file in the repository parses as Python 3.10, which the CI's
# machines have (and Ubuntu 22.04): with a newer python3, what an f-string may
# have only since 3.12 is looked for (its own quote or a backslash in {}, a
# comment or a new line there), as that python takes it. A generator that did
# not parse stopped every kernel build there.
#
# Usage: tests/host/pysyntax.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
cd "$REPO" || exit 1
git ls-files -z -- '*.py' | python3 -c '
import ast, io, sys, tokenize
names = [n for n in sys.stdin.read().split("\0") if n]
bad = 0
def say(name, line, what):
	global bad
	bad += 1
	print(f"{name}:{line}: {what}")
for name in names:
	with open(name, encoding="utf-8") as f:
		text = f.read()
	try:
		ast.parse(text, name, feature_version=(3, 10))
	except SyntaxError as e:
		say(name, e.lineno, e.msg)
		continue
	within = []				# the quotes of the f-strings open here (3.12 has tokens for them)
	for t in tokenize.generate_tokens(io.StringIO(text).readline):
		kind = tokenize.tok_name[t.type]
		if kind == "FSTRING_END":
			within.pop()
			continue
		quoted = t.string.lstrip("rRbBfFuU") if kind in ("FSTRING_START", "STRING") else ""
		if within and kind != "FSTRING_MIDDLE":
			if quoted and any(quoted[0] == q[0] for q in within) or "\\" in t.string:
				say(name, t.start[0], f"in an f-string, only since Python 3.12: {t.string}")
			elif kind in ("COMMENT", "NL") and len(within[-1]) == 1:
				say(name, t.start[0], "a comment or a new line in an f-string, only since Python 3.12")
		if kind == "FSTRING_START":
			within.append(quoted)
print(f"pysyntax: {len(names)} files, {bad} problems (Python {sys.version.split()[0]})")
sys.exit(bad != 0)
'
