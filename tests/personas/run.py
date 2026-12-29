#!/usr/bin/env python3
"""The persona review: the 24 people of notes/design/personas.md, each with their walks of notes/design/scenarios.md,
analysed by agents as that note says (How the walks are analysed), and one report of what they found. Each persona has

  reader    method (a): the source read as them. It can read this clone, and run nothing
  puppet    method (b): plays them, in a folder of its own with their entry, each walk's situation and goal, the docs they
            would open, and a simulated box (box.py). It can run ./box and read that folder: no source, no notes
  compare   reads both when both are written, and the box's own log: the findings

and at the end one more, which makes one list of all of them. The agents are Claude Code's (claude -p): it takes an
hour or two and many tokens, so it is run when it is asked for (tests/test.sh ui).

Usage: tests/personas/run.py [-j JOBS] [-m MODEL] [-k HANDS] [P1 P24 ...]     (default: all of them, 6 at a time)
       tests/personas/run.py --check     only that every persona and walk is read whole from the notes
  -k HANDS   careful, mild (the default), confused, chaotic: how steady the puppets' hands are

Written to qemu/out/personas/: report.md, and a folder for each persona. The report has all that are there, an earlier
run's too: it can be done a few at a time. Exit status 0 if all were reviewed, whatever
they found (that is for a person to weigh); 1 if one was not; 77 if there is no claude to run.
"""
import argparse, concurrent.futures, json, os, re, shutil, subprocess, sys

REPO = os.path.realpath(os.path.join(os.path.dirname(__file__), "../.."))
OUT = REPO + "/qemu/out/personas"
BOX = REPO + "/tests/personas/box.py"
# What each would read, where it is not the README and the users' docs (scenarios.md, Method (b))
READS = {"P1": [], "P5": ["README.md", "docs/quickstart.md"]}
GUIDES = {"P7": ["notes/build.md"], "P22": ["examples/scripts/README.md"], "P20": ["src/cores/README.md", "src/cores/quickstart.md", "src/cores/guide.md",
                                            "src/cores/faq.md", "src/cores/api.md"]}
HANDS = {"careful": "You read what is shown and do as you mean to.",
         "mild": "You slip about once in ten acts: a turn too far, a press too soon, a pause.",
         "confused": "You slip about once in three acts: the wrong knob, a word misread, an answer you are not sure of.",
         "chaotic": "You mostly slip, do things out of order, and now and then pull the plug in the middle."}


def personas():
    """{ P1 = { name, entry, console, files, walks = { { id, title, situation, done, uses, simulator }, ... } }, ... }"""
    people = open(REPO + "/notes/design/personas.md", encoding="utf-8").read()
    walks = open(REPO + "/notes/design/scenarios.md", encoding="utf-8").read()
    table = dict((m[1], (m[2], m[3])) for m in re.finditer(r"^\| (P\d+\.S\d+) \| ([IED ]+) \| (\w+) \|", walks, re.M))
    found = {}
    for m in re.finditer(r"^### (P\d+) (.+)\n((?:(?!^##).*\n)*)", people, re.M):
        ways = re.search(r"^\| %s [^|]*\|(.*)\|$" % m[1], people, re.M)
        if not ways:
            sys.exit("personas.md: %s has no row in Who uses which way in" % m[1])
        cells = [c.strip() for c in ways[1].split("|")]
        found[m[1]] = {"name": m[2], "entry": m[0], "console": bool(cells[5]), "files": bool(cells[6]), "network": bool(cells[7]), "gamepad": bool(cells[2]),
                       "editor": bool(cells[3]), "walks": []}
    for m in re.finditer(r"^### ((P\d+)\.S\d+) (.+)\n((?:(?!^##).*\n)*)", walks, re.M):
        part = {k: re.search(r"^- \*\*%s:\*\*((?:(?!^- \*\*).*\n?)*)" % k, m[4], re.M) for k in ("Situation", "Done")}
        if m[2] not in found or m[1] not in table or not all(part.values()):
            sys.exit("scenarios.md: %s lacks its persona, its row in the simulator's table, its Situation or its Done" % m[1])
        found[m[2]]["walks"].append({"id": m[1], "title": m[3], "situation": part["Situation"][1].strip(),
                                     "done": part["Done"][1].strip(), "uses": table[m[1]][0], "simulator": table[m[1]][1]})
    for p, person in found.items():
        if not person["walks"]:
            sys.exit("scenarios.md: %s has no walk" % p)
    return found


def agent(prompt, cwd, tools, minutes, log, model, allow=()):
    """One agent to its end: its last message, or None (why is in LOG)."""
    # (none of the user's or the project's instructions, settings, servers or skills: the prompt says it all)
    command = ["claude", "-p", "--safe-mode", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence",
               "--permission-mode", "dontAsk", "--tools", ",".join(tools)]
    command += ["--model", model] if model else []
    command += ["--allowedTools", ",".join(allow)] if allow else []
    env = {k: v for k, v in os.environ.items() if not k.startswith("CLAUDE_CODE_") and k != "CLAUDECODE"}
    with open(log, "w") as errors:
        try:
            r = subprocess.run(command, input=prompt, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=errors, text=True,
                               timeout=minutes * 60)
        except subprocess.TimeoutExpired:
            errors.write("ended after %d minutes\n" % minutes)
            return None
        if r.returncode != 0 or not r.stdout.strip():
            errors.write("exit status %d\n%s" % (r.returncode, r.stdout))
            return None
    return r.stdout


