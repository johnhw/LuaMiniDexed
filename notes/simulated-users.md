# Simulated users

> **Read it** before you try a menu, a set-up or a dialogue on made-up people, or change the walkthrough of new hardware ([`docs/wiring.md`](../docs/wiring.md#let-it-try-each-part-with-you)), for which it was done.
> **State:** a method, and a rig that is kept: [`tests/simusers/`](../tests/simusers/).
> **In short:** the real code, a made-up world with its own truth, a user who sees only what a person sees, a clock of its own and a seed. Begin with the careful user in a right world. Judge by whether everything works *at the next start*, not by what the screen said.
> Half of the first failures are the simulator's. It does not see or hear: a person still must.

It found in a day what reading, unit tests and QEMU had not. The rig: `tests/simusers/run.sh 40` plays 40 users in
half a minute, `-k lcd` those of one kind, `-v SEED` one of them again with its log. The full tranche plays 200 before a release. It is
a start for another rig, too: its world, clock, hands and sums can be taken as they are. It replaces natives and modules by
hand, so a new native that the code calls has to be added there (`no native md_...`).

## What it is

- **The real code,** all of it that decides anything, with only the hardware's natives and the drawing replaced.
- **A world:** what is wired where, what is plugged in, what is broken. It keeps its own truth, which the code must find out.
- **A user,** who sees only what a person sees (the text on the screen), and acts on the world: turns, presses, plugs, waits.
- **A clock of its own,** so that ten minutes take a few seconds. No threads, no sleeping.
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

**What the hands did, not what they meant, is what was answered.** Nine "faults" in 800 users were an answer that the harness did not count: three Cs struck by chance are a yes, and a pin shorted is a switch held.

Then sort the misses into *ours* and *theirs* (they said that they heard it; they moved the wire after it was tested). Count theirs, don't
hide them: a mistake that many make is ours after all.

## Making it, in order

1. **The careful user in a right world.** Until that one gets through every time, nothing else means anything.
2. **The careful user in every wrong world.** All the ways the hardware, the files or the network can be wrong, one at a time, then two at once.
   Two at once is where the rules meet: a knob on another's pins *and* with a wire loose.
3. **Absent, leaves, cut off.** Cheap, and they find what never ends and what is left half done.
4. **Slips,** few, then many. Then several starts, with repairs.
5. **Hostile** last: it finds real faults, but in odd places, and hides the ordinary ones while there are any.

After each fix: the seeds that failed, then as many *new* ones. When a kind is at 100%, make its world harder, not the kind easier.

## What it found here

Some 5,000 users, in a day's work:

- **Plain faults,** in code that had a thousand passing checks: a function used before it was defined, the keyboard not given back, an error in
  every pass for ever, a list that lost a knob when two of its pins were the same.
- **The asked thing done slowly was not seen.** "A click at a time" was the instruction, and the detector gave up after 0.3 s.
- **An innocent act was an answer.** Asked "do you hear it?", a player plays, and a C meant yes. An answer has to be deliberate.
- **One wire of three in the wrong hole,** the commonest mistake there is, was explained very well, over and over. It could simply be used.
- **Silence where a word was due:** the *other* knob was turned, the code saw it, and nothing was said.
- **One long movement was two tries.** Eight clicks to the left were "that counted left" and then "yes, really left". A second try starts
  once the hand has been still.
- **An answer to the last question** counted for the next, which had just come up.
- **The second time in one session** was not as the first: what had been switched off stayed off.

All but the first are about people, and none was in a test beforehand: whoever writes the test knows what is meant.

Everything worked at the next start for 11 of 19 confused users in the first batch, and for 72 of 78 in the last, in a harder world; for 53 of 55 careful ones, and then 161 of 166.
Of the 20 that were left, 16 had a locked card, had moved a wire after it was tested, or said yes to what did not work.

## Traps

- **The simulator is wrong as often as the code.** Half of the first failures were its own: a user who could not read the screen, one who
  pressed without looking. Play a seed with its log before changing anything. Fix the user only if no person would do that.
- **A user who knows too much.** If they read the code's variables and not its words, a bad text passes. Give them the text, and only
  the ways to answer that the text has told them of.
- **A user who is too good at one thing:** exact timing, one pin at a time, never overshooting. Real hands turn too far, rest half way,
  and go on after they are told to stop.
- **A world that cannot be.** Two wires in one hole, a knob that rests between its clicks. Before looking for the cause, check that the state could exist.
- **The world must not be told by the code.** Compare with the world's own truth, never with what the code believes.
- **Rates move by chance.** 60 users of a kind give a rate of 90% to within some 8% either way. Use new seeds to judge a fix, and the old ones only to see the
  failure gone.
- **Figures that don't compare.** The first batch here did not yet tell the users' own doing apart, and the later world was harder. Say so beside the
  numbers, or keep the old rules for one more run.
- **Fixing one seed.** Ask what the seed is an example of. The knob that lost its place was not fixed by its seed's case, but by the
  rule that no two wires may ever share a pin.
- **Don't edit the code while a run reads it:** run on a copy. And see that the run ran at all: a list of failures may be the last one's.
- **All green, soon?** Put a fault back, or make the users worse. If nothing fails, they are not trying.
- **A display that the simulator replaced** was not seen to be covered: the welcome lay over the whole walkthrough on a real one, and the
  user of the rig read the words behind it. Whatever stands between the code and the eye belongs in the world, or in a test of its own.
- **Two runs at once in one folder** share their files, and report faults that are not there. (`run.sh` gives each its own, and a copy of the code.)
- **It does not see or hear.** Whether the words are clear, the screen is legible and the tone is kind takes a person. It finds where to
  ask one.

## Tips

- **Wrap, don't copy:** replace a module before it is loaded (`package.preload`), and take the real one's object by wrapping its `new`. The code under
  test stays the file that ships.
- **Load it all anew for each start,** or one trial leaks into the next. Keep the world outside.
- **Give the hands a queue** of things to do at given times, so that a slip can overlap with what is going on: that is where the faults are.
- **Log what the user did** beside what the code said. A trace that shows both is read in a minute.
- **Group failures with the numbers taken out** (`sort | uniq -c`), and look at one of each kind, the calmest user first.
- **Ask of each message: what will they do next?** Then have the user do that, and also the second most likely thing.
- **An adversary on purpose** is another matter from a hostile user at random. Ask what someone would *want* (to be let in, to lose another's work), and write
  that one by hand. For files, packets and MIDI, that is a fuzzer's or a bug hunt's work ([`bug-hunt.md`](bug-hunt.md)).

## Elsewhere

Anything with a state and a person fits: the menus with one knob, MIDI learn, naming and saving, a file copied while it is read, a
performance changed while notes are held. For each: what is the world's truth, what does the person see, what is the goal *afterwards*? If
the third has no answer, start there. [`tests/fuzz.lua`](../tests/fuzz.lua) is the hostile user alone, inside the kernel: this is for the others.
What a run finds becomes a plain test in the usual place, with the seed's story in a line.
