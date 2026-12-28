# The menus as a graph

Walks the menus on this computer, every way the knob allows, and says from the graph of what it met what a user is likely to
find hard: whether one can get everywhere and back, how far it is, what a mistake costs, whether a control does the same
everywhere, what cannot be taken back. Then the dodgy places, worst first.

```
tools/uigraph/uigraph.sh                    # a Pi with 8 TGs: half a minute
tools/uigraph/uigraph.sh -t 1 -a            # with one, and all of each list
tools/uigraph/uigraph.sh -c wrap.lua        # with a change of the menus, before it is made
```

A change is a file of Lua, run as `SD:/lua/startup.lua` would be: compare its report with the one without. Every list goes round:

```lua
for _, menu in pairs(require("menu.layout").Menus) do
  if type(menu) == "table" then menu.wrap = true end
end
```

| File | What |
|---|---|
| [`uigraph.sh`](uigraph.sh) | the command. Its header has the options |
| [`walk.lua`](walk.lua) | the menus walked: the real Lua over the host test `menus`' stand-in for a Pi ([`world.lua`](../../tests/host/menus/world.lua)), and what each action changes. **Its header says what a state and an arc are** |
| [`graph.lua`](graph.lua) | the measures, of any graph |
| [`uigraph.lua`](uigraph.lua) | the report |

What the measures mean, where they come from, what they found and what they leave out: [`notes/ui-graph.md`](../../notes/ui-graph.md).
The host test is `uigraph`.
