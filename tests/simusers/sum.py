#!/usr/bin/env python3
# run.sh's sums: what the users' lines (walkthrough.lua) say, together. Usage: sum.py COUNT < LINES
# Exit status 1 if one met a fault of ours, or not all of COUNT came to their end.
import re
import sys
from collections import Counter, defaultdict

kinds = defaultdict(lambda: [0, 0, 0])		# all works in the end, users, the longest start (s)
ours, missed, own, faults, users, other = Counter(), Counter(), Counter(), [], 0, []
for line in sys.stdin:
	line = line.rstrip("\n")
	if m := re.match(r"(\d+) trials, ", line):
		users += int(m[1])
		for kind, well, n, longest in re.findall(r"(\w+) (\d+)/(\d+) \(longest (-?\d+)", line):
			k = kinds[kind]
			k[0], k[1], k[2] = k[0] + int(well), k[1] + int(n), max(k[2], int(longest))
	elif m := re.match(r"OWN \d+ \((\w+)\): (.*)", line):
		own[m[2]] += 1
	elif m := re.match(r"GOAL \d+ \((\w+), \d+ starts\): (.*)", line):
		missed[m[2]] += 1
	elif re.match(r"seed \d+", line):
		faults.append(line)
		for what in re.sub(r"^seed \d+(: | \([^)]*\): )", "", line).split("; "):
			ours[re.sub(r"\d+", "#", what)] += 1
	elif "luajit:" in line:
		other.append(line)

print("%d users, %d met a fault of ours. Everything that is wired works in the end:" % (users, len(faults)))
for kind, (well, n, longest) in sorted(kinds.items()):
	print("  %-9s %4d of %-4d  (longest start %d s)" % (kind, well, n, longest))
for title, counts in ("Not, by their own doing or a locked card:", own), ("Not, else:", missed), ("Faults of ours:", ours):
	if counts:
		print(title)
		for what, n in counts.most_common(12):
			print("  %4d  %s" % (n, what[:200]))
for line in (faults + other)[:20]:
	print(line[:300])
if users != int(sys.argv[1]):
	print("only %d of %s users came to their end" % (users, sys.argv[1]))
sys.exit(1 if faults or other or users != int(sys.argv[1]) else 0)
