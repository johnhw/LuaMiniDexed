#!/bin/bash
#
# Checks that the script and performance SysEx protocol's numbers are the
# same where they are written: src/lua/scripts.lua (the Pi's: M.Commands
# and M.Status), tools/lua-sysex.py (each status by scripts.lua's name)
# and the patch editor's schema (patch_editor/site/schema.json, made from
# scripts.lua; topi.js keeps no copy). Exit status 0 if they are.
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
m = re.search(r"M\.Commands\s*=\s*\{(.*?)\}", lua, re.S)
for a, b, v in re.findall(r'(?:\["(\w+)"\]|(\w+))\s*=\s*(0x[0-9A-Fa-f]+|\d+)', m.group(1) if m else ""):
    commands[(a or b).upper()] = int(v, 0)
if "BEGIN" not in commands or "REPLY" not in commands:
    bad.append("scripts.lua: no command numbers found (M.Commands)")

spec = importlib.util.spec_from_file_location("luasysex", os.path.join(repo, "tools/lua-sysex.py"))
py = importlib.util.module_from_spec(spec)
spec.loader.exec_module(py)
if [n for n, _ in py.STATUS] != names:
    bad.append("lua-sysex.py: STATUS names %r, scripts.lua's %r" % ([n for n, _ in py.STATUS], names))
for k, v in commands.items():
    if getattr(py, k, v) != v:
        bad.append("lua-sysex.py: %s = %r, scripts.lua's %r" % (k, getattr(py, k), v))

# The patch editor takes them from its schema (tools/export-editor-schema.lua
# writes scripts.lua's there): check the schema as committed
import json
sx = json.load(open(os.path.join(repo, "patch_editor/site/schema.json"))).get("sysex") or {}
for k, v in commands.items():
    if sx.get("commands", {}).get(k.lower()) != v:
        bad.append("schema.json: sysex command %s = %r, scripts.lua's %r"
                   % (k.lower(), sx.get("commands", {}).get(k.lower()), v))
if sx.get("status") != status:
    bad.append("schema.json: sysex statuses %r, scripts.lua's %r" % (sx.get("status"), status))
js = open(os.path.join(repo, "patch_editor/site/js/topi.js")).read()
if re.search(r"^(?:export )?const (?:Begin|Busy|Status) = ", js, re.M):
    bad.append("topi.js: its own copy of a SysEx number (take it from the schema)")
m = None
for b in bad:
    print("FAILED:", b)
if bad:
    sys.exit(1)
print("sysex: %d statuses and %d commands agree (scripts.lua, lua-sysex.py, the editor's schema)"
      % (len(names), len(commands)))
PY