def read_as(p, person, d, a):
    return agent("""You analyse the UI of LuaMiniDexed, a synthesiser on a Raspberry Pi, as one of the people it is for: %s %s.
Do method (a), "reading the source as them", for each of this persona's walks, as notes/design/scenarios.md says under
"How the walks are analysed". Read that part (not what follows it, "What the walks found": your reading is to be your own: nor
notes/design/priorities.md; and search src/, docs/ and examples/, not all of notes/), the persona's entry in notes/design/personas.md, and their walks. Then src/lua (src/lua/README.md is its map), the menus and the docs, for what really happens
at each step. You can only read. Look at what the code does now: do not trust a note that says it.
Answer with the report alone, in Markdown: for each walk, whether it can be done and how each step goes; the five
questions; and a table of findings with the fields of "A finding". Cite the file and line, and quote the words shown. Claim only what you
read. Few and true findings are better than many. Plain British English.""" % (p, person["name"]),
                 REPO, ["Read", "Grep", "Glob"], 25, d + "/reader.log", a.m)


def play(p, person, d, a, port):
    walks = [w for w in person["walks"] if ("I" in w["uses"] or w["uses"] == "E") and w["simulator"] != "no"]
    if not walks:
        return "(no walk of this persona's can be played in the simulator)"
    home = d + "/puppet"
    os.makedirs(home + "/sim")
    for f in ("sd.img", "board"):
        subprocess.run(["cp", "--sparse=always", OUT + "/card/" + f, home + "/sim/"], check=True)
    for f in READS.get(p, ["README.md", "docs"]) + GUIDES.get(p, []):
        to = os.path.join(home, "reading", f)
        os.makedirs(os.path.dirname(to), exist_ok=True)
        (shutil.copytree if os.path.isdir(REPO + "/" + f) else shutil.copy)(REPO + "/" + f, to)
    ways = [w for w in ("console", "files", "network", "gamepad", "editor") if person[w]]
    json.dump({"repo": REPO, "port": port, "ways": ways}, open(home + "/box.json", "w"))
    with open(home + "/box", "w") as f:
        f.write('#!/bin/sh\ncd "$(dirname "$0")" && exec python3 "%s" "$@"\n' % BOX)
    os.chmod(home + "/box", 0o755)
    try:
        return agent("""You play a person who tries a synthesiser, to show where it is hard to use. Be this person: want what they want, know
only what they know, and use only what they use. You know nothing of how the box is made.

%s
Your hands: %s

The box is simulated: ./box, with no words after it, says what you can do to it (it has no HDMI screen%s or
sound that you can judge: what needs one, say that you did not play). %s

What you want to do, one after another, each from the state the last left:

%s
Find your own way. Try as this person would, and give up where they would: do not be clever for them, and do not work round what
stops them. Before you say that you are done, turn the power off and on (./box off, ./box on) and look whether it is still so.

When you have finished, turn the power off, and answer with a diary alone, in Markdown. For each walk: what you tried, in
order, what you saw and heard (the display's own words), where you stopped, hesitated or went wrong and what you believed then, what you
could not play, and whether you think it is done. Report what happened, not what ought to have. If the simulated box itself
seems at fault, say so.""" % (
            person["entry"], HANDS[a.k], "" if person["editor"] else ", browser",
            "What you may read is in the folder reading/." if READS.get(p, True) else "You have nothing to read.",
            "\n".join("- **%(id)s %(title)s.** %(situation)s\n  You are done when: %(done)s" % w for w in walks)),
            home, ["Bash", "Read", "Grep", "Glob"] + (["Write", "Edit"] if ways else []), 20 + 10 * len(walks), d + "/puppet.log", a.m,
            ["Bash(./box:*)"] + (["Edit(./**)"] if ways else []))
    finally:
        subprocess.run([home + "/box", "off"], stdout=subprocess.DEVNULL)
        if person["editor"]:
            subprocess.run([home + "/box", "editor", "quit"], stdout=subprocess.DEVNULL)
        # (what is on the card at the end, into the log, whoever may look: it goes with the card)
        json.dump({"repo": REPO, "port": port, "ways": ["files"]}, open(home + "/box.json", "w"))
        for f in ([], ["recordings", "all"]):
            subprocess.run([home + "/box", "files", *f], stdout=subprocess.DEVNULL)
        for f in ("sound.wav", "sim"):
            subprocess.run(["rm", "-rf", home + "/" + f])


