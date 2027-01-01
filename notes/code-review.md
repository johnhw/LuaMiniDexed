# Code review guide

> **Read it** when asked for a code review ("you know the drill"), with [`coding.md`](coding.md), which a review applies. For faults in what the program does: [`bug-hunt.md`](bug-hunt.md). For a stranger's pull request: [`pr-review.md`](pr-review.md).
> **State:** a guide, drawn from the reviews of December 2026.
> **In short:** a good review leaves the code shorter and gives a user more control, and loses nothing. Areas are read by reviewers who edit nothing; sceptics then try each finding *and its fix*, as one fix in seven
> was wrong; the user decides what is fixed. A short report is a good result.

## The purpose

A correct but complicated project is not the goal. The goal is CLAUDE.md's: **small,
simple, fast and configurable**, Lua-first. Reviews find bugs, but most of their value has
been in taking things away: duplication, hard-coding, special cases, awkward or redundant
APIs, and the leftovers of the C++ original. A good review leaves the code shorter and
easier to read, and gives a user more control, without losing any function.

Two kinds of user decide what "configurable" means:
- **The user who cannot rebuild the kernel**, and may not code well, but can edit simple
  Lua data structures. Most users are like this, and they must never be blocked because a
  choice was fixed in C++ or in Lua logic. The worst finding so far was a hard-coded TG
  count.
- **The performer**, for whom the instrument must never fail. A bug in the UI, a script or
  a setting must never stop the sound or the MIDI.

## What to look for

In rough order of priority. Every review covers all of these unless the request narrows
it.

1. **Bugs.** Wrong behaviour, crashes, hangs, unchecked input, races, state that a panic or
   reset does not restore. Correctness is the minimum a review guarantees, not its aim.
2. **Simplicity and clarity.** Can it be said in fewer lines, with fewer cases, more
   plainly? Look for warts, inelegance, needless complexity, long functions doing two
   jobs, and confusing state. Prefer a refactoring that removes a whole class of special
   cases to a local tidy-up.
3. **One source of truth.** The same fact must not be written twice: a constant typed into
   Lua that C++ owns, a protocol table copied into the editor's JavaScript, a list of names
   kept by hand in three places. Derive it from one place, or ask C++ for it (as
   `md_tg_max()` gives the TG count).
4. **Hard-coding, and data over logic.** Fixed numbers, names and limits should be settings
   or data tables, not code. Where possible a behaviour should be a simple Lua table a user
   can edit, not an if-chain. Performance comes first on a hot path; say when it is the
   reason something stays fixed.
5. **Lua-first.** C++ is no longer the master. It should do audio, drivers and anything at
   audio rate, and must not define behaviour in rigid or awkward ways. Look for hangovers
   from the C++ days: logic in C++ that a user would want to change, and Lua shaped around a
   C++ interface that no longer has a reason to exist.
6. **Uniform, consistent APIs.** One name should mean one thing, with one unit
   (milliseconds for times) and one sign convention. A redundant API should go. An API that
   forces a workaround on its callers should be fixed. Naming can still be changed freely
   while there are no outside users: break compatibility to get it right, and add a porting
   path only where users already have files.
7. **The coding standard** ([`coding.md`](coding.md)): layout, names, `nil, why` results,
   `fault.call`, logging, settings, ownership, no garbage on hot paths. A review may
   propose additions to the standard where the same inconsistency keeps coming back, but
   should not be dogmatic.
8. **Separation and robustness.** The core must not depend on the UI or on the HDMI code.
   Errors must be isolated (`fault.call`, owners, last-good fallbacks) so that one failure
   does not spread.
9. **Performance on the Pi.** Hot paths, garbage per frame or per event, synchronous work in
   key handlers, and boot time. Before a merge: no painful performance drops.
10. **Docs kept true.** The docs and the module API blocks must still describe what the
    code does, and stale comments are findings too.

Don't pad the list. A short report is a good result when the code is in good shape, and
say what is good where that helps the user decide. A finding about speed is a claim to
measure on the Pi before the fix, not a reason to rewrite on sight.

Not priorities: security (the user is not concerned with it on this instrument), and
compatibility with the original MiniDexed's internals.

## Kinds of review

