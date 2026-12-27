# pinsafe's parts

[`pinsafe.lua`](../pinsafe.lua) finds what is wrong with a new Pi and says what to do: it asks the hardware, runs these, and shows
what they say. [`src/lua/README.md`](../README.md#hardware-and-network) has a line for each. Why it is so: [`notes/design.md`](../../../notes/design.md#bad-wiring).
For its users: [`docs/wiring.md`](../../../docs/wiring.md).

- **The pins:** [`header.lua`](header.lua) (which GPIO is where), [`survey.lua`](survey.lua) (what is on each) and [`early.lua`](early.lua) (that look, at power on, which `config.load` runs), [`watch.lua`](watch.lua) (what
  moves since), [`advice.lua`](advice.lua) (what that means for the wiring in the settings).
- **The rest:** [`wifi.lua`](wifi.lua) (the network), [`pi.lua`](pi.lua) (the board, the power, the monitor).
- **Said:** [`report.lua`](report.lua) (as text), [`page.lua`](page.lua) (on the HDMI screen), [`blink.lua`](blink.lua) (by the Pi's green LED).
- **The walkthrough,** after all that: [`steps.lua`](steps.lua) (what is tried, and what is adapted), [`walk.lua`](walk.lua) (one after another), [`answers.lua`](answers.lua)
  (yes, again, off), [`small.lua`](small.lua) (what a small display says), and [`guide.lua`](guide.lua), which joins them to the Pi.

All but `page.lua` and `guide.lua` are data in and data out, with no natives, so that the host test
([`tests/host/pinsafe`](../../../tests/host/pinsafe/)) runs them on made-up circuits, files and states. Keep it so.

**Words for the small display** (`Briefs` in `steps.lua`) have at most 15 letters a line, and stand in
[`docs/lcd_guide.md`](../../../docs/lcd_guide.md) with what they mean: the host test fails on one that does not.

**To add a fault:** make its circuit in the test first, see what the survey gives, then add the words to `advice.lua` (or
`wifi.lua`, `pi.lua`). A finding is one table; its header there says what is in it. Say "bad" only for what cannot
work; what may be all right is "check". Give the steps in the order they should be tried, and each pin both ways: `header.name`.
