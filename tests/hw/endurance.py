#!/usr/bin/env python3
#
# A Pi played for hours with nobody there, and what went wrong told in the end: restarts, late sound, notes that
# hang, errors, memory that goes. tests/hw/endurance.lua plays, on the Pi, the same for the same seed: ordinary
# playing, busy playing, every note there is and the recovery from it, notes with everything changed under them,
# and quiet, 20 minutes a round. This script starts it, asks for its counts every minute, keeps them, and judges.
#
# Usage: MINIDEXED_IP=... tests/hw/endurance.py [options] HOURS        (0.05: a trial of 3 minutes, with -m 5)
#   -s SEED     the first seed (1); after a restart of the Pi it goes on with the next
#   -m SECONDS  how long a "minute" of a phase lasts (60)
#   -a          audible: else the output is faded out all the while (it is made all the same)
#   -f          files as well: 1 MB to the card and back over FTP, over and over, compared (it wears the card a little)
#   -r          a System Reset at the end of each round
#   -o DIR      where the report and the counts go (qemu/out/hw/endurance-DATE)
#
# Needs network.ftp and network.telnet, and nobody else on the console. Nothing is written to the card but the two
# test files (and -f's), which go at the end; the Pi is then reset, with its own settings and performance.
# Ctrl-C ends it early, with the report. To leave it overnight: nohup ... &
#
# In DIR: report.md; counts.jsonl, a line a minute; crash-N.log, what the Pi wrote after each restart
# (docs/configuring.md, After a crash). Exit status 0 if all the gates below are met.

import argparse
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
DEPLOY = [sys.executable, os.path.join(REPO, "tools", "deploy.py")]
CONSOLE = [sys.executable, os.path.join(REPO, "tools", "hwconsole.py")]

# What a run must meet, by phase ("*": every one): the most there may be of each
Gates = {
	"*": {"hung": 0, "bad": 0, "faults": 0, "refused": 0},
	"normal": {"late": 0, "over": 0, "lost": 0, "worst_p999": 90},
	"busy": {"late": 0, "lost": 0},
	"recover": {"late": 0},
	"notes": {"late": 0},
	"quiet": {"late": 0},
}
LuaGrowth = 2048		# KB: Lua's memory, the last quarter of the rounds against the second
HeapLoss = 4096			# KB: C++'s, the same way


class Pi:
	def __init__(self, ip):
		self.port = os.environ.get("MINIDEXED_SERIAL") or "tcp:" + ip
		self.ip = ip

	def ask(self, code, until, seconds):
		"""What the console shows until a line of Lua's begins with until"""
		try:
			p = subprocess.run(CONSOLE + ["-p", self.port, "send", "-t", str(seconds), "-u", "lua: " + until, "lua " + code],
					   capture_output=True, text=True, timeout=seconds + 40, errors="replace")
		except subprocess.TimeoutExpired:
			return ""
		return p.stdout

	def lua(self, code, until, seconds=10):
		"""The first line of Lua's that begins with until; None: it did not answer"""
		m = re.search("lua: (" + until + ".*)", self.ask(code, until, seconds))
		return m.group(1) if m else None

	def status(self):
		"""None: no answer, or not all of it"""
		out = self.ask('require("tests.endurance").status()', r"ENDURANCE\.", 10)
		try:
			return json.loads("".join(re.findall(r"lua: ENDURANCE< (.*)\|", out)))
		except ValueError:
			return None

	def deploy(self, *args):
		return subprocess.run(DEPLOY + ["--ip", self.ip, *args], capture_output=True, text=True).returncode


class Files(threading.Thread):
	"""-f: a file to the card and back, over and over"""
	def __init__(self, pi, out):
		super().__init__(daemon=True)
		self.pi, self.out, self.ended = pi, out, threading.Event()
		self.done = self.wrong = self.failed = 0

	def run(self):
		there, back = os.path.join(self.out, "file.bin"), os.path.join(self.out, "file.back")
		while not self.ended.wait(5):
			data = os.urandom(1000000)
			with open(there, "wb") as f:
				f.write(data)
			if self.pi.deploy("put", there, "endurance.bin") or self.pi.deploy("get", "endurance.bin", back):
				self.failed += 1		# (the Pi restarting, or the console's client in the way)
				continue
			with open(back, "rb") as f:
				same = hashlib.sha1(f.read()).digest() == hashlib.sha1(data).digest()
			self.done, self.wrong = self.done + 1, self.wrong + (not same)
		for f in there, back:
			if os.path.exists(f):
				os.remove(f)
		self.pi.deploy("rm", "endurance.bin")


