#!/bin/bash
#
# The verdict of the endurance run (tests/hw/endurance.py), with no Pi: a whole night with nothing wrong
# passes, and nothing else does: a count over its gate fails, and whatever was not seen (no samples, a run cut
# short, a phase that never ended, a count that is not there, files not carried) is "incomplete".
#
# Usage: tests/host/endurance.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
PYTHONDONTWRITEBYTECODE=1 python3 - "$REPO" <<'PY'
import argparse, contextlib, copy, io, json, os, re, sys, tempfile
repo = sys.argv[1]
sys.path.insert(0, os.path.join(repo, "tests", "hw"))
import endurance as e

lua = open(os.path.join(repo, "tests", "hw", "endurance.lua")).read()
names = re.findall(r'^  \{ "(\w+)", \d+', lua, re.M)
bad = 0
def check(what, got, want):
	global bad
	if got != want:
		bad += 1
		print("FAILED: %s: %s, not %s" % (what, got, want))
check("the phases are the player's", tuple(names), e.PhaseNames)

class Files:
	def __init__(self, done=300, wrong=0, failed=2): self.done, self.wrong, self.failed = done, wrong, failed
Counts = {"times": 24, "seconds": 4700, "chunks": 9, "over": 0, "late": 0, "refused": 0, "lost": 0, "bad": 0, "faults": 0,
	  "problems": 0, "worst_p999": 40, "longest_pass": 9000}
def night():
	run = {"seed": 1, "round": 24, "episodes": 99, "hung": 0, "phase": "busy", "partial": {"seconds": 30, "late": 0},
	       "results": {n: dict(Counts) for n in names}}
	history = [{"seed": 1, "memory": {"round": i // 20 + 1, "lua": 3000, "heap": 90000}} for i in range(470)]
	return {"hours": 8.0, "runs": [run], "history": history, "restarts": 0, "unanswered": 3, "files": Files(), "ended": None,
		"asked": 8.0, "minute": 60.0}
def verdict(n):
	a = argparse.Namespace(hours=n["asked"], minute=n["minute"], audible=False, files=True, resets=False)
	with tempfile.TemporaryDirectory() as d, contextlib.redirect_stdout(io.StringIO()) as said:
		v = e.report(os.path.join(d, "report.md"), a, "b", n["hours"], n["runs"], n["history"], n["restarts"], n["unanswered"], n["files"], n["ended"])
		check("report.json", json.load(open(os.path.join(d, "report.json")))["verdict"], v)
	return v, said.getvalue()
def when(what, want, change):
	n = night()
	change(n)
	v, said = verdict(n)
	check(what, v, want)
	return said
def put(where, key, value):
	return lambda n: (n if where is None else n["runs"][0] if where == "run" else n["runs"][0]["results"][where]).__setitem__(key, value)

check("a night: no trial", "a trial" in when("a night", "passed", lambda n: None), False)
check("short: a trial", "a trial" in when("ten minutes, as asked", "passed", lambda n: n.update(asked=0.16, hours=0.16, minute=5.0)), True)
when("late", "failed", put("normal", "late", 1))
when("late in the phase that was not over", "failed", put("run", "partial", {"seconds": 30, "late": 2}))
when("notes waited", "failed", put("busy", "longest_pass", 2923676))
when("a note hangs", "failed", put("run", "hung", 1))
when("a restart", "failed", put(None, "restarts", 1))
when("a file changed", "failed", put(None, "files", Files(wrong=1)))
when("Lua's memory grows", "failed", lambda n: [s["memory"].update(lua=3000 + 300 * s["memory"]["round"]) for s in n["history"]])
when("late, and cut short: failed all the same", "failed", lambda n: (put("busy", "late", 1)(n), n.update(hours=2.0)))
when("no samples", "incomplete", lambda n: n.update(runs=[], history=[], hours=8.0))
when("cut short", "incomplete", put(None, "hours", 3.0))
when("stopped by hand", "incomplete", put(None, "ended", "stopped by hand"))
when("a phase never ended", "incomplete", lambda n: n["runs"][0]["results"].pop("quiet"))
when("a count is not there", "incomplete", lambda n: n["runs"][0]["results"]["busy"].pop("late"))
when("the hanging notes were not counted", "incomplete", lambda n: n["runs"][0].pop("hung"))
when("seldom an answer", "incomplete", put(None, "unanswered", 100))
when("no file carried", "incomplete", put(None, "files", Files(done=0, failed=300)))
when("the memory was not seen", "incomplete", lambda n: [s.pop("memory") for s in n["history"]])
when("it hardly played", "incomplete", lambda n: [r.update(seconds=60) for r in n["runs"][0]["results"].values()])
print("endurance: %d wrong" % bad)
sys.exit(bad != 0)
PY
