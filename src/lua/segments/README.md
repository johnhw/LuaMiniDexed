# Auxiliary displays

[`segments.lua`](../segments.lua) owns the configured devices. [`board.lua`](board.lua)
checks the layout before pins are assigned. [`wiring.lua`](wiring.lua) assigns the
RAM words, colon and bar bits for both Lua and the host panel. Keep expected
I2C bytes in the tests independent of it. [`device.lua`](device.lua) sends the
image to the board. [`view.lua`](view.lua) reads menu and instrument state, with
numbers from [`format.lua`](format.lua). See [the guide](../../../docs/segments.md)
and [the host panel](../../../tests/hostkernel/README.md).
