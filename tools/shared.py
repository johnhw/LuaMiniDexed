#!/usr/bin/env python3
"""The marks of what two contexts touch, and of work that can be cut between its steps (notes/coding.md, Concurrency).

  // SHARED: core 0 sets, core 1 reads; guard: lock m_SpinLock
  // STEPS: 1 data, 2 name; cut after 1: nothing is seen of it; retry: from 1

  // CRITICAL (KIND): what goes wrong; held by: what keeps it from that
In Lua the same after "--". CRITICAL stands above the few functions where a mistake stops, hangs or silences the Pi, spoils the card or
loses somebody's work (KIND: race, transaction, stall, hardware): the map of what to read twice, and to change with care. SHARED stands above the declarations that it is about, up to the next empty line, or at the end of
one's line, or in or above a function; STEPS above the function that does the work. Guards, several with "+":
  lock NAME       a spin lock or a mutex; NAME: the member, variable or function that takes it
  flag NAME       written, a DataMemBarrier, then NAME (volatile, or atomic with release and acquire); and NAME, a barrier, then read
  atomic          a word, whole at any time, that says nothing of any other (CShared, volatile, __atomic_ relaxed)
  irq off         core 0 only, changed and read with its interrupts off (EnterCritical)
  volume lock     FatFs's lock of the volume
  no yield        tasks of core 0 only: nothing in between waits, so no other runs
  one context: WHICH   it looks shared, and is not

usage: shared.py [PATH...]            every mark: file, line, kind, guard, and the rest (PATH: only below there)
       shared.py --critical [KIND]    the map of the critical places, by kind, and how much of the code they are
       shared.py --changed [REF]      those that the changes since REF (main) touch: their place, or a name that they are about
       shared.py --check              mistakes: a mark's form, a guard that is not there, something shared without a mark
"""
import os
import re
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDERS = ["src/audio", "src/core", "src/midi", "src/net", "src/support", "src/lua_support", "src/ble", "src/cores", "src/lua", "tools/deploy.py"]
# (others' code, kept as it is; and shared.h, which is a guard itself)
OTHERS = re.compile(r"/upstream/|/3rdparty/|/dsp/compat/|src/core/circle_stdlib_app\.h|src/cores/cores\.h|/synth_dexed\.h$|/audio/shared\.h$")
MARK = re.compile(r"(?://|--|#)\s*(SHARED|STEPS|CRITICAL(?= \()):?\s*(.*?)\s*$")
CRITICAL = re.compile(r"\((race|transaction|stall|hardware)\): (.+); held by: (.+)")
MostCritical = 70       # (a map of everything is none)
LOOSE = re.compile(r"(?://|--|/\*|^#)\s*(?:shared|steps|critical|SHARED|STEPS|CRITICAL)\s*(?:\(.*?\))?\s*:")
NAME = re.compile(r"\b(?:[mspg]_\w+|[A-Za-z_]\w{3,})\b")
GUARDS = [r"lock ([\w:]+)", r"flag ([\w:]+)", "atomic", "irq off", "volume lock", "no yield", r"one context: [^;+]+"]
# What has to have a mark: where it is declared, and where it is used
DECLARED = re.compile(r"^(?!.*\b(?:asm|return)\b).*(?:\bvolatile\b|\bCSpinLock\s+(?!\()\w|\bstd::atomic\b|\bCShared<)")
USED = re.compile(r"\b__atomic_\w+\s*\(|\bEnterCritical\s*\(|\bff_mutex_\w+\s*\(|\bDataMemBarrier\s*\(")


class Mark:
	def __init__(self, path, line, kind, text):
		self.path, self.line, self.kind, self.text = path, line, kind, text
		self.first = self.last = line       # the lines that it is about
		self.names = set()

	def guard(self):
		m = re.search(r"guard: (.*?)(?:; |$)", self.text)
		return m.group(1) if m else ""


