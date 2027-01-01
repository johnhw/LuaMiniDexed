#!/usr/bin/env python3
#
# The DX7's engine before a change and after it, on one Pi, by turns: two kernels, tests/hw/synthbench.sh on each, and
# again, and what came of it: ns a note a block of each, how much slower the second is, which voices most, and whether the
# 24 voices sound the same to the bit. Two runs hours apart may differ by more than a change does.
#
# Usage: MINIDEXED_IP=... tests/hw/dx7speed.py [-n ROUNDS] BEFORE [AFTER]     (-n: 2, by turns; some 2 minutes each turn)
#   BEFORE, AFTER   a kernel for the Pi (a file, *.img), or a commit, which is built (the first time some minutes, after
#                   it only what differs) in a copy of this clone beside it, CLONE-speed, which stays for the next
#                   time. AFTER not said: this clone as it is, built in place. Commit first: kernels are told apart by that
#   SYNTH_CORE      (environment) the synths in them, as for a build: dexed alone, if not set
#   MINIDEXED_SERIAL   the console, if not telnet (tools/hwconsole.py)
# At the end the Pi has the kernel again that it had. Logs: qemu/out/hw/speed/.
#
# Exit status 0 if AFTER is at most 1% slower; 1 if more, or if it could not be measured.

import filecmp
import os
import re
import statistics
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(REPO, "tools"))
import deploy				# noqa: E402

OUT = os.path.join(REPO, "qemu", "out", "hw", "speed")
IMAGE = "kernel8-rpi4.img"
MOST = 1.0				# % slower
DEPLOY = [sys.executable, os.path.join(REPO, "tools", "deploy.py")]


def stop(why):
	sys.exit("dx7speed.py: " + why)


def run(what, log, **more):
	"""A command, what it says into a log; stops if it fails"""
	with open(os.path.join(OUT, log), "w") as f:
		if subprocess.run(what, stdout=f, stderr=subprocess.STDOUT, **more).returncode:
			stop("%s failed: %s" % (" ".join(what[:3]), f.name))


def build(where, log):
	"""The Pi 4's kernel of a clone, under its build lock"""
	print("building in %s ..." % where, flush=True)
	lock = os.path.join(where, "qemu", "out", "build.lock")
	os.makedirs(os.path.dirname(lock), exist_ok=True)
	run(["flock", lock, "tools/build-hw-all.sh", where, "4"], log, cwd=where)
	return os.path.join(where, "sdcard", IMAGE)


def kernel(what, name):
	"""The image of BEFORE or AFTER, copied to OUT"""
	to = os.path.join(OUT, name + ".img")
	if what is None:
		made = build(REPO, name + "-build.log")
	elif os.path.isfile(what):
		made = what
	else:
		sha = subprocess.run(["git", "-C", REPO, "rev-parse", "-q", "--verify", what + "^{commit}"], capture_output=True, text=True).stdout.strip()
		if not sha:
			stop("%s: no such file, and no commit here" % what)
		copy = REPO + "-speed"
		if not os.path.isdir(copy):
			print("copying this clone to %s ..." % copy, flush=True)
			run([os.path.join(REPO, "tools", "clone-built.sh"), REPO, copy], name + "-copy.log")
		run(["bash", "-c", 'set -e; git fetch -q "$1" "$2"; git -c submodule.recurse=false checkout -q --force --detach "$2"; '
		     '[ -z "$(tools/submodules.sh --missing; tools/submodules.sh --moved | grep -v "^circle-stdlib$")" ] || bash tools/submod.sh',
		     "-", REPO, sha], name + "-checkout.log", cwd=copy)
		made = build(copy, name + "-build.log")
	subprocess.run(["cp", made, to], check=True)
	said = deploy.image_build(to)
	if not said:
		stop("%s does not say which build it is" % made)
	return to, deploy.build_name(*said)


def boot(image, name):
	run(DEPLOY + ["try", "--no-lua", "--any", image], "try-%s.log" % name)


def bench(name):
	"""(ns a note a block, the sound's hash, {voice: us})"""
	env = dict(os.environ, OUT=os.path.join(OUT, name))
	said = subprocess.run([os.path.join(REPO, "tests", "hw", "synthbench.sh")], env=env, capture_output=True, text=True).stdout
	m = re.search(r"\((\d+) ns.*hash ([0-9a-f]+)", said)	# (its own verdict is of another day's numbers)
	if not m:
		stop("synthbench said: " + said.strip())
	with open(os.path.join(OUT, name, "synthbench.log"), errors="replace") as f:
		voices = {v[0].strip(): int(v[1]) for v in re.findall(r"synthbench (.{10,}?) +(\d+) us  [0-9a-f]{8}", f.read())}
	return int(m[1]), m[2], voices


def main():
	args, rounds = sys.argv[1:], 2
	if args[:1] == ["-n"] and len(args) > 1 and re.match(r"[1-9]\d*$", args[1]):
		rounds, args = int(args[1]), args[2:]
	if not 1 <= len(args) <= 2 or args[0].startswith("-"):
		stop("[-n ROUNDS] BEFORE [AFTER]: each a kernel (*.img) or a commit (its top says more)")
	if not os.environ.get("MINIDEXED_IP"):
		stop("set MINIDEXED_IP")
	os.environ.setdefault("SYNTH_CORE", "dexed")
	os.makedirs(OUT, exist_ok=True)
	kernels = [("before",) + kernel(args[0], "before"), ("after",) + kernel(args[1] if len(args) > 1 else None, "after")]
	if kernels[0][2] == kernels[1][2]:
		stop("both are %s: nothing to compare" % kernels[0][2])
	own = os.path.join(OUT, "own.img")
	run(DEPLOY + ["get", IMAGE, own], "get.log")
	had = own
	results = {"before": [], "after": []}
	try:
		for n in range(rounds):
			for name, image, said in kernels:
				boot(image, name)
				had = image
				results[name].append(bench(name))
				print("%-6s %s: %d ns" % (name, said, results[name][-1][0]), flush=True)
	finally:
		if not filecmp.cmp(had, own, shallow=False):
			print("putting the Pi's own kernel back ...", flush=True)
			boot(own, "own")
	means = [statistics.mean(r[0] for r in results[name]) for name in ("before", "after")]
	slower = (means[1] / means[0] - 1) * 100
	spread = max(max(r[0] for r in rs) - min(r[0] for r in rs) for rs in results.values())
	print("before %.0f ns a note a block, after %.0f: %+.1f%% (the runs of one kernel differ by up to %d ns)" % (means[0], means[1], slower, spread))
	voices = {v: statistics.mean(r[2][v] for r in results["after"]) / statistics.mean(r[2][v] for r in results["before"]) * 100 - 100
		  for v in results["before"][0][2]}
	worst = sorted(voices, key=voices.get, reverse=True)[:3]
	print("the voices that cost most more: " + ", ".join("%s %+.1f%%" % (v, voices[v]) for v in worst))
	hashes = [{r[1] for r in results[name]} for name in ("before", "after")]
	print("the sound: " + ("the same to the bit" if hashes[0] == hashes[1] else "NOT the same (%s, then %s)" % tuple("/".join(sorted(h)) for h in hashes)))
	if slower > MOST:
		stop("FAILED: more than %g%% slower" % MOST)


if __name__ == "__main__":
	main()
