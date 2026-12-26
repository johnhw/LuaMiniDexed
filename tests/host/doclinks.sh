#!/bin/bash
#
# Checks the links in the tracked Markdown files: each relative one leads to
# a tracked file or folder, and one with #ANCHOR to a heading there, its
# anchor as GitHub makes them. In a Mermaid diagram, each word with a / in
# it is a path from the top of the repository, and is tracked too. Links to
# the web, and to GitHub's own pages above the repository (../../releases),
# are not followed. Exit status 0 if all are there.
#
# Usage: tests/host/doclinks.sh
#
cd "$(dirname "$0")/../.." || exit 1
python3 -I - <<'PY'
import posixpath as path
import re
import subprocess
import sys
from urllib.parse import unquote

files = subprocess.check_output(["git", "ls-files", "-z"], text=True).split("\0")[:-1]
tracked = {"."} | set(files)
for f in files:
	while f := path.dirname(f):
		tracked.add(f)

def split(name):
	"""A file's text without its code, its headings' anchors, its diagrams' lines"""
	text, anchors, diagrams, fence = [], set(), [], None
	for n, line in enumerate(open(name, encoding="utf-8"), 1):
		if line.lstrip().startswith("```"):
			fence = line.strip()[3:] or "code" if fence is None else None
		elif fence:
			if fence == "mermaid":
				diagrams.append((n, line))
		else:
			text.append((n, line))
			if m := re.match(r"#+ (.*)", line):
				title = re.sub(r"\[([^]]*)\]\([^)]*\)", r"\1", m[1])
				a = again = re.sub(r"[^\w\- ]", "", title.lower()).strip().replace(" ", "-")
				i = 0
				while again in anchors:
					i += 1
					again = f"{a}-{i}"
				anchors.add(again)
	return text, anchors, diagrams

docs = {f: split(f) for f in files if f.endswith(".md")}
links = paths = bad = 0
for f, (text, _, diagrams) in docs.items():
	def failed(n, what):
		global bad
		bad += 1
		print(f"FAILED: {f}:{n}: {what}")
	for n, line in text:
		# (what is in `code` is no link, but a link's text may be code)
		for url in re.findall(r"\]\(([^)\s]+)\)", re.sub(r"`[^`]*`", "", line)):
			if re.match(r"[a-z]+:", url) or url.startswith("../../releases"):
				continue
			links += 1
			to, _, anchor = unquote(url).partition("#")
			to = path.normpath(path.join(path.dirname(f), to)) if to else f
			if to not in tracked:
				failed(n, f"{url}: no such file")
			elif anchor and to in docs and anchor not in docs[to][1]:
				failed(n, f"{url}: no such heading")
	for n, line in diagrams:
		for word in re.findall(r"[\w./-]*/[\w./-]*", line.replace("<br/>", " ")):
			paths += 1
			if word.rstrip("/") not in tracked:
				failed(n, f"{word}, in the diagram: no such file")
print(f"{links} links, and {paths} paths in diagrams, in {len(docs)} files: {bad} wrong")
sys.exit(bad > 0 or not links)
PY
