# LuaMiniDexed user guide

| What you want to do | Where to start |
|---|---|
| Start playing, including with a TV and gamepad | [`quickstart.md`](quickstart.md) |
| Find out what the instrument can do | [`features.md`](features.md) |
| Fix silence, a stuck note, a missing device or a failed save | [`troubleshooting.md`](troubleshooting.md) |
| Save sounds, layer or split a keyboard, or prepare a gig or DAW project | [`performances.md`](performances.md) |
| Connect a new board, display, encoder, button or pedal | [`wiring.md`](wiring.md) |
| Follow the wiring walkthrough on a small LCD or OLED | [`lcd_guide.md`](lcd_guide.md) |
| Set up a numeric or alphanumeric LED display | [`segments.md`](segments.md) |
| Edit or audition sounds in a browser | [`patch_editor.md`](patch_editor.md) and [`editor_format.md`](editor_format.md) |
| Set up drones, alternate tunings, loops or several players | [`playing_together.md`](playing_together.md) |
| Look up a setting, menu item, or file | [`configuring.md`](configuring.md) and [`settings.md`](settings.md) |
| Run an included script or write your own | [Example scripts](../examples/scripts/README.md), [`using_lua.md`](using_lua.md) and [`lua_api.md`](lua_api.md) |
| Change a script while the instrument is playing | [`live_coding.md`](live_coding.md) |
| Update a card or move from the original MiniDexed | [Update an existing card](quickstart.md#updating-to-a-newer-release) or [convert an original MiniDexed card](quickstart.md#upgrading-from-an-older-minidexed) |
| Check what changed in a release | [`changes.md`](changes.md) |

The documentation in a release ZIP describes that release. The source tree
can be ahead of it. Use the [development notes](../notes/README.md) to build
or contribute to LuaMiniDexed.

## Before a change

- Use plain English and British spelling. Keep menu names and file paths as
  the instrument shows them. Add user-visible changes to [`changes.md`](changes.md).
- Run the host documentation checks. `doclinks` checks local links and
  headings, `doclists` checks reference lists, and `docsamples` checks Lua
  examples and menu coverage. `generated` checks the generated settings
  and hook tables. The user guides ship with releases.
- After editing the patch editor guide, run
  [the Help tab generator](../tools/md2html.py) and commit its output.

Images used in the guides:

- [`dashboard.png`](images/dashboard.png) and [`patch_editor.png`](images/patch_editor.png) in the feature map
- [`gpio-pinmap.svg`](images/gpio-pinmap.svg) in the wiring guide
- [`Mercury_LuaMiniDexed.png`](images/Mercury_LuaMiniDexed.png) in the main README
