#!/usr/bin/env python3
"""Adds what is new to the READMEs that list files: a Lua module (src/lua/README.md, the core dexed's), a test (tests/lua/README.md).
Its line there is the first sentence of the file's header ("-- stick.lua: a USB drive with sounds on it ..."). It goes to the end of the
last table that lists files of its folder, else of the last table: move it to where it belongs.

Usage: tools/listnew.py       says what it added. (tests/host/doclists.sh fails while one is missing.)
"""
import re
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
LISTS = [  # a README, the folder of its files, and how its row is
    ("src/lua/README.md", "src/lua", "| [`{name}`]({file}) | {about} |"),
    ("src/cores/dexed/README.md", "src/cores/dexed/lua", "| [`{name}`](lua/{file}) | {about} |"),
    ("tests/lua/README.md", "tests/lua", "| {about} | [`{name}`]({file}) |"),
]


def about(path):
    lines = []
    for line in path.read_text().split("\n"):
        if not line.startswith("--") or line == "--":
            break
        lines.append(line[2:].strip())
    text = re.sub(r"^[\w/.-]+\.lua( \([^)]*\))?: *", "", " ".join(lines))
    return re.split(r"(?<=[^.])\.(?: |$)", text)[0].replace("|", "/") or "(its header does not say)"


def main():
    for readme, folder, form in LISTS:
        page = REPO / readme
        lines = page.read_text().split("\n")
        named = set(re.findall(r"`([\w/-]+)`", page.read_text()))
        for path in sorted((REPO / folder).rglob("*.lua")):
            file = path.relative_to(REPO / folder).as_posix()
            name = file[:-4]
            if file.startswith("3rdparty/") or name in named or path.name == "buildinfo.lua":
                continue
            rows = [i for i, line in enumerate(lines) if line.startswith("|")]
            near = [i for i in rows if "/" in name and f"`{name.split('/')[0]}/" in lines[i]]
            at = (near or rows)[-1]
            lines.insert(at + 1, form.format(name=name, file=file, about=about(path)))
            print(f"{readme}: {name}, after line {at + 1}: {lines[at + 1]}")
        page.write_text("\n".join(lines))


main()
