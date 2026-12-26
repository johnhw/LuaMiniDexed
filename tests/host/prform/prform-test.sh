#!/bin/bash
#
# tools/pr-form.py, which CI runs on each pull request: a form that is filled in
# (good.md) passes, with Windows line endings too; the empty template does not, nor
# the good one with any one heading or field taken out or left empty, nor with
# each of the mistakes below; a text made to be slow is not. The names of its rules are the template's.
#
# Usage: tests/host/prform/prform-test.sh
#
cd "$(dirname "$0")/../../.." || exit 1
python3 -I - <<'PY'
import importlib.util
import json
import re
import subprocess
import sys
import tempfile
import time

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("prform", "tools/pr-form.py")
form = importlib.util.module_from_spec(spec)
spec.loader.exec_module(form)

template = open(form.TEMPLATE, encoding="utf-8").read()
good = open("tests/host/prform/good.md", encoding="utf-8").read()
checks = bad = 0

def expect(what, problems, *wanted):
	"""problems are as many as wanted, each with its text; with None: there are some"""
	global checks, bad
	checks += 1
	right = (bool(problems) if wanted == (None,) else
		len(problems) == len(wanted) and all(w in p for w, p in zip(wanted, problems)))
	if not right:
		bad += 1
		print(f"FAILED: {what}: {problems}")

def change(old, new):
	assert good.count(old) == 1, old
	return good.replace(old, new)

expect("the good form", form.check(good, template))
expect("with CRs", form.check(good.replace("\n", "\r\n"), template))
expect("comments left in", form.check(good.replace("## AI\n", "## AI\n<!-- the\nmodel -->\n"), template))
expect("a heading more", form.check(good + "\n## Pictures\n\nnone\n", template))
expect("no text", form.check("", template), *["is missing"] * len(form.parse(template)))
expect("the empty template", form.check(template, template), None)

# As long as GitHub lets a text be, and made to be slow
for what, text in (("dashes", "-" * 65000 + "x"), ("comments", "<!--" * 16000), ("a heading", "## " + "# " * 32000 + "x"),
		("cells", "| -" * 21000), ("stars", "**a:" * 16000)):
	start = time.monotonic()
	form.check(good + "\n" + text, template)
	expect(f"slow on {what}", [t for t in [time.monotonic() - start] if t > 2])

# Each heading and each field, taken out and left empty
sections = form.parse(template)
names = {(h, f) for h, _, fields in sections for f, _ in fields}
for heading, _, fields in sections:
	expect(f"no {heading}", form.check(change(f"## {heading}\n", ""), template), None)
	expect(f"{heading} twice", form.check(good + f"\n## {heading}\n\nmore\n", template), None)
	for field, _ in fields:
		line = re.search(rf"^(- )?\*\*{re.escape(field)}:\*\*.*\n(  .*\n)*", good, re.M)[0]
		start = line[:line.index(":**") + 3]
		expect(f"no {field}", form.check(change(line, ""), template), f'field "{field}" is missing')
		for blank in ("", " ", " <!-- here -->", " TODO", " n/a", " -", " ..."):
			expect(f"{field}:{blank}", form.check(change(line, start + blank + "\n"), template), f'"{field}" has no answer')
expect("the rules' names", [n for n in form.ANSWERS if n not in names])
expect("the sections' names", [h for h in form.NEVER_NONE if h not in [s[0] for s in sections]])

for what, old, new, *wanted in (
	("no version", "Opus 5.6 High", "Opus High", "no version"),
	("no effort", "Opus 5.6 High", "Opus 5.6", "no effort"),
	("neither", "Opus 5.6 High", "Claude", "no version", "no effort"),
	("a model with none", "Opus 5.6 High", "Model 3, no effort setting"),
	("two models", "Opus 5.6 High", "Opus 5.6 High wrote it, GPT-5 medium reviewed it"),
	("by a person alone", "**Written by:** AI", "**Written by:** a person", "Written by"),
	("by a person", "**Written by:** AI", "**Written by:** a person, reviewed by AI"),
	("nobody", "@some-one", "me", "no GitHub name"),
	("automated", "**Automated:** no", "**Automated:** yes", "not accepted"),
	("not a no", "**Automated:** no", "**Automated:** nothing to say", "not accepted"),
	("a person who did nothing", "I heard the echoes stop on stage, asked for this, and listened to it\n  on my own Pi.",
		"none", "What I did"),
	("no review", "One finding, put right: the old time was read after the lock was let go.", "None.", "nothing is written"),
	("no reason", "The delay keeps its echoes when the tempo changes. Before, they stopped.", "", "nothing is written"),
	("no test", "| `tests/host/run.sh delay` | host tests: 1 passed, 0 skipped, 0 failed |", "|  |  |", "no row"),
	("a test and no result", "host tests: 1 passed, 0 skipped, 0 failed |", "|", "no row"),
	("a comment never ended", "## Tests\n", "<!-- \n## Tests\n", None),
	("in a code block", "## What and why\n", "```\n## What and why\n", None),
	("another order", "- **Tool:** Claude Code\n- **Written by:** AI\n", "- **Written by:** AI\n- **Tool:** Claude Code\n", "order"),
):
	expect(what, form.check(change(old, new), template), *wanted)

# As CI runs it: the exit status, who opened it, and nothing of the form's in the log
def event(body, login="Some-One", kind="User"):
	with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
		json.dump({"pull_request": {"body": body, "user": {"login": login, "type": kind}}}, f)
		f.flush()
		r = subprocess.run([sys.executable, "-I", "tools/pr-form.py", "--event", f.name], capture_output=True, text=True)
	return r.returncode, r.stdout + r.stderr
def run(what, result, status, text):
	expect(what, [] if result[0] == status and text in result[1] else [result])
run("an event", event(good), 0, "complete")
run("another's name", event(good, "someone-else"), 1, "does not name")
run("part of a name", event(good, "some"), 1, "does not name")
run("a bot", event(good, "some-one", "Bot"), 1, "opened by a bot")
run("no body", event(None), 1, "is missing")
status, log = event(change("Opus 5.6 High", "::error::shout"))
expect("the form's words in the log", ["shout"] if status != 1 or "shout" in log else [])

print(f"prform: {checks} checks, {bad} failed")
sys.exit(bad > 0)
PY
