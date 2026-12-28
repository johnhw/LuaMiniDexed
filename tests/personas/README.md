# The persona review

The 24 people of [`personas.md`](../../notes/design/personas.md), each with their walks of [`scenarios.md`](../../notes/design/scenarios.md), analysed by
agents as that note says ([How the walks are analysed](../../notes/design/scenarios.md#how-the-walks-are-analysed)). Only when asked for: some two hours, and many tokens.

```
tests/test.sh ui                  # with the menus' graph, as a tranche: when asked for
tests/personas/run.py P1 P18      # these two alone: some ten minutes
tests/personas/run.py -k chaotic  # other hands (careful, mild, confused, chaotic)
```

| File | What |
|---|---|
| [`run.py`](run.py) | for each persona a reader of the source and a sock puppet, apart, then an agent that compares the two; at the end one list of all findings. Its header has the options. It needs Claude Code (`claude`) on the PATH |
| [`box.py`](box.py) | what the puppet has in its hands: the simulated Pi ([`sim.sh`](../hostkernel/sim.sh)) with its power, knobs, display, MIDI, console and card, a command at a time |

- **What comes of it:** `qemu/out/personas/report.md`, and for each persona its `reader.md`, `puppet.md`, `findings.md`, and `puppet/log.txt`, all that the box was asked and answered.
- **It passes when all were reviewed,** whatever they found. A report is a claim: check a finding before acting on it. What is to be done goes into [`open.md`](../../notes/open.md).
- **The puppet is kept from the source** by its permissions, not by its word: it can run `./box` and nothing else, and read its own folder alone.
- **What it does less than the method asks:** each walk is played once, with one kind of hands. There is no HDMI screen, game pad, browser or ear. The check at the next start is the puppet's own, held
  against the box's log by the agent that compares.
- A new persona or walk needs nothing here: they are read from the notes, whose form the host test `personas` checks.
