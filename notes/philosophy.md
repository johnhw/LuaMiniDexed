# What this project values

> **Read it** once when you are new, and again when no rule covers your case: decide it from here.
> **State:** the values behind the rules. [`design.md`](design.md) says how it is built, [`coding.md`](coding.md) how the code is written, [`agents.md`](agents.md) how the work is done.
> **In short:** an instrument first: a fault may cost a feature, never the sound, a held note or the way back. C++ sounds, Lua decides. It belongs to its user, who may change anything and can always get back.
> One general thing rather than ten special ones, no ceremony, small and simple. What people saved never changes. Measure, and write down why.

## An instrument first, a computer second

Someone may be on stage with it. A fault may cost a feature, never the sound, a held note or the
way back. Ask of each change what a player hears if it fails.

## Expect failure, and plan the way back

Scripts have bugs, cables come loose, the power goes in the middle of a save, and settings are
wrong. None of these is exceptional, so each has an answer before it happens:

- **Contained.** Every hook, task and boot step runs guarded. What a script adds goes when it does.
- **Never half done.** A file is replaced whole, or not at all.
- **Recovery in steps, the smallest first:** drop the script, reset Lua, restart in safe mode.
- **The last resort depends on nothing above it.** Panic and reset are in C++, and work with Lua
  stuck.
- **Said aloud.** A failure tells the user what and why, in words, where they will see it.

## Each language has one job

C++ makes sound and drives hardware. Lua decides. Something is in C++ only if it needs speed,
interrupts or concurrency, *and* has nothing a user would want to change. What a CC does, what a
menu shows and what a file means are always Lua's.

The natives between the two are small and generic, and trust nothing: whatever Lua sends is
checked, since a bad pointer would stop the synth. How a TG makes its sound is a part of its own, a
synth core, which the rest reaches only through one interface.

## It belongs to its user

The Lua is there to be read and changed, with a text editor and the SD card, and no compiler.
Scripts can hook into nearly everything. A fixed parameter needs a good excuse.

## Data over code

Menus, boot steps, SysEx messages, settings and a core's parameters are tables, not if-chains. Each
fact is in one place, and the rest is made from it: a setting's row gives its default, its check,
its menu item and its documentation. Often a new feature should be a new row. If it needs changes in
five places, look at the design first.

## Solve the general problem, once

Better one general thing than a row of special cases. There is a modulation matrix, where any source
can move nearly any setting, and not an LFO for the filter, another for the pan and a third for the
next request. A special case answers one wish; the general answer also covers those nobody has
thought of yet, and is one thing to learn, test and mend. When asked for a feature, look first for
the general one it is a case of, and whether it is already there.

## No abstraction for its own sake, and no bureaucracy

General means that it does more for the user, not that it has more layers. Cut these fiercely:

- **Abstraction that nothing uses yet:** interfaces with one thing behind them, wrappers that only
  pass a call on, frameworks for a future that may not come. Generalise from real cases.
- **Ceremony:** anything to register, declare, configure or fill in before something simple works. A
  useful script is a few lines in one file.
- **Whatever slows trying things out.** Change a line, hear it, change it again: that loop is how
  this gets good, for the people who build it and those who play it. Guard it.
- **Whatever stands between users and what they want to do.** A check is there to keep the sound and
  the way back, or to say what is wrong; never to insist on the proper way.

The same goes for how the work is done: a rule, a test or a note that no longer pays for itself goes.

## Small and simple

Simple means few ideas, used everywhere: one name and one unit for each settable thing, one system
of ownership, one way to report an error, counting from 1. Prefer the plain solution, and what is
already there to another copy of it. Complexity is allowed where it earns its place, mostly in
recovery and in the loops over samples, and then its reason is written beside it.

## Promises are kept

A sound people have saved does not change. New behaviour is a new setting, off until asked for. What
a file holds that this version does not understand is kept, and written back.

## Evidence over belief

- Speed is measured, on the Pi. Estimates here have been out by a factor of two and more.
- A new test is seen to fail on the broken code.
- "Flaky" is a guess until shown.
- Exact is the default. A change to the sound, even in the last bit, is made on purpose, for a
  measured gain, and is written down.
- Reports say what was not tested. What only ears can judge is left to a person.

## Write down why

Decisions are recorded with their reasons, and so is what was looked at and left alone, so that
nobody argues it again without something new. A note says what is so now; git remembers the rest.
Plain English, for someone who was not there.

## The engineering records are public

What was learnt here cost days, and much of it is of use to anyone who writes sound, or bare metal, or for this Pi. So the
records are in the repository, for all to read, and nobody needs to invent the wheel again: neither we, nor
those who come after, nor those who take one idea and go elsewhere with it.

- **What was measured, and how:** the figure, the Pi, the settings, and the tool that gives it again ([`performance.md`](performance.md)).
- **What did not work, and why.** It is the part that is seldom written down, and saves the most.
- **What others' code and chips really do** where their documents are wrong or silent ([`upstream_patches.md`](upstream_patches.md)), and
  where an idea came from.
- **What is known to be wrong, or untried** ([`open.md`](open.md)). A record that shows only what went well is not one.

They are part of the work, and written with it: a measurement in nobody's notes will be made again.
What is private stays out: people's names, addresses, networks and keys.

## Where these pull against each other

- **Robust against simple.** Recovery is the largest source of complexity. It is worth it where a
  player would lose the sound or the way back, and seldom elsewhere.
- **General against simple.** The general answer wins if it is about as easy to use as the special
  one, and to read. If the simple case gets harder, it is the wrong abstraction.
- **Open against safe.** Scripts have full access, and can do harm. The answer is not to lock them
  out: **let users change anything, and make sure they can always get back.**
- **Fast against readable.** Speed wins in the audio loops and on the path of a note, and only where
  it was measured. Elsewhere, readable wins.
- **Configurable against small.** A setting nobody would change is clutter. What costs nothing when
  it is off is easier to accept.

These are defaults, not laws. Break one when the reason is better than the rule, and say why.
