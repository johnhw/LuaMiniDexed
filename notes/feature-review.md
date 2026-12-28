# The review after a new feature

> **Read it** when a new feature works and is committed: before you call it done. Not after a review, a bug fix or a refactoring: those have [`code-review.md`](code-review.md) and [`bug-hunt.md`](bug-hunt.md).
> **State:** binding, since 28 December 2026.
> **In short:** whoever built the feature, while they still remember building it, lists the warts they met: what they wrote more than once, steps that added nothing, what they had to work around,
> what they had to dig for, and the traps. Each finding says where it is, what it costs the next person, and its fix. Report them to the user, ranked, and fix those the user accepts, in their own commits.

**Parts:** [Why](#why), [When](#when), [The questions](#the-questions), [The report](#the-report), [Then](#then).

## Why

A feature shows what the code makes hard. Its author knows, for an hour or so, which files they touched only because
a list had to name the new thing, which check they satisfied by rote, and which note they wished had been there. A
review later sees the result, not the friction, and that knowledge is lost with the context. The first of these reviews
(two effects on the mix) found that a new effect touched about thirty files, most of them to say the same thing again.

## When

- After a **new feature** is working, tested (its tranche) and committed, and before it is reported as done.
- Not after a review, a bug fix, a refactoring, notes alone or a merge.
- By the agent that built it, from its own memory of the work, not by a fresh agent: a fresh one sees only the code.

## The questions

Answer each from what happened, not from a reading of the code. Name files.

1. **Repetition.** What did you write in more than one place: a list of names, a default, a count, a limit, the same
   comment or the same sentence in the docs? Which one place could the others come from: a table, a glob, a generator,
   a loop over what is registered?
2. **Bureaucracy.** Which steps added nothing: a file touched only because a list had to name the new thing, a check
   met by copying text, a generated or built file remade and committed by hand, a test edited only to add a row?
   Which check did catch a real fault (keep it)?
3. **Awkwardness.** What did you work around? An alias or a wrapper kept for old names, a header or a build flag
   added to get past a rule, a limit hit exactly, a numbering or an order that is not the one users see, a special
   case, a name that clashed or nearly did. What was hard that should have been easy?
4. **Duplication in what you wrote.** Did you copy a pattern that exists elsewhere (a fade, a ramp, a parser, a test's
   harness)? Should it be one helper ([`coding.md`](coding.md#helpers), Helpers)?
5. **Doc gaps.** What did you learn from the code or from an old commit's diff that a note, a README or a module's
   header should have told you? Is there a how-to for this kind of change, and was it right? What doc is now said
   twice, or wrong?
6. **Traps.** What went wrong, or nearly, that the next person will meet too? A test that misled, a tool that
   failed for a reason it did not say, an order of steps that mattered. A trap that cost an hour goes in
   [`agents.md`](agents.md#traps).
7. **The next one.** How many files did the feature touch, and how many only to list it? What would make the next
   feature of this kind a smaller change?

## The report

To the user, in the reply that reports the feature:

- One line a finding: what, where, what it costs the next person, the fix, and its size. Ranked by what the fix
  saves, the largest first.
- Group them: repetition, bureaucracy, awkwardness, doc gaps, traps.
- Only what you met. A guess about code you did not touch is not a finding.
- Say which fixes belong together, and in what order.
- None found is an answer too: say so in a line.

## Then

The user decides what is fixed. Each accepted fix is its own commit, after the feature's and apart from it, tested as any
other ([`agents.md`](agents.md#the-working-loop)); a fix that takes a list away also takes the doc that described it.
What is not fixed goes in [`open.md`](open.md), with its reason.