def review(p, person, a, port):
    """One persona, to findings.md. What failed, or None."""
    d = OUT + "/" + p
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    with concurrent.futures.ThreadPoolExecutor(2) as pool:
        both = {"reader": pool.submit(read_as, p, person, d, a), "puppet": pool.submit(play, p, person, d, a, port)}
    log = "%s/puppet/log.txt" % d
    for name, job in both.items():
        said = job.result()
        if said is None and name == "puppet" and os.path.exists(log):
            said = "(the puppet was cut off and wrote no diary: there is only the box's log)"
        if said is None:
            return "%s: the %s did not end (%s/%s.log)" % (p, name, d, name)
        open("%s/%s.md" % (d, name), "w").write(said)
    text = agent("""Two reports on LuaMiniDexed as %s %s, written apart: by a reader of the source (%s/reader.md), and by a sock puppet that
played the persona in a simulator (%s/puppet.md; all that it did and was shown%s).
Compare them as notes/design/scenarios.md says under "Comparing the two" and "A finding". The puppet's word is no proof: hold it
against that log, above all what was there after the last start. You cannot play a step again: look in the source instead, and say what stays unproved.
Check the reader's worst findings against the source too, and drop what is wrong.
Answer in Markdown, with nothing before it: "## %s %s"; a table of the walks (done, partly, not; what was not played); then the
findings, the worst first, in a table with the fields of "A finding"; then where the two disagreed, in a few lines.
Plain British English, short.""" % (p, person["name"], d, d, ": " + log if os.path.exists(log) else "; it played nothing", p, person["name"]),
                 REPO, ["Read", "Grep", "Glob"], 20, d + "/compare.log", a.m)
    if text is None:
        return "%s: the comparison did not end (%s/compare.log)" % (p, d)
    open(d + "/findings.md", "w").write(text)


def main():
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("-j", type=int, default=6)
    ap.add_argument("-m", default="")
    ap.add_argument("-k", choices=HANDS, default="mild")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("who", nargs="*")
    a = ap.parse_args()
    people = personas()
    if a.check:
        print("%d personas, %d walks" % (len(people), sum(len(p["walks"]) for p in people.values())))
        return 0
    who = a.who or list(people)
    for p in who:
        if p not in people:
            sys.exit("run.py: no persona %s" % p)
    if not shutil.which("claude"):
        print("skipped: no claude (Claude Code) on the PATH: the personas are its agents")
        return 77
    # (the simulator built, and one new card, copied for each: before any starts)
    os.makedirs(OUT, exist_ok=True)
    r = subprocess.run([REPO + "/tests/hostkernel/sim.sh", "-n"], input="quit\n", text=True, errors="replace", capture_output=True,
                       env=dict(os.environ, SIM_DIR=OUT + "/card", HOST_PORTS="20000"), timeout=600)
    if r.returncode != 0:
        sys.exit("run.py: the simulator does not start:\n" + (r.stdout + r.stderr)[-2000:])
    failed = []
    with concurrent.futures.ThreadPoolExecutor(max(1, a.j)) as pool:
        jobs = {pool.submit(review, p, people[p], a, 20100 + 1100 * i): p for i, p in enumerate(who)}
        for job in concurrent.futures.as_completed(jobs):
            why = job.result()
            print("FAILED: " + why if why else jobs[job] + ": reviewed", flush=True)
            if why:
                failed.append(jobs[job])
    # (those of an earlier run too, whose findings are still there: so it can be done a few at a time)
    done = [p for p in people if p not in failed and os.path.exists("%s/%s/findings.md" % (OUT, p))]
    if done:
        files = ["%s/%s/findings.md" % (OUT, p) for p in done]
        text = "" if len(done) < 2 else agent("""These files hold the findings of a UI review of LuaMiniDexed, one for each persona: %s
Make one list of them. Join what is the same fault met by several; rank by severity, then by how many personas it helps, and
name each finding's walks and evidence. Say of each what the smallest mend would be, and whom it could hinder. Leave out what would only
please one, or put it last under "For one only". Keep to philosophy.md in notes/: small, simple, no sprawl.
Answer in Markdown, with nothing before it: "## The findings together", a table, and at most five lines on what to do first. Plain British English.""" %
                                              ", ".join(files), REPO, ["Read", "Grep", "Glob"], 25, OUT + "/together.log", a.m)
        if text is None:
            failed.append("together")
            print("FAILED: the findings were not put together (%s/together.log)" % OUT)
        commit = subprocess.run(["git", "-C", REPO, "describe", "--always", "--dirty"], capture_output=True, text=True).stdout.strip()
        with open(OUT + "/report.md", "w") as f:
            before = [p for p in done if p not in who]
            f.write("# The persona review\n\nOf %s, by tests/personas/run.py, with %s hands: %s.%s%s\n\n" % (
                commit, a.k, ", ".join(done), " By an earlier run: %s." % ", ".join(before) if before else "",
                " Not reviewed: %s." % ", ".join(failed) if failed else ""))
            f.write("\n\n".join(filter(None, [text] + [open(x).read() for x in files])) + "\n")
        print("report: %s/report.md" % OUT)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
