# Examples

| Folder | What |
|---|---|
| [`scripts/`](scripts/README.md) | user scripts, each complete and useful as it is: to run, and to copy from |
| [`pictures/`](pictures/README.md) | ANSI art for the HDMI screen, and the Lua files made from it |

Both ship in a release, and are on its card too: the scripts in `SD:/lua/library/`, where they wait to be loaded by name, the pictures
in `SD:/pictures/`. **To use a script,** copy it from `lua/library/` on the card to `lua/scripts/` (make the folder), and it is loaded at
every start; or let a performance load it, by naming it ([Scripts a performance needs](../docs/using_lua.md#scripts-a-performance-needs)). [`hdmilayout.lua`](scripts/hdmilayout.lua) is more than an example: it draws the dashboard a new card shows.

The scripts are read by people who learn from them, so they are written with more care than most code
([`notes/coding.md`](../notes/coding.md#examples-examplesscripts), Examples). The in-kernel test `examples` loads every one, and the host test `ansi` makes the pictures again.