class File:
	def __init__(self, path):
		self.path = path
		with open(os.path.join(REPO, path), encoding="utf-8", errors="replace") as f:
			self.lines = f.read().split("\n")
		self.lua = not re.search(r"\.(?:h|hpp|cpp)$", path)	# (or Python: only the marks are looked at)
		self.code = self.strip()
		self.marks, self.critical = [], []
		self.units = [] if self.lua else self.find_units()
		for i, line in enumerate(self.lines):
			m = MARK.search(line)
			if m:
				to = self.critical if m.group(1) == "CRITICAL" else self.marks
				to.append(self.place(Mark(path, i + 1, m.group(1), m.group(2)), i))

	def strip(self):
		"""The lines without comments and strings"""
		out, inside = [], False
		for line in self.lines:
			if self.lua:
				out.append(re.sub(r"(?:--|#).*", "", line))
				continue
			line = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
			if inside:
				end = line.find("*/")
				if end < 0:
					out.append("")
					continue
				line, inside = line[end + 2:], False
			line = re.sub(r"/\*.*?\*/", "", line)
			line = re.sub(r"//.*", "", line)
			start = line.find("/*")
			if start >= 0:
				line, inside = line[:start], True
			out.append(line)
		return out

	def find_units(self):
		"""Classes and functions: (first line, last line, the class's name or "", whether it is a class's body)"""
		units, stack, head, start = [], [], "", 0
		for i, line in enumerate(self.code):
			if line.lstrip().startswith("#"):
				continue
			for c in line:
				if c == "{":
					words = " ".join(head.split())
					a = re.search(r"\b(?:class|struct)\s+(?:\w+\s+)*?(\w+)\s*(?:final\s*)?(?::[^:].*)?$", words)
					b = re.search(r"\b(\w+)(?:<[^>]*>)?::~?\w+\s*\([^;]*$", words)
					kind = "class" if a else "scope" if re.search(r"\b(?:namespace|extern)\b", words) else "code"
					stack.append((start if head.strip() else i, kind, a.group(1) if a else b.group(1) if b else ""))
					head = ""
				elif c == "}":
					if stack:
						first, kind, name = stack.pop()
						if kind != "scope":
							units.append((first, i, name, kind == "class", len(stack)))
					head = ""
				elif c == ";":
					head = ""
				else:
					if not head.strip():
						start = i
					head += c
			head += " "
		return units

	def inner(self, i, classes=None):
		"""The units around line i, the innermost first"""
		return sorted((u for u in self.units if u[0] <= i <= u[1] and (classes is None or u[3] == classes)), key=lambda u: u[1] - u[0])

	def place(self, mark, i):
		if self.code[i].strip():
			first = last = i
		else:
			first = last = i
			while last + 1 < len(self.lines) and self.lines[last + 1].strip():
				last += 1
				# (a function: all of it)
				for u in self.units:
					if u[0] == last and not u[3]:
						last = u[1]
						break
				else:
					continue
				break
		mark.first, mark.last = first + 1, last + 1
		for k in range(first, min(last, first + 40) + 1):
			mark.names |= set(NAME.findall(self.code[k]))
		return mark


def files(paths):
	for p in paths:
		if p.startswith("-") or not os.path.exists(os.path.join(REPO, p)):
			sys.exit(f"shared.py: no such {'option' if p.startswith('-') else 'path'}: {p}\n\n{__doc__[__doc__.index('usage:'):].rstrip()}")
	out = subprocess.run(["git", "-C", REPO, "ls-files", "-co", "--exclude-standard", "--"] + (paths or FOLDERS), capture_output=True, text=True, check=True).stdout
	keep = [p for p in out.split("\n") if re.search(r"\.(?:h|hpp|cpp|lua|py)$", p) and p.startswith(tuple(FOLDERS)) and not OTHERS.search(p)]
	return [File(p) for p in keep if os.path.exists(os.path.join(REPO, p))]


def show(marks):
	for m in marks:
		print(f"{m.path}:{m.line}: {m.kind} {m.text}")


def changed(all_files, ref):
	"""The marks whose lines a change touches, or whose names its lines have"""
	base = subprocess.run(["git", "-C", REPO, "merge-base", ref, "HEAD"], capture_output=True, text=True).stdout.strip()
	if not base:
		sys.exit(f"shared.py: git has no {ref} that this branch comes from")
	diff = subprocess.run(["git", "-C", REPO, "diff", "-U0", base, "--", "src"], capture_output=True, text=True, check=True).stdout
	touched, words, path = {}, {}, ""
	for line in diff.split("\n"):
		if line.startswith("+++ ") or line.startswith("--- "):
			path = line[6:] if line[4:6] in ("a/", "b/") else path
		elif line.startswith("@@"):
			m = re.search(r"\+(\d+)(?:,(\d+))?", line)
			n = int(m.group(2) or 1)
			touched.setdefault(path, []).append((int(m.group(1)), int(m.group(1)) + max(n, 1) - 1))
		elif line[:1] in "+-":
			stem = os.path.splitext(path)[0]
			words.setdefault(stem, set()).update(NAME.findall(line))
	marks = [m for f in all_files for m in f.marks + f.critical]
	owners = {}
	for m in marks:
		for n in m.names:
			owners[n] = owners.get(n, 0) + 1
	everywhere = set().union(*words.values()) if words else set()
	for m in marks:
		near = words.get(os.path.splitext(m.path)[0], set())
		names = {n for n in m.names if re.match(r"[msg]_", n)}
		if (any(a <= m.last and b >= m.first for a, b in touched.get(m.path, []))
				or names & near or {n for n in names if owners[n] == 1} & everywhere):
			yield m


