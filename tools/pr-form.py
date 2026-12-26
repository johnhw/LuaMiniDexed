#!/usr/bin/env python3
#
# Checks that a pull request's text is the form, filled in (CONTRIBUTING.md):
# every heading and field of .github/pull_request_template.md is there, in its
# order, and has an answer. The headings and fields are read from the template,
# so a new one there needs nothing here. Whether the answers are true, it
# cannot tell: that is for the review (notes/pr-review.md).
#
# Usage: tools/pr-form.py FILE        a form, before it is sent
#        tools/pr-form.py --event F   GitHub's event (.github/workflows/pr-form.yml):
#                                     also that a person opened it, and is named in it
#
# Exit status 0 if it is right, 1 if not, each thing wrong on a line. The lines
# never repeat what the form says: it is a stranger's text, in CI's log.

import argparse
import json
import os
import re
import sys

TEMPLATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../.github/pull_request_template.md")

FIELD = re.compile(r"(?:[-*] )?\*\*(.+?):\*\*(.*)")
# What is no answer anywhere, and what is none in these sections (their letters and digits alone)
BLANK = ("", "todo", "tbd", "tba", "na", "fillin")
NONE = ("none", "no", "nothing")
NEVER_NONE = ("What and why", "AI", "The person", "The agent's review")
NONE_IS_ANSWER = ("Automated",)

# The fields whose answers have a form: what it must have, and how to say so
ANSWERS = {
	("AI", "Model"): [
		(r"\d", "has no version (Opus 5.6 High)"),
		(r"\b(minimal|low|medium|high|xhigh|max|ultra|effort)\b",
			"has no effort (Opus 5.6 High); if the model has no such setting, say \"no effort setting\""),
	],
	("AI", "Written by"): [(r"\b(AI|both)\b", "is not \"AI\", \"a person, reviewed by AI\" or \"both\"")],
	("The person", "Who"): [(r"@\w", "has no GitHub name (@name)")],
	("The person", "Automated"): [(r"^\W*no\b", "is not \"no\": automated pull requests are not accepted")],
}


def bare(text):
	return re.sub(r"[\W_]+", "", text).lower()


def parse(text, known=None):
	"""[(heading, its text, [(field, answer)])]. known: the fields that count, by heading"""
	text = re.sub(r"<!--.*?(-->|\Z)", "", text.replace("\r\n", "\n"), flags=re.S)
	sections, fence = [], None
	for line in text.split("\n"):
		mark = re.match(r" {0,3}(```+|~~~+)", line)
		if fence:
			if mark and mark[1].startswith(fence):
				fence = None
		elif mark:
			fence = mark[1]
		elif line.startswith("## "):
			sections.append((line.strip("# \t"), [], []))
			continue
		if not sections:
			continue
		heading, lines, fields = sections[-1]
		m = None if fence else FIELD.match(line)
		if m and (known is None or m[1] in known.get(heading, ())):
			fields.append((m[1], [m[2]]))
		elif fields and not line.startswith("|"):
			fields[-1][1].append(line)
		else:
			lines.append(line)
	return [(h, "\n".join(ls).strip(), [(f, "\n".join(a).strip()) for f, a in fs]) for h, ls, fs in sections]


def in_order(want, have, what):
	"""What is wrong with the names in have, which should have want's, once each and in that order"""
	bad = [f"{what} \"{n}\" is " + ("missing" if n not in have else "there more than once")
		for n in want if have.count(n) != 1]
	if not bad and [n for n in have if n in want] != want:
		bad.append(f"the {what}s are not in the template's order")
	return bad


def rows(text):
	"""The filled rows of a table: those after its line of dashes, with something in every cell"""
	cells = [[c.strip() for c in re.split(r"(?<!\\)\|", l.strip().strip("|"))]
		for l in text.split("\n") if l.lstrip().startswith("|")]
	rule = next((i for i, c in enumerate(cells) if all(re.fullmatch(r":?-+:?", x) for x in c)), len(cells))
	return [c for c in cells[rule + 1:] if len(c) > 1 and not any(bare(x) in BLANK for x in c)]


def check(body, template):
	form = parse(template)
	known = {h: [f for f, _ in fields] for h, _, fields in form}
	got = parse(body, known)
	bad = in_order([h for h, _, _ in form], [h for h, _, _ in got], "heading")
	sections = {h: (text, fields) for h, text, fields in got}
	for heading, blank, fields in form:
		if heading not in sections:
			continue
		text, answers = sections[heading]
		never_none = heading in NEVER_NONE
		bad += [f"{heading}: {b}" for b in in_order(known[heading], [f for f, _ in answers], "field")]
		if "|" in blank:
			if not rows(text):
				bad.append(f"{heading}: the table has no row with every cell filled in")
		elif not fields and (bare(text) in BLANK or never_none and bare(text) in NONE):
			bad.append(f"{heading}: nothing is written there")
		for field, answer in answers:
			if bare(answer) in BLANK or never_none and field not in NONE_IS_ANSWER and bare(answer) in NONE:
				bad.append(f"{heading}: \"{field}\" has no answer")
				continue
			for pattern, why in ANSWERS.get((heading, field), ()):
				if not re.search(pattern, answer, re.I):
					bad.append(f"{heading}: \"{field}\" {why}")
	return bad


def check_author(body, user):
	if user["type"] != "User":
		return ["it was opened by a bot: automated pull requests are not accepted"]
	who = next((a for h, _, fs in parse(body) if h == "The person" for f, a in fs if f == "Who"), "")
	if user["login"].lower() not in [n.lower() for n in re.findall(r"@([\w-]+)", who)]:
		return ["The person: \"Who\" does not name the one who opened the pull request"]
	return []


def main():
	p = argparse.ArgumentParser(description="Checks a pull request's form (CONTRIBUTING.md)")
	p.add_argument("file")
	p.add_argument("--event", action="store_true", help="the file is GitHub's pull request event")
	args = p.parse_args()
	with open(TEMPLATE, encoding="utf-8") as f:
		template = f.read()
	with open(args.file, encoding="utf-8") as f:
		body = f.read()
	bad = []
	if args.event:
		pull = json.loads(body)["pull_request"]
		body = pull["body"] or ""
		bad = check_author(body, pull["user"])
	bad = check(body, template) + bad
	for b in bad:
		print(f"FAILED: {b}")
	print(f"the form: {len(bad)} wrong" if bad else "the form: complete")
	sys.exit(bool(bad))


if __name__ == "__main__":
	main()
