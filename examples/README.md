# Examples

| Folder | What |
|---|---|
| [`scripts/`](scripts/README.md) | scripts that add an arpeggiator, a looper, a set list and more: to turn on in the menus, and to copy from |
| [`startup/`](startup/README.md) | a `startup.lua`, which runs before anything else: a box for a class, with what would change how it starts out of the menus |
| [`pictures/`](pictures/README.md) | ANSI art for the HDMI screen, and the Lua files made from it |
| [`performances/`](performances/README.md) | the showcase: eight performances, each of which shows one thing |

The release card already has the scripts in `lua/library/`,
the pictures in `pictures/` and the showcase in `performance/126_Showcase/`. To use a script, open
**Performance → Scripts** and set it to **On**, for the sound that plays (save the performance to keep it there),
or to **Always**, for every sound. [The scripts, and what each does](scripts/README.md#the-scripts)

[`hdmilayout.lua`](scripts/hdmilayout.lua) is the release's default HDMI
dashboard. To make a dashboard of your own, copy it in `lua/library/` under a new name
that begins with `hdmi`, and choose it under **Screen → Dashboard**.
[HDMI layouts](../docs/configuring.md#hdmi-screen)
