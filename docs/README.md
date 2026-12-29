# The user's documentation

For people who play MiniDexed or write scripts for it. How it is built is in [`notes/`](../notes/README.md).

| File | What |
|---|---|
| [`features.md`](features.md) | what LuaMiniDexed can do, organised by how you use it |
| [`quickstart.md`](quickstart.md) | from nothing to a first sound; what is on the card; what to do when something is wrong |
| [`segments.md`](segments.md) | HT16K33 numeric and alphanumeric displays, settings and Lua examples |
| [`wiring.md`](wiring.md) | wiring faults: how MiniDexed finds them, the rules of wiring, the protection that is always on |
| [`lcd_guide.md`](lcd_guide.md) | the walkthrough with only a small display: what each of its words means, to have beside you |
| [`configuring.md`](configuring.md) | the reference: how to use the settings, performances, voices, effects, the screen, safety |
| [`settings.md`](settings.md) | every setting, its default and range (made from the code by [`tools/generate.lua`](../tools/generate.lua)) |
| [`using_lua.md`](using_lua.md) | scripts, explained with examples; the table of hook points |
| [`lua_api.md`](lua_api.md) | the functions scripts use most, at a glance |
| [`live_coding.md`](live_coding.md) | changing scripts while you play |
| [`playing_together.md`](playing_together.md) | drones, a tuning for each part, loops that drift, chance; and one box for several players |
| [`patch_editor.md`](patch_editor.md) | the patch editor; also its Help tab |
| [`editor_format.md`](editor_format.md) | the patch editor's JSON files |
| [`changes.md`](changes.md) | what changed, release by release |
| [`images/`](images/) | the pictures. [`gpio-pinmap.svg`](images/gpio-pinmap.svg) is made by [`tools/gpio-pinmap.py`](../tools/gpio-pinmap.py), the others ([`Mercury_LuaMiniDexed.png`](images/Mercury_LuaMiniDexed.png), [`dashboard.png`](images/dashboard.png), [`patch_editor.png`](images/patch_editor.png)) are used in the README and feature map |

## Before a change

- **They ship in each release,** all but this file, and are read there with no network. A change that a user sees is described here
  in the same commit, and gets its line in `changes.md`.
- **Plain English:** short sentences, British spelling, and no word the reader has not been given.
- **Some lists are checked against the code:** the actions and the settings that apply at once (`configuring.md`) and the hook points
  (`using_lua.md`), by the host tests `doclists` and `hooks`; every link by `doclinks`; the examples, and that every menu item is named, by `docsamples`.
- After a change to `patch_editor.md` run [`tools/md2html.py`](../tools/md2html.py), and commit the Help tab it makes. It knows only the Markdown that is
  used there now.
- Links lead to headings (`configuring.md#modulation`), so a heading renamed breaks them: `doclinks` says which.
