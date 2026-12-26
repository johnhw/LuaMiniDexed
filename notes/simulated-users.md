# Simulated users

How to try something that people work with, a menu, a set-up, a question and its answers, on thousands of made-up people
before a real one meets it. It was done for the walkthrough of new hardware ([`docs/wiring.md`](../docs/wiring.md#let-it-try-each-part-with-you), December 2026), and found in an
afternoon what reading, unit tests and QEMU had not. The rig itself is not kept: it is quick to make, and fits one thing. This is how.

## What it is

- **The real code,** all of it that decides anything, with only the hardware's natives and the drawing replaced.
- **A world:** what is wired where, what is plugged in, what is broken. It keeps its own truth, which the code must find out.
- **A user,** who sees only what a person sees (the text on the screen), and acts on the world: turns, presses, plugs, waits.
- **A clock of its own,** so that ten minutes take a second. No threads, no sleeping.
- **A seed** for each trial, from which all else is drawn. Any failure can be played again, with the log on.

A few hundred trials at a time, on every core, then the failures grouped by their text with the numbers taken out.

## The people

| Who | What they do | What they show |
|---|---|---|
| careful | reads, does as told, answers truly. Their **hardware** may still be wrong in every known way | whether it works at all. They must *all* get there: one that does not is a fault, always |
| mild | the same, with a slip in ten: a wrong turn, a pause, an early answer | whether one slip costs anything |
| confused | a slip in three; turns the wrong knob, answers what they do not know | whether the words help, and wrong answers can be taken back |
| chaotic | mostly slips; pulls wires out and puts them elsewhere, shorts pins, unplugs things, in the middle of a step | whether what was true a moment ago is still believed |
| absent | nobody there from the start | that it ends, soon, and leaves all as it was |
| leaves | goes away half way | the same, from every state |
| cut off | pulls the power at a random moment, then starts again | that every file is whole, and says how far it came |
| hostile | everything at once, every few ms: contradictory answers, start and stop, nonsense commands | the invariants alone: no error, no hang, valid files, all given back |

Slips are drawn from a list, one function each. Add one whenever you think "nobody would do that".

**Let them learn.** One session is not the story: they read the report, put right what it names (mostly), and start again,
a little less confused. Up to six starts. Many "failures" of the first start are successes of the second.

## What to check

1. **Invariants, for everyone:** no error logged; it ends; the files parse and bring no new warning; what was taken (keys, controls, a
   LED) is given back; nothing is written without a yes.
2. **The goal, as a rate for each kind:** at the *next* start, does everything work that is wired? Not "did it say done". This number
   is the one to raise, and it finds what no invariant does: things that are correct, and useless.
3. **Honesty:** whatever does not work is named, with what to do. "Works" about something that does not is the worst result there is.
4. **The time** the longest of each kind took. A person waits.

Then sort the misses into *ours* and *theirs* (they said that they heard it; they moved the wire after it was tested). Count theirs, don't
hide them: a mistake that many make is ours after all.

## What it found here

- A function used before it was defined; the keyboard not given back; an error in every pass, for ever. An hour's run each, in code that
  had a thousand passing checks.
- **The asked thing done slowly was not seen.** "A click at a time" was the instruction, and the detector gave up after 0.3 s.
- **An innocent act was an answer.** Asked "do you hear it?", a player plays, and C meant yes. An answer has to be deliberate.
- **Silence where one word was due:** the *other* knob was turned, seen by the code, and nothing said.
- **One wire of three in the wrong hole,** the commonest mistake there is, was explained very well, over and over, and could simply be used.
- **An answer to the last question** counted for the next one, which had just come up.

Confused users who got a working system went from 58% to 97%, and careful ones from 96% to all of them. Most of that came from three of these.

## Traps

- **The simulator is wrong as often as the code.** Half of the first failures were its own: a user who could not read the screen, one who
  pressed without looking. Play a seed with its log before changing anything. Fix the user only if no person would do that.
- **A user who knows too much.** If they read the code's variables and not its words, a bad text passes. Give them the text, and only
  the ways to answer that the text has told them of.
- **A user who is too good at one thing:** exact timing, one pin at a time, never overshooting. Real hands turn too far, rest half way,
  and go on after they are told to stop.
- **The world must not be told by the code.** Compare with the world's own truth, never with what the code believes.
- **Rates move by chance.** 60 users of a kind give a rate to within some 6%. Use new seeds to judge a fix, and the old ones only to see the
  failure gone.
- **Fixing one seed.** Ask what the seed is an example of. The knob that lost its place was not fixed by its seed's case, but by the
  rule that no two wires may ever share a pin.
- **Don't edit the code while a run reads it.** And look at whether the run ran: a list of failures may be the last one's.
- **All green, soon?** Put a fault back, or make the users worse. If nothing fails, they are not trying.
- **It does not see or hear.** Whether the words are clear, the screen is legible and the tone is kind takes a person. It finds where to
  ask one.

## Elsewhere

Anything with a state and a person fits: the menus with one knob, MIDI learn, naming and saving, a file copied while it is read, a
performance changed while notes are held. For each: what is the world's truth, what does the person see, what is the goal *afterwards*? If
the third has no answer, start there. [`tests/fuzz.lua`](../tests/fuzz.lua) is the hostile user alone, inside the kernel: this is for the others.
What a run finds becomes a plain test in the usual place, with the seed's story in a line.
