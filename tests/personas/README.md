# The persona review

The people of [`personas.md`](../../notes/design/personas.md), each with their walks of [`scenarios.md`](../../notes/design/scenarios.md), analysed by
agents as that note says ([How the walks are analysed](../../notes/design/scenarios.md#how-the-walks-are-analysed)). Only when asked for: an hour and a quarter for all, six at a time (29 December 2026: 34 minutes for the most of them, and Harry's five walks alone over 40), and many tokens: three agents a persona.

```
tests/test.sh ui                  # with the menus' graph, as a tranche: when asked for
tests/personas/run.py P1 P18      # these two alone: some ten minutes; the report has those of earlier runs too
tests/personas/run.py -k chaotic  # other hands (careful, mild, confused, chaotic)
```

| File | What |
|---|---|
| [`run.py`](run.py) | for each persona a reader of the source and a sock puppet, apart, then an agent that compares the two; at the end one list of all findings. Its header has the options. It needs Claude Code (`claude`) on the PATH |
| [`box.py`](box.py) | what the puppet has in its hands: the simulated Pi ([`sim.sh`](../hostkernel/sim.sh)) with its power, knobs, display, game pad, MIDI, console and card, a command at a time, and the patch editor's page on the persona's computer; the console, the card, the pad and the editor only if the persona uses them |

- **What comes of it:** `qemu/out/personas/report.md`, and for each persona its `reader.md`, `puppet.md`, `findings.md`, and `puppet/log.txt`, all that the box was asked and answered.
- **The patch editor** is the page that users get, kept open in a headless Chromium by [`hands.mjs`](../../patch_editor/tests/hands.mjs): `./box editor open`, then `look`, `click`, `set`, `key`, `note`, `file`, `hear`...
  (`./box editor` lists them; `+z` holds a key while something else is clicked). What it says is what can be seen; the answer to an act is what changed. What the page saves is in the puppet's folder, and what it
  opens comes from there. It has a MIDI cable to the box, both ways, and a MIDI keyboard. With no Chromium, `open` says so.
- **The same box by hand,** or from a script: `tests/personas/box.py -i FOLDER`, then a command a line (`do right press`, `editor open`; `?` says them all) until `quit`.
- **It passes when all were reviewed,** whatever they found. A report is a claim: check a finding before acting on it. What is to be done goes into [`priorities.md`](../../notes/design/priorities.md), checked, joined and ranked, and from there into [`open.md`](../../notes/open.md).
- **Keep a copy** of `qemu/out/personas/` elsewhere before a persona is reviewed again: its folder is emptied.
- **The puppet is kept from the source** by its permissions, not by its word: it can run `./box` and nothing else, and read its own folder alone.
- **What it does less than the method asks:** each walk is played once, with one kind of hands. The box has no HDMI view, hardware wiring or real DX7 SysEx. It reports audio levels, and it has no dedicated MIDI clock or OSC controls.
  The host kernel omits `readonly` and `iron`, which two puppets took for broken. It says that it is a Pi 3 with 8 TGs, and its card has 256 MB. The check at the next start is the puppet's own, held
  against the box's log by the agent that compares.
- A new persona or walk needs nothing here: they are read from the notes, whose form the host test `personas` checks.
