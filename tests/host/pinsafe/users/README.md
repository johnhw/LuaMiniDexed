# Users who do as they are told

Each file is one user of the walkthrough, for the host test `pinsafe`: the settings and the wires they have, and what they do,
pass by pass. All that decides is the real code, on the made-up Pi of [`tests/simusers`](../../../simusers/), whose
[`walkthrough.lua`](../../../simusers/walkthrough.lua) says what a file gives and gets. For what random users pass by.

- [`shorted.lua`](shorted.lua): an LED on a shorted pin, another on the DAC's: neither is ever driven.
- [`redo.lua`](redo.lua): switches parts off, then "Redo" and does them properly: they are in use, and MIDI held as its input goes is let go.
- [`fault.lua`](fault.lua): a step's own end fails: the knobs and keys are given back all the same.
- [`leftout.lua`](leftout.lua): the first encoder has a DAC's pin: the second one's step listens to the second one, and no findings are
  made more than twice a second.
- [`lights.lua`](lights.lua): a script's two lights in turn on pins that nothing else uses: no knob.
- [`plain.lua`](plain.lua): `debug.pinsafe` alone, and a knob on other pins: the report says so, and the settings stay.
