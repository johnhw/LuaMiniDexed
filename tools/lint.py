#!/usr/bin/env python3
#
# tools/lint.sh's part that runs clang-tidy, from src/: the build's own commands made clang's, every file on
# every core of this computer, and what is found less what is known (tools/lint-known.txt).
#
# Usage: lint.py CLANG_TIDY WORK ALL [FILE...]   (WORK/commands: the compiler with its options,
# then the objects, a line each; a header named: every file)

import concurrent.futures
import json
import os
import re
import shlex
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
SRC = os.path.join(REPO, "src")


def foreign(path):
	"""Not ours: a library beside src/, or what is in an upstream/ (.gitmodules)"""
	return path.startswith("../") or re.match(r"((.*/)?upstream|cores/dexed/synth_dexed)(/|$)", path)


def database(work, everything):
	"""compile_commands.json, and the files in it"""
	version = subprocess.run(["aarch64-none-elf-g++", "-E", "-v", "-x", "c++", "/dev/null"],
				 capture_output=True, text=True).stderr
	system = [os.path.realpath(x.strip()) for x in
		  version.split("search starts here:")[-1].split("End of")[0].splitlines() if x.strip()]
	files, entries = [], []
	with open(os.path.join(work, "commands")) as f:		# (make compile-commands)
		commands = dict(line.rstrip("\n").split("\t", 1) for line in f)
	for name, command in sorted((re.sub(r"\.o$", ".cpp", o), c) for o, c in commands.items()):
		if not os.path.exists(os.path.join(SRC, name)) or foreign(name) and not everything:
			continue			# (C and assembler: not looked at)
		files.append(name)
		args = shlex.split(command)
		out, i = ["clang++", "--target=aarch64-none-elf", "-D__builtin_shuffle(a,...)=(a)"], 1	# (GCC's own)
		while i < len(args):
			a = args[i]
			if a == "-I" and foreign(args[i + 1]):		# (a library's headers)
				out += ["-isystem", args[i + 1]]
				i += 1
			elif a == "-isystem" and "/lib/gcc/" in os.path.realpath(args[i + 1]):
				i += 1			# (GCC's own headers, which this Circle names: as below)
			elif a not in ("-O3", "-nostdinc"):
				out.append(a)
			i += 1
		for d in system:
			if "/lib/gcc/" not in d:	# (GCC's own headers: clang has its own)
				out += ["-isystem", d]
		entries.append({"directory": SRC, "arguments": out + ["-O2", "-c", name], "file": name})
	with open(os.path.join(work, "compile_commands.json"), "w") as f:
		json.dump(entries, f)
	return files


def known():
	"""(file, check, a part of the line's source), each with why beside it"""
	out = []
	with open(os.path.join(HERE, "lint-known.txt")) as f:
		for line in f:
			if line.strip() and not line.startswith("#"):
				out.append(tuple(x.strip() for x in line.split(" | "))[:3])
	return out


def main():
	tidy, work, everything, asked = sys.argv[1], sys.argv[2], sys.argv[3] == "1", sys.argv[4:]
	files = database(work, everything)
	if not files:
		print("lint: make gave no commands: does it build?")
		return 1
	if asked:
		names = [os.path.relpath(os.path.abspath(os.path.join(REPO, a)), SRC) for a in asked]
		if not any(n.endswith(".h") for n in names):
			missing = [n for n in names if n not in files]
			if missing:
				print("lint: not built: " + " ".join(missing))
				return 1
			files = names

	def run(name):
		try:
			p = subprocess.run([tidy, "-p", work, "--config-file=" + os.path.join(SRC, ".clang-tidy"), "--quiet",
					    "--header-filter=.*", name], cwd=SRC, capture_output=True, text=True, timeout=900)
		except subprocess.TimeoutExpired:	# (as a warning of its own: the run fails, naming the file)
			return f"{name}:1:1: error: clang-tidy took over 900 s on it [lint-timeout]"
		return p.stdout + (p.stderr if p.returncode < 0 or "Error" in p.stderr else "")

	with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("JOBS") or os.cpu_count())) as pool:
		text = "\n".join(pool.map(run, files))

	allowed, used, seen, bad, others = known(), set(), set(), 0, 0
	show = False
	for line in text.split("\n"):
		m = re.match(r"^(\S+?):(\d+):\d+: (warning|error): (.*) \[([\w.,+-]+)\]$", line)
		if not m:
			if show and line.strip() and not re.match(r"^\d+ warnings? ", line):
				print("    " + line)		# (the source, and how it comes about)
			continue
		path = os.path.relpath(os.path.join(SRC, m.group(1)), SRC)
		at = (path, m.group(2), m.group(5))
		show = False
		if at in seen:
			continue
		seen.add(at)
		if foreign(path):
			if everything:
				print("%s:%s: %s [%s]" % (os.path.normpath(os.path.join("src", path)), m.group(2), m.group(4), m.group(5)))
				others += 1
			continue
		with open(os.path.join(SRC, path), errors="replace") as f:
			source = f.read().split("\n")[int(m.group(2)) - 1]
		match = [k for k in allowed if k[0] == path and k[1] == m.group(5) and k[2] in source]
		if match:
			used.update(match)
			continue
		print("src/%s:%s: %s [%s]" % (path, m.group(2), m.group(4), m.group(5)))
		show = True
		bad += 1
	if "Error" in text and not seen:
		print(text[-2000:])
		return 1
	if not asked:
		for k in allowed:
			if k not in used:
				print("lint: tools/lint-known.txt: not found any more: " + " | ".join(k))
				bad += 1
	print("lint: %d files, %d new%s" % (len(files), bad, ", %d in others' code" % others if everything else ""))
	return 1 if bad else 0


sys.exit(main())
