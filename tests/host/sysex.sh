#!/bin/bash
#
# Checks that the script and performance SysEx protocol's numbers are the
# same in its three implementations: src/lua/scripts.lua (the Pi's: the
# command numbers and M.Status), tools/lua-sysex.py (each status by
# scripts.lua's name) and the patch editor's patch_editor/site/js/topi.js
# (the commands, and as many statuses, if its table is there: it may come
# from the editor's schema instead). Exit status 0 if they are.
#
# Usage: tests/host/sysex.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
exec python3 - "$REPO" <<'PY'
import importlib.util, os, re, sys
repo = sys.argv[1]
bad = []

lua = open(os.path.join(repo, "src/lua/scripts.lua")).read()
m = re.search(r"M\.Status\s*=\s*\{(.*?)\}", lua, re.S)
status = {k: int(v) for k, v in re.findall(r"(\w+)\s*=\s*(\d+)", m.group(1))} if m else {}
names = [k for k, _ in sorted(status.items(), key=lambda kv: kv[1])]
if not names or [status[n] for n in names] != list(range(len(names))):
    bad.append("scripts.lua: M.Status is not numbered 0, 1, 2...: %r" % status)
commands = {}
for left, right in re.findall(r"^local ((?:[A-Z]\w*, )*[A-Z]\w*) = ([0-9x, A-F]+)$", lua, re.M):
    for k, v in zip(left.split(", "), right.split(", ")):
        commands[k.upper()] = int(v, 0)
if "BEGIN" not in commands or "REPLY" not in commands:
    bad.append("scripts.lua: no command numbers found (local Begin, ... = 1, ...)")

spec = importlib.util.spec_from_file_location("luasysex", os.path.join(repo, "tools/lua-sysex.py"))
py = importlib.util.module_from_spec(spec)
spec.loader.exec_module(py)
if [n for n, _ in py.STATUS] != names:
    bad.append("lua-sysex.py: STATUS names %r, scripts.lua's %r" % ([n for n, _ in py.STATUS], names))
for k, v in commands.items():
    if getattr(py, k, v) != v:
        bad.append("lua-sysex.py: %s = %r, scripts.lua's %r" % (k, getattr(py, k), v))

js = open(os.path.join(repo, "patch_editor/site/js/topi.js")).read()
jsc = {}
for decl in re.findall(r"^(?:export )?const ([A-Z]\w* = [0-9x A-Fa-f]+(?:, [A-Z]\w* = [0-9xA-Fa-f]+)*);", js, re.M):
    for k, v in re.findall(r"([A-Z]\w*) = ([0-9xA-Fa-f]+)", decl):
        jsc[{"ANSWER": "SEND"}.get(k.upper(), k.upper())] = int(v, 0)
for k, v in jsc.items():
    if k in commands and commands[k] != v:
        bad.append("topi.js: %s = %r, scripts.lua's %r" % (k, v, commands[k]))
if not any(k in commands for k in jsc):
    bad.append("topi.js: no command numbers found")
if "BUSY" in jsc and jsc["BUSY"] != status.get("busy"):
    bad.append("topi.js: Busy = %r, scripts.lua's busy %r" % (jsc["BUSY"], status.get("busy")))
m = re.search(r"Status = \[(.*?)\n\];", js, re.S)
if m:
    n = len(re.findall(r"^\s*'(?:[^'\\]|\\.)*',?\s*$", m.group(1), re.M))
    if n != len(names):
        bad.append("topi.js: %d statuses, scripts.lua has %d" % (n, len(names)))

for b in bad:
    print("FAILED:", b)
if bad:
    sys.exit(1)
print("sysex: %d statuses and %d commands agree (scripts.lua, lua-sysex.py, topi.js%s)"
      % (len(names), len(commands), "" if m else ": no status table there"))
PY