def check(all_files):
	problems = []
	def bad(path, line, text):
		problems.append(f"{path}:{line}: {text}")

	known = set()
	for f in all_files:
		for line in f.code:
			known |= set(re.findall(r"\w+", line))
	marked_classes = {}
	for f in all_files:
		for m in f.marks:
			for u in f.inner(m.last - 1):
				if u[2]:
					marked_classes[u[2]] = True
	marked_names = {n for f in all_files for m in f.marks for n in m.names}
	for f in all_files:
		at = {m.line for m in f.marks + f.critical}
		for m in f.critical:
			if not CRITICAL.fullmatch(m.text):
				bad(f.path, m.line, "CRITICAL (race, transaction, stall or hardware): what goes wrong; held by: ...")
		for i, line in enumerate(f.lines):
			if LOOSE.search(line) and i + 1 not in at:
				bad(f.path, i + 1, "a mark is SHARED:, STEPS: or CRITICAL (KIND):, in capitals, and nothing between")
		for m in f.marks:
			if m.kind == "STEPS":
				if not re.match(r"1 .*\b2 ", m.text) or not re.search(r"; cut", m.text) or "; retry: " not in m.text:
					bad(f.path, m.line, "STEPS: 1 ..., 2 ...; cut ...: ...; retry: ...")
				continue
			guards = m.guard()
			if not guards or m.text.startswith("guard:"):
				bad(f.path, m.line, "SHARED: who sets it, who reads it; guard: ...")
				continue
			for g in guards.split(" + "):
				hit = next((h for h in (re.fullmatch(p, g) for p in GUARDS) if h), None)
				if not hit:
					bad(f.path, m.line, f"no such guard: {g}")
				elif hit.groups() and hit.group(1).split("::")[-1] not in known:
					bad(f.path, m.line, f"there is no {hit.group(1)}")
		if f.lua:
			continue
		marked = set()
		for m in f.marks:
			marked |= m.names
		for i, line in enumerate(f.code):
			covered = any(m.first <= i + 1 <= m.last for m in f.marks)
			if covered or line.lstrip().startswith("#"):
				continue
			if DECLARED.search(line) and not re.search(r"\bvolatile\b[^;=]*[),&]", line):
				around = f.inner(i)
				local = around and not around[0][3] and "static" not in line
				# (one that a function has for itself; a class's static, or an extern, that is marked where it is declared)
				if local or (not around and set(re.findall(r"\b[sg]_\w+", line)) & marked_names):
					continue
				bad(f.path, i + 1, "shared, and has no mark: " + line.strip()[:80])
			elif USED.search(line):
				around = f.inner(i)
				if any(u[2] in marked_classes for u in around if u[2]):
					continue
				outer = around[-1] if around else (i, i)
				text = " ".join(f.code[outer[0]:outer[1] + 1])
				of_file = {n for m in f.marks if not f.inner(m.last - 1, True) for n in m.names}
				words = set(NAME.findall(text))
				if not {n for n in words if re.match(r"[sg]_", n)} & marked and not words & of_file:
					bad(f.path, i + 1, "used, and nothing here has a mark: " + line.strip()[:80])
	count = sum(len(f.critical) for f in all_files)
	if count > MostCritical:
		bad("tools/shared.py", 1, f"{count} critical places: more than {MostCritical}, which is a map of everything. Which are the worst?")
	return problems


def critical(all_files, kinds):
	"""The map: by kind, each place with what goes wrong and what holds it"""
	lines = sum(len(f.lines) for f in all_files)
	own, most = 0, 0
	for kind in kinds or ["race", "transaction", "stall", "hardware"]:
		print(f"{kind}:")
		for f in all_files:
			for m in f.critical:
				hit = CRITICAL.fullmatch(m.text)
				if hit and hit.group(1) == kind:
					end = next((i for i in range(m.line, len(f.lines)) if re.match(r"(?:\t| *)?(?:end|\})\s*$", f.lines[i])
						and len(f.lines[i]) - len(f.lines[i].lstrip()) <= len(f.lines[m.line - 1]) - len(f.lines[m.line - 1].lstrip())), m.line)
					own, most = own + end - m.line + 1, most + 1
					print(f"  {f.path}:{m.line + 1}: {f.lines[m.line].strip()}\n    {hit.group(2)}\n    held by: {hit.group(3)}")
	print(f"{most} places, {own} lines of {lines}: {100 * own / lines:.1f} %")


def main():
	args = sys.argv[1:]
	if "-h" in args or "--help" in args:
		print(__doc__)
		return 0
	if args[:1] == ["--check"]:
		all_files = files([])
		problems = check(all_files)
		print("\n".join(problems + [f"{sum(len(f.marks) + len(f.critical) for f in all_files)} marks, {len(problems)} mistakes"]))
		return 1 if problems else 0
	if args[:1] == ["--critical"]:
		critical(files([]), args[1:])
		return 0
	if args[:1] == ["--changed"]:
		show(changed(files([]), args[1] if len(args) > 1 else "main"))
		return 0
	show(m for f in files(args) for m in f.marks)
	return 0


sys.exit(main())
