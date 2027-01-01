# Examples

| Folder | What |
|---|---|
| [`scripts/`](scripts/README.md) | user scripts, each complete and useful as it is: to run, and to copy from |
| [`startup/`](startup/README.md) | a `startup.lua`, which runs before anything else: a box for a class, with what would change how it starts out of the menus |
| [`pictures/`](pictures/README.md) | ANSI art for the HDMI screen, and the Lua files made from it |
| [`performances/`](performances/README.md) | the showcase: eight performances, each of which shows one thing |

The release card already has the scripts in `lua/library/`,
the pictures in `pictures/` and the showcase in `performance/126_Showcase/`. To attach an example to a sound, open
**Performance → Scripts**, turn on the script and save the performance.
To load your own copy every time the Pi starts, put it in `lua/scripts/`.

[`hdmilayout.lua`](scripts/hdmilayout.lua) is the release's default HDMI
dashboard. To make a dashboard of your own, copy it under a new name
and select that name with `screen.dashboard`.
[HDMI layouts](../docs/configuring.md#hdmi-screen)
