# A startup.lua of your own

`SD:/lua/startup.lua` runs once, before anything else starts: it can change the menus, the boot steps and what each pass of
the main loop does ([Three ways to run code](../../docs/using_lua.md#three-ways-to-run-code)). There is one such file on a card. Copy an example there
under that name, or add its lines to yours, and restart. One that fails is left out, and Problems says why.

| Example | What it does |
|---|---|
| [`classroom.lua`](classroom.lua) | A box that starts the same each time, for a class or a shared room: Overwrite, Use at start and SD Card are not in the menus; New is, so pupils can keep their work |
