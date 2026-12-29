#!/usr/bin/env python3
# What the fuzz reaches of the Lua: tests/run-fuzz.sh --host --coverage [NAME|all] ... runs it.
# Reads the "coverage: SOURCE:LINE COUNT" lines of the logs given (a fuzz's, or several: their
# union), and every function of src/lua (a line with the word "function" not in a comment);
# prints each file's share reached, fewest first, then the functions no fuzz called (to weight
# the fuzz's kinds toward them, or to give it a kind it lacks).
#
# Usage: tests/fuzz-coverage.py LOG... [--all]   (--all: every file's unreached functions; else
#        the files under half reached)
import os
import re
import signal
import sys

signal.signal(signal.SIGPIPE, signal.SIG_DFL)   # (read through head: no traceback)

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "src")
args = [a for a in sys.argv[1:] if not a.startswith("--")]
every = "--all" in sys.argv

reached = set()
for path in args:
    with open(path, "rb") as f:
        for line in f.read().decode("utf-8", "replace").splitlines():
            m = re.search(r"coverage: @?(lua/\S+\.lua):(\d+) \d+", line)
            if m:       # (a module in a folder is named with dots: lua/menu.layout.lua)
                name = m.group(1)
                name = "lua/" + name[4:-4].replace(".", "/") + ".lua"
                reached.add((name, int(m.group(2))))

Defined = re.compile(r"\bfunction\b")
files = {}
for top, _, names in os.walk(os.path.join(ROOT, "lua")):
    for name in names:
        if not name.endswith(".lua"):
            continue
        path = os.path.join(top, name)
        rel = os.path.relpath(path, ROOT).replace(os.sep, "/")
        rows = []
        with open(path, encoding="utf-8", errors="replace") as f:
            for n, text in enumerate(f, 1):
                code = text.split("--", 1)[0]
                if Defined.search(code):
                    rows.append((n, text.strip()))
        if rows:
            files[rel] = rows

table = []
for rel, rows in files.items():
    hit = sum(1 for n, _ in rows if (rel, n) in reached)
    table.append((hit / len(rows), rel, hit, len(rows)))
table.sort()
total = sum(t[3] for t in table)
hits = sum(t[2] for t in table)
print(f"fuzz coverage: {hits} of {total} functions of src/lua reached ({100 * hits // max(total, 1)}%)")
for share, rel, hit, n in table:
    print(f"  {100 * share:5.1f}%  {hit:4d} of {n:4d}  {rel}")
print()
for share, rel, hit, n in table:
    if every or share < 0.5:
        missed = [(n_, t) for n_, t in files[rel] if (rel, n_) not in reached]
        if missed:
            print(f"{rel}: not reached")
            for n_, t in missed:
                print(f"  {n_:5d}  {t[:100]}")