def quarters(values):
	"""The middle of the second quarter's values and of the last's; None: too few to say"""
	n = len(values) // 4
	if n < 1:
		return None
	return tuple(sorted(part)[len(part) // 2] for part in (values[n:2 * n], values[-n:]))


def judge(runs, restarts, unanswered, files):
	"""What is wrong, in words. runs: the last status of each time the Pi ran"""
	wrong = ["the Pi restarted %d times (crash-N.log)" % restarts] if restarts else []
	for run in runs:
		if run["hung"]:
			wrong.append("seed %d: %d of %d episodes left a note hanging (the Pi's Problems name them)"
				     % (run["seed"], run["hung"], run["episodes"]))
		if run.get("stuck"):
			wrong.append("seed %d: the player stopped (an error in it?): %s" % (run["seed"], run.get("problem")))
		for phase, r in (run["results"] or {}).items():
			for what, most in {**Gates["*"], **Gates.get(phase, {})}.items():
				if what in r and r[what] > most:
					wrong.append("seed %d, %s: %s %d (at most %d)" % (run["seed"], phase, what, r[what], most))
		if run.get("capped"):
			wrong.append("seed %d: the CPU guard still held the notes down a minute after the full load" % run["seed"])
	if files and files.wrong:
		wrong.append("%d files of %d came back changed" % (files.wrong, files.done))
	if unanswered > 3:
		wrong.append("the console did not answer %d times" % unanswered)
	return wrong


def memory(history):
	"""[(what, second quarter's, last quarter's)], and what is wrong with it"""
	seen, rounds = set(), []
	for s in history:
		m = s.get("memory")
		if m and (s["seed"], m["round"]) not in seen:
			seen.add((s["seed"], m["round"]))
			rounds.append(m)
	lua, heap = quarters([m["lua"] for m in rounds]), quarters([m["heap"] for m in rounds])
	wrong = []
	if lua and lua[1] - lua[0] > LuaGrowth:
		wrong.append("Lua's memory grew from %d to %d KB" % lua)
	if heap and heap[0] - heap[1] > HeapLoss:
		wrong.append("the free heap shrank from %d to %d KB" % heap)
	return lua, heap, len(rounds), wrong


def report(path, a, build, hours, runs, history, restarts, unanswered, files):
	lua, heap, rounds, wrong = memory(history)
	wrong = judge(runs, restarts, unanswered, files) + wrong
	hot = [s["temperature"] for s in history if s.get("temperature")]
	out = ["# Endurance: %s" % ("FAILED" if wrong else "passed"), "",
	       "%s, %.2f hours of %g asked, seeds %s, a minute of %g s%s%s%s." % (
		       build, hours, a.hours, ", ".join(str(r["seed"]) for r in runs) or "none", a.minute,
		       ", audible" if a.audible else "", ", files" if a.files else "", ", resets" if a.resets else ""), ""]
	out += ["- " + w for w in wrong] + ([""] if wrong else [])
	for run in runs:
		out += ["## Seed %d: %d rounds, %d episodes of notes" % (run["seed"], run["round"], run["episodes"]), "",
			"| Phase | Minutes | Chunks | Over their time | Late | Lost input | Errors | 99.9% under | Longest pass |",
			"|---|---|---|---|---|---|---|---|---|"]
		for phase, r in sorted((run["results"] or {}).items()):
			out.append("| %s | %.1f | %d | %d | %d | %d | %d | %d%% | %.0f ms |" % (
				phase, r["seconds"] / 60, r["chunks"], r["over"], r["late"], r["lost"], r["faults"],
				r["worst_p999"], r["longest_pass"] / 1000))
		out.append("")
	out.append("Memory, %d rounds: %s." % (rounds, "Lua %d KB, then %d; free heap %d KB, then %d" % (*lua, *heap)
					       if lua and heap else "too few to tell a leak (8 are enough)"))
	if hot:
		out.append("Temperature: %d to %d C." % (min(hot), max(hot)))
	if files:
		out.append("Files: %d there and back, %d changed, %d not carried." % (files.done, files.wrong, files.failed))
	out.append("Asked %d times, no answer %d times." % (len(history) + unanswered, unanswered))
	with open(path, "w") as f:
		f.write("\n".join(out) + "\n")
	print("\n".join(out))
	return not wrong


def main():
	p = argparse.ArgumentParser(usage="endurance.py [-s SEED] [-m SECONDS] [-a] [-f] [-r] [-o DIR] HOURS")
	p.add_argument("hours", type=float)
	p.add_argument("-s", dest="seed", type=int, default=1)
	p.add_argument("-m", dest="minute", type=float, default=60)
	p.add_argument("-a", dest="audible", action="store_true")
	p.add_argument("-f", dest="files", action="store_true")
	p.add_argument("-r", dest="resets", action="store_true")
	p.add_argument("-o", dest="out", default=os.path.join(REPO, "qemu", "out", "hw", time.strftime("endurance-%Y%m%d-%H%M")))
	a = p.parse_args()
	ip = os.environ.get("MINIDEXED_IP") or sys.exit("endurance.py: set MINIDEXED_IP")
	os.makedirs(a.out, exist_ok=True)
	pi = Pi(ip)

	build = pi.lua('print("BUILD " .. require("buildinfo").describe)', "BUILD ")
	if not build:
		sys.exit("endurance.py: the console does not answer (network.telnet? another client?)")
	build = build[len("BUILD "):]
	for local, name in ((os.path.join(HERE, "endurance.lua"), "lua/tests/endurance.lua"),
			    (os.path.join(REPO, "tests", "fuzznotes.lua"), "lua/tests/fuzznotes.lua")):
		if pi.deploy("put", local, name):
			sys.exit("endurance.py: cannot copy to the card (network.ftp?)")

	def start(seed):
		# (the modules on the card are indexed as Lua starts: a full reset, which also puts all back)
		pi.lua('print("RESETTING") require("native").md_system_reset(0)', "RESETTING", 5)
		time.sleep(5)
		return pi.lua('print("STARTED " .. tostring(require("tests.endurance").start{ seed = %d, minute = %g, silent = %s, '
			      'resets = %s }))' % (seed, a.minute, str(not a.audible).lower(), str(a.resets).lower()),
			      "STARTED true", 20)

	signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
	began, seed = time.time(), a.seed
	runs, history, restarts, unanswered = [], [], 0, 0
	files = Files(pi, a.out) if a.files else None
	print("endurance: %s for %g hours, to %s" % (build, a.hours, a.out), flush=True)
	log = open(os.path.join(a.out, "counts.jsonl"), "w")
	try:
		if not start(seed):
			sys.exit("endurance.py: it did not start: look at the Pi's log")
		if files:
			files.start()
		last = None
		while time.time() - began < a.hours * 3600:
			time.sleep(max(5, min(60, a.minute)))
			s = pi.status()
			if s is None or not s.get("on"):
				# not there: it restarted, or the network is away for a moment
				up = pi.lua('print("UP " .. math.floor(require("sched").now() / 1e6) .. " " .. '
					    'tostring(require("blackbox").last_end()))', "UP ", 20)
				if up is None or last and int(up.split()[1]) >= last["up"]:
					unanswered += 1
					continue
				restarts += 1
				print("endurance: the Pi restarted, up %s s, the last boot ended %s" % tuple(up.split()[1:3]), flush=True)
				time.sleep(10)			# (it writes what came before)
				pi.deploy("get", "minidexed-crash.log", os.path.join(a.out, "crash-%d.log" % restarts))
				if last:
					runs.append(last)
				last, seed = None, seed + 1
				if restarts >= 5 or not start(seed):	# (more: safe boots, with no network)
					break
				continue
			last = s
			history.append(s)
			log.write(json.dumps({"time": round(time.time() - began), **s}) + "\n")
			log.flush()
			print("endurance: %6.0f s  seed %d round %d %-8s %d hung, %s C" % (
				time.time() - began, s["seed"], s["round"], s.get("phase"), s["hung"], s.get("temperature")), flush=True)
			if s.get("stuck"):
				break
	except KeyboardInterrupt:
		print("endurance: ended early")
	if last:
		runs.append(last)
	hours = (time.time() - began) / 3600
	if files:
		files.ended.set()
		files.join(120)
	pi.lua('require("tests.endurance").stop() print("STOPPED")', "STOPPED", 10)
	for name in "lua/tests/endurance.lua", "lua/tests/fuzznotes.lua":
		pi.deploy("rm", name)
	pi.lua('print("RESETTING") require("native").md_system_reset(0)', "RESETTING", 5)
	return 0 if report(os.path.join(a.out, "report.md"), a, build, hours, runs, history, restarts, unanswered, files) else 1


sys.exit(main())
