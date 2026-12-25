#!/bin/bash
#
# Checks that tools/lua-sysex.py has the script and performance SysEx
# protocol's numbers as src/lua/scripts.lua has them: against the patch
# editor's schema (patch_editor/site/schema.json), which is made from
# scripts.lua (editor-schema.sh checks that it is current), and that the
# editor's topi.js keeps no copy of its own. Exit status 0 if so.
#
# Usage: tests/host/sysex.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
exec python3 - "$REPO" <<'PY'
import importlib.util, json, os, re, sys
repo = sys.argv[1]
bad = []

with open(os.path.join(repo, "patch_editor/site/schema.json")) as f:
    sx = json.load(f)["sysex"]
spec = importlib.util.spec_from_file_location("luasysex", os.path.join(repo, "tools/lua-sysex.py"))
py = importlib.util.module_from_spec(spec)
spec.loader.exec_module(py)
names = sorted(sx["status"], key=sx["status"].get)
if [n for n, _ in py.STATUS] != names or [sx["status"][n] for n in names] != list(range(len(names))):
    bad.append("lua-sysex.py: STATUS names %r, scripts.lua's %r" % ([n for n, _ in py.STATUS], sx["status"]))
for k, v in sx["commands"].items():
    got = getattr(py, k.upper(), None)
    if got != v:
        bad.append("lua-sysex.py: %s = %r, scripts.lua's %r" % (k.upper(), got, v))
for k, v in sx["texts"].items():
    if getattr(py, k.upper(), None) != v:
        bad.append("lua-sysex.py: %s is not scripts.lua's %r" % (k.upper(), v))
with open(os.path.join(repo, "patch_editor/site/js/topi.js")) as f:
    if re.search(r"^(?:export )?const (?:Begin|Busy|Status) = ", f.read(), re.M):
        bad.append("topi.js: its own copy of a SysEx number (take it from the schema)")
for b in bad:
    print("FAILED:", b)
if bad:
    sys.exit(1)
print("sysex: %d statuses and %d commands of lua-sysex.py are scripts.lua's"
      % (len(names), len(sx["commands"])))
PY
