#!/usr/bin/env python3
#
# The build's facts, as a Lua module built into the kernel: src/LuaJIT.mk
# runs this on every build, and Lua reads them with require "buildinfo":
#
#   tag       the nearest tag before the commit ("lua-1.4.1"), or ""
#   describe  git describe --tags --dirty ("lua-1.4.1-21-g32fce6d-dirty")
#   sha       the commit's full hash
#   date      the commit's date (ISO 8601, with its time zone)
#   dirty     true if the tree had uncommitted changes to tracked files
#   stamp     the version for the boot screen (display.lua), one 16-column
#             line: the tag if the commit is exactly at it and the tree is
#             clean (a release), else the commit's date and short hash
#             ("20261221-c3e6ea8"; "+" for "-": with changes)
#
#   parts     what is built in: the synth cores, and the optional parts ("dexed pad ble")
#
# A field is one line in FIELDS below. Without git (a tarball), each is ""
# (dirty: false).
#
# The repository: the one tools/sync-to-build-clone.sh last synced from (it
# writes .git/synced-from, as the clone's own history is not the source's),
# else the one this file is in.
#
# Usage: tools/buildinfo.py OUT.lua [PART...]   (OUT is rewritten only if it changes,
# so make does not rebuild for nothing)

import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def repo():
    try:
        with open(os.path.join(ROOT, ".git", "synced-from")) as f:
            path = f.read().strip()
        if os.path.isdir(path):
            return path
    except OSError:
        pass
    return ROOT


def git(where, *args):
    try:
        return subprocess.run(["git", "-C", where, *args], capture_output=True,
                              text=True, timeout=30).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def stamp(where, dirty):
    exact = git(where, "describe", "--tags", "--exact-match", "HEAD")
    if exact and not dirty:
        return exact[:16]
    sha = git(where, "rev-parse", "--short=7", "HEAD")
    if not sha:
        return ""
    date = git(where, "show", "-s", "--format=%cd", "--date=format:%Y%m%d", "HEAD")
    return (date + ("+" if dirty else "-") + sha)[:16]


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: buildinfo.py OUT.lua [PART...]")
    where = repo()
    status = git(where, "status", "--porcelain", "--untracked-files=no")
    FIELDS = [
        ("tag", git(where, "describe", "--tags", "--abbrev=0")),
        ("describe", git(where, "describe", "--tags", "--dirty", "--always")),
        ("sha", git(where, "rev-parse", "HEAD")),
        ("date", git(where, "show", "-s", "--format=%cI", "HEAD")),
        ("dirty", status != ""),
        ("stamp", stamp(where, status != "")),
        ("parts", " ".join(sys.argv[2:])),
    ]
    lines = ["-- buildinfo.lua: made by tools/buildinfo.py at build time; do not edit",
             "return {"]
    for name, value in FIELDS:
        if isinstance(value, bool):
            lines.append("  %s = %s," % (name, "true" if value else "false"))
        else:
            lines.append("  %s = %s," % (name, '"%s"' % value.replace("\\", "\\\\").replace('"', '\\"')))
    lines.append("}")
    text = "\n".join(lines) + "\n"
    out = sys.argv[1]
    try:
        with open(out) as f:
            if f.read() == text:
                return
    except OSError:
        pass
    with open(out, "w") as f:
        f.write(text)


main()
