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
# (docs/configuring.md, After a crash); report.json, the verdict for a program. The verdict, and the exit status:
#   passed (0)      it played as long as was asked, every phase came to its end, all was counted, and the gates
#                   below are met. Shorter than a night (NightHours, -m 60), it says that it was a trial
#   failed (1)      a gate was not met
#   incomplete (2)  none was seen to fail, but something was not seen at all: that is no pass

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

# What a run must meet, by phase ("*": every one): the most there may be of each. (longest_pass, us: notes wait for
# a pass of the main loop. A System Reset, -r, takes 350 ms; an FTP upload once took 2.9 s: notes/open.md)
Gates = {
	"*": {"bad": 0, "faults": 0, "refused": 0, "longest_pass": 500000},
	"normal": {"late": 0, "over": 0, "lost": 0, "worst_p999": 90},
	"busy": {"late": 0, "lost": 0},
	"recover": {"late": 0},
	"notes": {"late": 0},
	"quiet": {"late": 0},
}
PhaseNames = ("normal", "busy", "full", "recover", "notes", "quiet")	# (endurance.lua's M.Phases)
NightHours = 6
# What there must be to say anything: the most of the questions that may go without an answer, and of the files not
# carried (the Pi takes one FTP client); the least of the time that was played and counted; the rounds to tell a leak
Unanswered, Uncarried, Played, MemoryRounds = 0.05, 0.1, 0.8, 8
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


def judge(runs, restarts, files, whys=()):
	"""What is wrong, in words. runs: the last status of each time the Pi ran; whys: what it said of each restart"""
	wrong = ["the Pi restarted %d times (crash-N.log)%s" % (restarts, ": " + "; ".join(whys) if whys else "")] if restarts else []
	for run in runs:
		seed = run.get("seed")
		if run.get("hung"):
			wrong.append("seed %s: %d of %s episodes left a note hanging (the Pi's Problems name them)"
				     % (seed, run["hung"], run.get("episodes")))
		if run.get("stuck"):
			wrong.append("seed %s: the player stopped (an error in it?): %s" % (seed, run.get("problem")))
		for phase, r in phases(run):
			for what, most in gates(phase).items():
				if r.get(what, 0) > most:
					wrong.append("seed %s, %s: %s %d (at most %d)" % (seed, phase, what, r[what], most))
		if run.get("capped"):
			wrong.append("seed %s: the CPU guard still held the notes down a minute after the full load" % seed)
	if files and files.wrong:
		wrong.append("%d files of %d came back changed" % (files.wrong, files.done))
	return wrong


def why(path):
	"""What the Pi wrote of why it restarted (blackbox.lua)"""
	try:
		with open(path, errors="replace") as f:
			return re.search("^Why: (.*)", f.read(4096), re.M).group(1)
	except (OSError, AttributeError):
		return "it did not say"


def gates(phase):
	return {**Gates["*"], **Gates.get(phase, {})}


def phases(run):
	"""(name, counts) of each phase of a run, and of the one that its last status came in the middle of"""
	partial = run.get("partial") or {}
	return sorted((run.get("results") or {}).items()) + ([(run.get("phase"), partial)] if partial else [])


def lacking(a, hours, runs, history, unanswered, files, rounds, ended):
	"""What there is no evidence of: with any of it nothing was shown to be well. In words"""
	out = []
	if ended:
		out.append("it ended early: " + ended)
	if hours < 0.98 * a.hours:
		out.append("%.2f hours of %g" % (hours, a.hours))
	if not history:
		return out + ["the Pi never said how it went"]
	asked = len(history) + unanswered
	if unanswered > 3 and unanswered > Unanswered * asked:
		out.append("no answer %d times of %d" % (unanswered, asked))
	played = sum(r.get("seconds", 0) for run in runs for _, r in phases(run))
	if played < Played * hours * 3600:
		out.append("only %.2f hours of it played and counted" % (played / 3600))
	done = {name for run in runs for name in run.get("results") or {}}
	for name in PhaseNames:
		if name not in done:
			out.append("the phase \"%s\" never came to its end" % name)
	for run in runs:
		gone = {what for phase, r in (run.get("results") or {}).items() for what in gates(phase) if what not in r}
		gone |= {what for what in ("seed", "round", "episodes", "hung") if what not in run}
		if gone:
			out.append("seed %s: not counted: %s" % (run.get("seed"), ", ".join(sorted(gone))))
	if files and (files.done == 0 or files.failed > Uncarried * (files.done + files.failed)):
		out.append("of %d files %d were not carried" % (files.done + files.failed, files.failed))
	if night(a) and rounds < MemoryRounds:
		out.append("the memory after %d rounds only (%d tell a leak)" % (rounds, MemoryRounds))
	return out


def night(a):
	"""Asked for as the run before a release is; anything less is a trial"""
	return a.hours >= NightHours and a.minute >= 60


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


