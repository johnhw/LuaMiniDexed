# Writing and reviewing user documentation

> **Read it** when a change affects what someone plays, connects, configures, saves or recovers, and when reviewing a user guide.
> **State:** guide and checklist.
> **In short:** pick a reader and a task from the personas. Give that reader enough to finish the task and check the result. Verify examples, defaults and labels against the running build or its source. Read the result in the form the user gets, including the release bundle. Walk the instructions from the reader's starting point all the way to a first sound, a saved file or whatever they came to do.

**Parts:** [Choose the page](#choose-the-page) · [Writing checklist](#writing-checklist) · [Technical checklist](#technical-checklist) · [Run the review](#run-the-review)

## Choose the page

Use [`design/personas.md`](design/personas.md) to establish what the
reader knows and what they have connected. Pick the relevant walk in
[`design/scenarios.md`](design/scenarios.md). Read its starting state,
what the person must see or hear, and what counts as done. A ready-made
box, a Pi on a workbench and a screen-reader setup need different first
steps even if they reach the same menu.

| If the reader wants to | Start here |
|---|---|
| Choose a route through the docs | The top [`README.md`](../README.md) and the user index [`docs/README.md`](../docs/README.md) |
| See what the instrument can do | The feature map [`docs/features.md`](../docs/features.md) |
| Connect it and hear a first sound | [`docs/quickstart.md`](../docs/quickstart.md) |
| Complete a task while playing, building or editing | The relevant guide, such as [`docs/performances.md`](../docs/performances.md), [`docs/wiring.md`](../docs/wiring.md) or [`docs/patch_editor.md`](../docs/patch_editor.md) |
| Recover from a symptom | [`docs/troubleshooting.md`](../docs/troubleshooting.md), with links to specialised recovery instructions |
| Check a default, range, file or function | [`docs/configuring.md`](../docs/configuring.md), [`docs/settings.md`](../docs/settings.md) or [`docs/lua_api.md`](../docs/lua_api.md) |
| See what an upgrade changes | [`docs/changes.md`](../docs/changes.md). Put the upgrade action where a player can find it. |

Keep the full procedure in one place. Give readers a short route there
from wherever they are likely to look. Keep implementation reasons and
maintainer workflows in [`notes/`](README.md).

## Writing checklist

- [ ] **Start with the reader's goal.** Make the first heading or paragraph
  answer why the reader is here. State equipment, permissions or files
  they need before the step that depends on them.
- [ ] **Give the next action in plain English.** Prefer short active
  sentences and British spelling. Use an explicit subject or name when
  “it” or “there” could mean two things. Read dense paragraphs aloud
  and break them at changes of action or purpose. Keep the explanation
  that helps the reader choose, recover or understand the result.
- [ ] **Use the reader's vocabulary first.** Define terms such as voice,
  tone generator (TG) and performance when they first affect a choice.
  Match menu labels, key names, prompts and error messages exactly.
  Spell out what a device-specific button does where you ask for it.
- [ ] **Order steps as the reader does them.** Use numbered steps for a
  sequence and a table for choices or a reference. Put a warning before
  the operation that can erase a card, overwrite a performance, interrupt
  sound or disconnect a user. Give the expected result and the next move
  if the screen or sound differs.
- [ ] **Keep entry points short.** Offer a first sound from the equipment
  the reader already has. Put key tables or advanced options after that
  route. Link from symptoms to fixes and from a guide to precise details.
  Remove repeated explanations once a good destination exists.
- [ ] **Make the guide usable without the picture.** Give diagrams and
  screenshots meaningful alt text, and name the steps, positions or
  connections in text. Use colour and screenshots as supporting cues.
  Give a text or console route when the instrument has one and the task
  can reasonably be done without a display. Use maintainable diagrams
  such as Mermaid for relationships and keep the essential information
  readable in a plain Markdown viewer.

## Technical checklist

- [ ] **Name the context.** Check the release card and board preset
  separately from the built-in default. State any dependency on a Pi
  model, enabled feature, boot mode, script, controller or input/output
  route. Distinguish behaviour in the source tree from a shipped release.
- [ ] **Follow the real path.** Check menu labels and what Select does in
  the handlers, including confirmation, Back and undo. Follow paths on
  each applicable layout, including intermediate groups such as
  **Tone → TG1-8** when they appear. Check pin numbers,
  voltage and I²C addresses against the board and hardware documentation.
  Check MIDI port, direction, channel and numbering against the actual
  routing. For a browser, check which actions are available in its
  desktop and phone layouts and whether they require MIDI or SysEx.
- [ ] **Verify complete examples.** Check syntax, tool arguments and
  working directory. Say what to replace and what the command does to a
  file or instrument. Mark a partial snippet as such. If a script starts
  a persistent action, show how to stop or remove it. Run the example or
  trace its normal entry point.
- [ ] **Follow the data through a restart.** State what is auditioned,
  saved to a bank, made the startup sound, or kept only in memory. Cover
  confirmations and the actual destination or a way to find it. Check
  whether the LCD, dashboard and log show a number, a name or a full
  path. Check the read-only case. For exports, check format, data omitted and the receiving
  device or program. A message that says “Saved” is only the first check.
- [ ] **Check links and generated material.** Keep existing heading
  anchors where possible. Check links in the repository and in the
  release layout. Open the staged docs from outside the source checkout
  and check that required guides, screenshots, tools and examples travel
  with them. Image, files and editor ZIPs contain different material.
  Separate the reader's offline route from optional source references.
  Update the source of a
  generated reference and regenerate it. Regenerate the editor Help from
  [`docs/patch_editor.md`](../docs/patch_editor.md) with
  [`tools/md2html.py`](../tools/md2html.py), and open the rendered Help
  when the change affects its structure or links.
- [ ] **Keep cross-references current.** Link a new page from the right
  entry point. Look for old claims when changing a default, a procedure
  or an error message. Update the release text or changelog for changes
  a player needs to know about.

## Run the review

1. Walk the instructions in order from the scenario's actual starting
   point. Read only what the reader would see, and note the first missing
   action or piece of information. Trace it in the source and, when useful,
   walk it on the [host simulator](../tests/hostkernel/README.md) or the
   browser. Use disposable files for changes and saves.
2. Walk an adjacent failure path. For first sound, try to work out whether
   silence follows MIDI, routing, mute or output. For a save, check where
   the result went and whether it loads again. Fix the guide that owns the
   procedure. If the same kind of problem could recur, tighten the relevant
   checklist item.
3. Run the affected checks below. Use the
   [testing note](testing.md#the-tranches) for the broader suite and the
   [hardware rules](testing.md#rules-so-that-the-pi-stays-reachable) if a
   real Pi is needed.

| Check | What it covers |
|---|---|
| `tests/host/run.sh doclinks doclists` | Tracked links and anchors, indexed files, manually maintained lists and note summaries |
| `tests/host/run.sh docsamples` | Lua syntax, loading recognised settings examples, and menu item coverage in the reference. Walk menu paths and commands yourself. |
| `tests/host/run.sh generated release` | Generated copies, tools named by the docs and selected staged files. Also open assets and follow the reader's links in the staged copy. |
| `tests/host/run.sh pinsafe bootmodes` | LCD walkthrough prompt text and the boot-mode reference, when touched |
| `python3 tools/md2html.py --check` | The editor Help matches the guide. Use the editor or the browser test when changing how a task is described there. |

Report what was read against the source, what was followed in simulation, and
anything that needed hardware or a browser you did not have. For example,
a simulator can confirm that a menu writes a WAV and which file it writes.
It cannot confirm that a particular set of powered speakers is connected.
