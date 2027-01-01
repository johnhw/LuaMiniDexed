# The synth asked over MIDI

> **Read it** before you change how the synth is asked over MIDI for its parameters and values, or write a program that asks it (then also [`docs/using_lua.md`](../docs/using_lua.md), with [`tools/lua-sysex.py`](../tools/lua-sysex.py) as an example).
> **State:** built. The patch editor's live page is made of it ([`patch_editor.md`](patch_editor.md#the-live-page)).
> **In short:** SysEx with JSON in it: the description (with a hash, so that a copy can be kept), get, set and watch, one set of messages for every synth core. Names and plain values, never numbers for parameters. Every request may be sent twice, and all are answered.
> What is told is the saved value, not the modulated one.

- **The messages** are at the top of [`remote.lua`](../src/lua/remote.lua) (what is asked, in JSON) and [`upload.lua`](../src/lua/upload.lua) (the SysEx).
- **Tests:** `run-remote`, and `remote`, the same for every core, in [`run-core.sh`](../tests/run-core.sh).

## Why it is so

- **The Identity Request is how an editor finds the port.** Any MIDI device answers it. Our maker's number, 7D, is anyone's for non-commercial use, so what comes next is the proof.
- **The description has a hash,** which says whether the copy an editor has kept is still right. lua-1.6 answers that request with `bad_message`: so an old kernel is known, and the editor uses its own list.
- **Names and plain values, as JSON text,** as in the files. No numbers for parameters, not even for a session: a message of 40 bytes takes 13 ms on a 5-pin cable, and a knob turned
  fast has CCs. If that is found too slow, numbers tied to the description's hash can be added.
- **Each request has a number of its own,** which its answer repeats: SysEx has nothing to pair them by. The one who asks waits, and asks again: every request can be sent twice with no harm.
- **What is not known is answered** (no such path, no such choice, not from this port), never passed over in silence.
- **Two pages on one port do not disturb each other:** each says who it is (`page`), has its own watch, and hears only its own answers. They share the link's rate; more than four, and the one that asked longest ago ends.
- **A watch cannot flood or be left behind:** only the last value of each parameter, at a limited rate; it ends unless it is renewed, and at a reset. A change is not sent back to the one who
  set it, and our own answers that come back are ignored: two synths joined in a ring must not talk for ever.
- **The value is the one that is saved,** not where the matrix has moved it at this moment.
- **Notes come first:** the answers are made in the main loop, in pieces. The settings that allow scripts over MIDI (`lua.script_sysex`, `lua.script_sysex_network`) hold for these too, but that a browser's page (`web`) and Bluetooth may look and set parameters with no more than their own setting (`upload.LookDevices`); the Identity Request is always answered.

What building it showed:

| It showed | So |
|---|---|
| get, set and watch are one message with JSON in it, not three | `ASK`: `{ "get": [...] }`; the answer to each has the same form, and so has what a watch tells |
| a value alone does not say how it reads (`5` is "1.05", and is not when the operator is fixed) | the answers have the menus' own text where it is not the value: no format is written again in the editor. Another value of the same group may change it, so a group is looked at again when one of it moves |
| a range may hang on another value too (a wave's P1) | `ranges`, in the same answer |
| there is no one place that hears of every change (the menus, CCs, scripts, a performance, a bank's voice) | a watch looks at the values in turn, a few each 10 ms, and tells what is not as last told: nothing can be forgotten, and a flood is one value |
| a program that sets values is a hand at the controls | a set is a step of the menus' undo (`menu.put`); a CC is not |
| settings in `minidexed.lua`, and what is only moved (the wheel, `opN.gain`) | refused: a script can do that. Voices as whole tables too: a performance is sent for that |

**The editor keeps its own list** ([`schema.json`](../patch_editor/site/schema.json)): it plays the DX7's engine in the browser and works with no Pi. What asks the Pi is a page of its own, with no engine and no parameter of any core in it.

**MIDI-CI Property Exchange** (part of MIDI 2.0) does the same job in a standard way, with JSON inside SysEx. Few devices have it yet; if that changes, it can be put over the same list, get, set and watch.

## What it takes

On a Pi 4 with the DX7, 25 December 2026:

| | a 5-pin MIDI cable | QEMU's USB |
|---|---|---|
| a value set and answered | 49 ms | 16 ms |
| the description (22 KB), once | 10 s | 0.6 s |
| a TG's 282 values; then only what changes | 7 s | 1.4 s |

The description is made 2 ms a pass (at once it took 12), and a watch takes 0.1 ms of each 10. What notes wait meanwhile is in
[`performance.md`](performance.md#latency-boot-and-memory).
