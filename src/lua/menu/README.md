# The menus' parts

[`menu.lua`](../menu.lua) is the engine: where one is, what the encoder does, undo. These are what it works on.
[`src/lua/README.md`](../README.md#the-interface) has a line for each.

- **[`layout.lua`](layout.lua) is data only:** the menus, their items and order, how a value steps and is written. To add an item for something that
  has a name in [`targets.lua`](../targets.lua), a row in `Menus` is all. A user may replace the file or change its tables, so its names are
  promises ([`docs/using_lua.md`](../../../docs/using_lua.md)).
- **The others are items that need code** ([`notes.lua`](notes.lua), [`text.lua`](text.lua), [`library.lua`](library.lua), [`learn.lua`](learn.lua), [`screen.lua`](screen.lua), [`take.lua`](take.lua), [`stick.lua`](stick.lua), [`unison.lua`](unison.lua)). Each adds
  its items to `E.items`, by the names that `layout.lua` uses: a table that says what the item shows and does (`menu.lua`, "What an item is").
- **Six are the engine itself in parts:** [`undo.lua`](undo.lua) (the steps back), [`find.lua`](find.lua) (Find), [`items.lua`](items.lua) (what scripts make),
  [`sounds.lua`](sounds.lua) (voices, banks, performances), [`box.lua`](box.lua) (devices, problems, the card) and [`values.lua`](values.lua) (what a view of a whole list shows).
- **A part has one function, `install (E)`** (`layout.lua` and `find.lua` are modules like any other). `E` is the engine as far as a part may use it, and what the parts give each other, by
  name. What is in it, and the order of the parts, is in one place of `menu.lua` ("The parts"); undo alone is there before the rest.
- **[`programs.lua`](programs.lua) has the program changes that come in over MIDI for the TGs:** a step to undo, and said on the display.
- **[`welcome.lua`](welcome.lua) is what shows as the power comes on,** over the menus: the welcome, the network's address, the boot's problems.

The synth core's own items come from the core ([`src/cores/README.md`](../../cores/README.md)). The menus on the HDMI screen are a second view of the
same engine ([`notes/hdmi.md`](../../../notes/hdmi.md#the-menus-on-the-screen)). Tests: `menu`, `ui`, and `menuwalk`, which goes through every item there is.
