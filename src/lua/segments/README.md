# Auxiliary displays

[`segments.lua`](../segments.lua) owns the configured devices. [`board.lua`](board.lua)
checks the layout before pins are assigned. [`device.lua`](device.lua) sends the
image to the board. [`view.lua`](view.lua) reads menu and instrument state, with
numbers from [`format.lua`](format.lua). See [the guide](../../../docs/segments.md)
and [the host panel](../../../tests/hostkernel/README.md).