def report(path, a, build, hours, runs, history, restarts, unanswered, files, ended=None, whys=()):
	"""The report written and shown; passed, failed or incomplete"""
	lua, heap, rounds, leaks = memory(history)
	wrong = judge(runs, restarts, files, whys) + leaks
	missing = lacking(a, hours, runs, history, unanswered, files, rounds, ended)
	verdict = "failed" if wrong else "incomplete" if missing else "passed"
	hot = [s["temperature"] for s in history if s.get("temperature")]
	out = ["# Endurance: %s%s" % (verdict.upper() if verdict != "passed" else verdict,
				      "" if night(a) else " (a trial: a night is %d hours or more, -m 60)" % NightHours), "",
	       "%s, %.2f hours of %g asked, seeds %s, a minute of %g s%s%s%s." % (
		       build, hours, a.hours, ", ".join(str(r.get("seed")) for r in runs) or "none", a.minute,
		       ", audible" if a.audible else "", ", files" if a.files else "", ", resets" if a.resets else ""), ""]
	for title, lines in ("Wrong:", wrong), ("Not shown, so not known to be well:", missing):
		if lines:
			out += [title, ""] + ["- " + line for line in lines] + [""]
	for run in runs:
		out += ["## Seed %s: %s rounds, %s episodes of notes" % (run.get("seed"), run.get("round"), run.get("episodes")), "",
			"| Phase | Minutes | Chunks | Over their time | Late | Lost input | Errors | 99.9% under | Longest pass |",
			"|---|---|---|---|---|---|---|---|---|"]
		for phase, r in sorted((run.get("results") or {}).items()):
			n = lambda what: r.get(what, 0)
			out.append("| %s | %.1f | %d | %d | %d | %d | %d | %d%% | %.0f ms |" % (
				phase, n("seconds") / 60, n("chunks"), n("over"), n("late"), n("lost"), n("faults"),
				n("worst_p999"), n("longest_pass") / 1000))
		out.append("")
	out.append("Memory, %d rounds: %s." % (rounds, "Lua %d KB, then %d; free heap %d KB, then %d" % (*lua, *heap)
					       if lua and heap else "too few to tell a leak (%d are enough)" % MemoryRounds))
	if hot:
		out.append("Temperature: %d to %d C." % (min(hot), max(hot)))
	if any("voltage" in (s.get("problem") or "") for s in history):
		out.append("**The supply's voltage was too low** at some time: a restart may be its doing.")
	if files:
		out.append("Files: %d there and back, %d changed, %d not carried." % (files.done, files.wrong, files.failed))
	out.append("Asked %d times, no answer %d times." % (len(history) + unanswered, unanswered))
	with open(path, "w") as f:
		f.write("\n".join(out) + "\n")
	with open(os.path.splitext(path)[0] + ".json", "w") as f:
		json.dump({"verdict": verdict, "night": night(a), "wrong": wrong, "missing": missing, "build": build, "hours": hours,
			   "asked": vars(a), "seeds": [r.get("seed") for r in runs], "restarts": restarts, "unanswered": unanswered}, f, indent=1)
	print("\n".join(out))
	return verdict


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
	ip = os.environ.get("MINIDEXED_IP") or p.error("set MINIDEXED_IP")
	os.makedirs(a.out, exist_ok=True)
	pi = Pi(ip)

	def give_up(why):
		print("endurance.py: " + why, file=sys.stderr)
		sys.exit(2)

	build = pi.lua('print("BUILD " .. require("buildinfo").describe .. " on a Pi " .. require("config").platform.Model)', "BUILD ")
	if not build:
		give_up("the console does not answer (network.telnet? another client?)")
	build = build[len("BUILD "):]
	for local, name in ((os.path.join(HERE, "endurance.lua"), "lua/tests/endurance.lua"),
			    (os.path.join(REPO, "tests", "fuzznotes.lua"), "lua/tests/fuzznotes.lua")):
		if pi.deploy("put", local, name):
			give_up("cannot copy to the card (network.ftp?)")

	def start(seed):
		# (the modules on the card are indexed as Lua starts: a full reset, which also puts all back)
		pi.lua('print("RESETTING") require("native").md_system_reset(0)', "RESETTING", 5)
		time.sleep(5)
		return pi.lua('print("STARTED " .. tostring(require("tests.endurance").start{ seed = %d, minute = %g, silent = %s, '
			      'resets = %s }))' % (seed, a.minute, str(not a.audible).lower(), str(a.resets).lower()),
			      "STARTED true", 20)

	signal.signal(signal.SIGTERM, lambda *_: (_ for _ in ()).throw(KeyboardInterrupt()))
	began, seed = time.time(), a.seed
	runs, history, restarts, unanswered, last, ended, whys = [], [], 0, 0, None, None, []
	files = Files(pi, a.out) if a.files else None
	print("endurance: %s for %g hours, to %s" % (build, a.hours, a.out), flush=True)
	log = open(os.path.join(a.out, "counts.jsonl"), "w")
	try:
		if not start(seed):
			give_up("it did not start: look at the Pi's log")
		if files:
			files.start()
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
				whys.append(why(os.path.join(a.out, "crash-%d.log" % restarts)))
				if last:
					runs.append(last)
				last, seed = None, seed + 1
				if restarts >= 5 or not start(seed):	# (more: safe boots, with no network)
					ended = "the Pi could not be started again"
					break
				continue
			last = s
			history.append(s)
			log.write(json.dumps({"time": round(time.time() - began), **s}) + "\n")
			log.flush()
			print("endurance: %6.0f s  seed %d round %d %-8s %d hung, %s C" % (
				time.time() - began, s["seed"], s["round"], s.get("phase"), s["hung"], s.get("temperature")), flush=True)
			if s.get("stuck"):
				ended = "the player stopped"
				break
		last = last and pi.status() or last		# (what came since)
	except KeyboardInterrupt:
		ended = "stopped by hand"
	except Exception as e:					# (of ours: what was seen is still told)
		ended = "%s: %s" % (type(e).__name__, e)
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
	verdict = report(os.path.join(a.out, "report.md"), a, build, hours, runs, history, restarts, unanswered, files, ended, whys)
	return {"passed": 0, "failed": 1, "incomplete": 2}[verdict]


if __name__ == "__main__":
	sys.exit(main())