| Asked for as | Scope and depth |
|---|---|
| "a thorough code review", "the usual priorities", "you know the drill" | Everything above, over the whole project or the named branch. Deep: split it into areas. |
| A review of a branch before a merge | The same, over the branch's diff and what it touches. Also "is it safe to merge?": performance, settings, regressions. |
| "a quick code review, not a full scouring" | Obvious bugs only, to fix before a merge. Brief. |
| "review the new X code (only)", "do not test right now" | Only that code, from reading. Nothing built or run. |
| A review from the non-compiling user's side | What can be done by editing Lua files and data alone, and what still needs a rebuild that should not. |
| A feature review, a review for gaps | Not a code review: what natural features or holes are missing, *without* feature creep. Give a prioritised list that fits the project's philosophy. |
| A review of where the project stands | A look back: how the work has gone since the fork, whether it is still heading for the goal, and what that suggests doing next. Prose, not a findings list. |
| A docs review | Whether the quickstart is plain enough for a non-technical person, whether the features and Lua surfaces are documented, whether the docs are true. |

Areas the user excludes (for example "excluding the patch editor") stay out.

## How a thorough review is run

0. **Follow the work of a player** as well as the files. The six worst findings of 26 December 2026 were all lost work, by ordinary steps in a row (load, undo, save), and each file was right by itself.
1. **Split the code into areas.** Areas used before: C++ core; C++ natives and devices;
   network and MIDI devices; the Lua runtime core; synth, MIDI and performance Lua; menus,
   keys and the PC keyboard; the HDMI screen Lua; the patch editor; tools, tests and docs.
   Give each area to a reviewer agent working in parallel.
2. **The base first:** the host tests and lint on the code as it is, so that a failure later is known for new. That all pass says little: they saw none of the
   faults that the review of 26 December 2026 found. So a reviewer also asks what a test would not see, and puts a fault back to find out.
   **Brief each reviewer** with this guide, [`coding.md`](coding.md), its files, and the findings of the
   last round still open. Reviewers are read-only: they edit no repo file and run no QEMU
   suite. They may run host checks and host harnesses to confirm a bug.
3. **The report.** Each reviewer writes a file (in the scratchpad) of findings ranked most
   important first. Each finding gives:
   - file:line;
   - the kind (bug, duplication, hard-coding, API, standard, performance, docs, stale);
   - its severity;
   - for a bug, the scenario that shows it;
   - the proposed change, with a sketch;
   - roughly how many lines it saves or adds.

   Mark each finding CONFIRMED (reproduced, or certain from the quoted code path) or
   PLAUSIBLE. Before claiming a check is missing or a function is unused, read the callers
   and grep for users. A later round says which of the last round's findings landed.

   The main session checks the reviewers' top findings against the code before they go
   to the user: a reviewer's report is a claim, made in the same confident tone whether it
   is right or wrong. Findings that cross areas (one fix touching two reviewers' files)
   are joined up here.

   **Then sceptics** (two on 26 December 2026, one for the C++ and one for Lua): given the important findings, they try to refute each, and try the
   *fix* proposed. Of some 70, one fell and many changed their severity; and **about ten of the fixes were wrong or not enough**, some of them worse than the fault (a tidier order of
   jobs broke plain MIDI bank changes in a fifth of the sequences; a "whole" save lost the data at the second save). Where they differ, they stand.

   **A reviewer for the gaps** takes what the others say they did not reach. **A tester** plays the top findings in QEMU, twenty minutes at most: that settles which are real for a player.
   At the end of each report: what was read and found sound, and what was not reached.
   **What a change shares** has a reader of its own: `tools/shared.py --changed REF` lists the marks it touches ([`coding.md`](coding.md#concurrency)); for each, look at all of its other side, not at the changed lines alone. A `CRITICAL` one among them: every caller and every early return.
4. **Summarise for the user:** the counts, then the important findings in plain words,
   grouped. The user decides what to fix. The usual answer is "fix all", sometimes "fix all
   but N". Questions go in one table, each with the answer you propose, so that the work can go on without them. A [bug hunt](bug-hunt.md) after the review and one round of fixes
   for both cost less than two rounds.
5. **Fix in groups,** in the suggested order, with one commit per coherent change. For a big
   round, give each fix agent its own build clone and branch and its own files. A change
   one agent needs in another's file goes to the integrator, not into the file. Each fix
   gets its targeted tests (the QEMU tests and host tests that cover it). The integrator
   merges the branches, fixes what crosses them, and runs `light` after each commit and `medium` for the merge
   ([`testing.md`](testing.md#the-tranches)), with the QEMU suites of what the fixes touch, by name. The whole QEMU run comes with the next release. Bisect if a test
   fails after a batch. A fix keeps the behaviour unless the finding was about the
   behaviour: a frozen output that changes must be explained by the fix ([`agents.md`](agents.md#tests-that-mislead), Tests that mislead).
6. **Record it.** The worst findings and the user's decisions go in [`history.md`](history.md), what is
   left in [`open.md`](open.md), and what the fixes changed in the subject's note and the docs. Expect
   another round: reviews have usually been repeated until one turns up only small things.
