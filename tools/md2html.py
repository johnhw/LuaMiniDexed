#!/usr/bin/env python3
#
# md2html.py: a Markdown file as an HTML fragment, for the patch editor's
# Help tab: docs/patch_editor.md becomes patch_editor/site/help.html.
# The editor's build runs it (patch_editor/wasm/build.sh), and the
# editor's tests check the page is up to date (--check).
#
# Usage: tools/md2html.py [--check] [IN.md OUT.html]
#   (default: docs/patch_editor.md patch_editor/site/help.html)
#   --check    exit 1, writing nothing, if OUT is not what IN makes
#
# Only the Markdown the docs use: headings (with ids, as GitHub makes
# them), paragraphs, lists (nested by indenting), tables, fenced code,
# and inline code, **bold**, *italic* and [links](url). A link to a web
# page opens in a new tab; one to a heading here (#id) stays; one to
# another file (another doc, which the site does not have) is its text
# only. Images are left out.

import html
import re
import sys
from pathlib import Path

Root = Path(__file__).resolve().parent.parent
Default = (Root / "docs/patch_editor.md", Root / "patch_editor/site/help.html")


def slug(text):
	"""A heading's id, as GitHub makes it"""
	s = re.sub(r"[^\w\- ]", "", text.lower()).strip()
	return s.replace(" ", "-")


def inline(text):
	"""Inline Markdown: code spans are set aside first, so nothing inside them is touched"""
	code = []

	def aside(m):
		code.append("<code>" + html.escape(m.group(1), quote=False) + "</code>")
		return f"\0{len(code) - 1}\0"
	s = html.escape(re.sub(r"`([^`]*)`", aside, text), quote=False)
	s = re.sub(r"!\[[^\]]*\]\([^)]*\)", "", s)
	s = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", s)
	s = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", s)

	def link(m):
		label, url = m.group(1), html.unescape(m.group(2))
		if re.match(r"https?://", url):
			return f'<a href="{html.escape(url)}" target="_blank" rel="noopener">{label}</a>'
		if url.startswith("#"):
			return f'<a href="{html.escape(url)}">{label}</a>'
		return label
	s = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", link, s)
	return re.sub(r"\0(\d+)\0", lambda m: code[int(m.group(1))], s)


def cells(line):
	return [c.strip() for c in line.strip().strip("|").split("|")]


def convert(md):
	lines = md.replace("\r\n", "\n").split("\n")
	out, para, lists = [], [], []	# lists: the open lists' (indent, tag)
	item_open = False

	def end_para():
		if para:
			text = inline(" ".join(para))
			out.append(text if lists else f"<p>{text}</p>")
			para.clear()

	def close_lists(indent=-1):
		nonlocal item_open
		end_para()
		while lists and lists[-1][0] > indent:
			out.append(f"</li></{lists.pop()[1]}>")
			item_open = bool(lists)

	i = 0
	while i < len(lines):
		line = lines[i]
		stripped = line.strip()
		indent = len(line) - len(line.lstrip(" "))

		if stripped.startswith("```"):
			close_lists()
			code = []
			i += 1
			while i < len(lines) and not lines[i].strip().startswith("```"):
				code.append(lines[i])
				i += 1
			out.append("<pre><code>" + html.escape("\n".join(code), quote=False) + "</code></pre>")
			i += 1
			continue

		if not stripped:
			end_para()
			# a list goes on past a blank line only if the next line is in it
			j = i + 1
			while j < len(lines) and not lines[j].strip():
				j += 1
			nxt = lines[j] if j < len(lines) else ""
			if lists and not (re.match(r"\s*([-*]|\d+\.) ", nxt) or (nxt.startswith(" ") and nxt.strip())):
				close_lists()
			i += 1
			continue

		m = re.match(r"(#{1,6}) (.*)", stripped)
		if m and indent == 0:
			close_lists()
			n, text = len(m.group(1)), m.group(2).strip()
			out.append(f'<h{n} id="{slug(text)}">{inline(text)}</h{n}>')
			i += 1
			continue

		if stripped.startswith("|") and i + 1 < len(lines) and re.match(r"\s*\|[\s:|-]+\|\s*$", lines[i + 1]):
			close_lists()
			head = cells(line)
			rows = []
			i += 2
			while i < len(lines) and lines[i].strip().startswith("|"):
				rows.append(cells(lines[i]))
				i += 1
			out.append("<table><thead><tr>" + "".join(f"<th>{inline(c)}</th>" for c in head) + "</tr></thead><tbody>")
			for r in rows:
				out.append("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>")
			out.append("</tbody></table>")
			continue

		m = re.match(r"(\s*)([-*]|\d+\.) (.*)", line)
		if m:
			end_para()
			tag = "ol" if m.group(2)[0].isdigit() else "ul"
			if lists and indent < lists[-1][0]:
				close_lists(indent)
			if not lists or indent > lists[-1][0]:
				out.append(f"<{tag}><li>")
				lists.append((indent, tag))
			else:
				out.append("</li><li>")
			item_open = True
			para.append(m.group(3).strip())
			i += 1
			continue

		if lists and indent == 0:
			close_lists()
		para.append(stripped)
		i += 1

	close_lists()
	return "\n".join(out) + "\n"


def main(argv):
	check = "--check" in argv
	args = [a for a in argv if a != "--check"]
	src, dst = (Path(args[0]), Path(args[1])) if len(args) == 2 else Default
	page = (f"<!-- Made by tools/md2html.py from {src.name}: do not edit. -->\n"
		+ convert(src.read_text(encoding="utf-8")))
	if check:
		if not dst.exists() or dst.read_text(encoding="utf-8") != page:
			print(f"{dst} is out of date: run tools/md2html.py", file=sys.stderr)
			return 1
		return 0
	dst.write_text(page, encoding="utf-8", newline="\n")
	return 0


if __name__ == "__main__":
	sys.exit(main(sys.argv[1:]))
