# Made-up users

Thousands of people who are not there try the walkthrough of new hardware ([`docs/wiring.md`](../../docs/wiring.md#let-it-try-each-part-with-you)) on Pis that are
not there either, wired in every wrong way. A help while it is worked on, and one of the checks before a release
([`notes/releasing.md`](../../notes/releasing.md)): no suite runs all of them. The host test `pinsafe` runs a few users who do as a file says
([`tests/host/pinsafe/users`](../host/pinsafe/users/)), so it stays in step with the code.

```
tests/simusers/run.sh 40              # 40 users of every kind, half a minute
tests/simusers/run.sh -k lcd 40       # with a small display and nothing else to read
tests/simusers/run.sh -v 17           # user 17 again, with the log
```

- [`run.sh`](run.sh) shares them out over the computer's cores, on a copy of the code; [`sum.py`](sum.py) adds up what came of them.
- [`walkthrough.lua`](walkthrough.lua) is the rest: the hardware and its faults, the natives and modules that are replaced, the user, the checks.
  Its header says what is where.

"no native md_..." means that the code calls something new: add it beside the others. How such a thing is made, what it found and what
misleads: [`notes/simulated-users.md`](../../notes/simulated-users.md).
