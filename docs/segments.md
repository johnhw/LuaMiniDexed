# LED segment displays

Put a value beside a knob, give the tone generator a number of its own, or show the
parameter being edited. These displays work with or without a main display. Leave
`display.segments` unset to keep them off.

## Connect one

With the power off, connect ground, SDA to GPIO 2 (pin 3) and SCL to GPIO 3 (pin 5).
Follow the board's instructions for power. **The Pi's bus must use 3.3 V logic.**
On boards with a separate Vi2c or V_IO, connect that to 3.3 V. Use a suitable level
shifter if the board pulls the bus up to 5 V. See [Adafruit's wiring guide](https://learn.adafruit.com/raspberry-pi-physical-dashboard/hardware)
and [address jumpers](https://learn.adafruit.com/adafruit-led-backpack/changing-i2c-address).

For an Adafruit four-digit seven-segment HT16K33 backpack at its usual address,
put this line in `minidexed.lua` on the SD card.

```lua
display.segments = { {} }
```

Turn the menu knob to a parameter. Its short name shows for 600 ms, then the
value. Editing it shows the value straight away. External edits follow
`display.show_cc_edits` and `display.show_midi_edits`. A seven-segment letter
is an approximation. You can change abbreviations, for example in `lua/startup.lua`.

```lua
require("segments").Names["cutoff"] = "Cut"
```

The [walkthrough](wiring.md) offers a test for each candidate address.
**Only answer Yes if you know the device is an HT16K33.** The address cannot tell
the Pi what is there. Look for every segment, then digits in order from 1.
On a newly found board, try again to step through four digits, four alphanumeric,
two digits and two alphanumeric, first at brightness 5, then 12, then 1.
Confirm the right arrangement and keep it at the end. Skip or stop during the
test to restore the earlier list. Already configured displays get the pattern
with their own settings. Use the file to join a pair or change its job.

## Choose what to show

Each entry is one display. Give every physical board a different address, including
any LCD or DAC on the bus. The eight-character example uses two Quad Alphanumeric
backpacks at 0x70 and 0x71. The two-digit display at 0x72 always shows TG 1's
volume in hex. The last display shows the performance number.

```lua
display.segments = {
  { kind = "alpha", digits = 8 },
  { digits = 2, address = 0x72, target = "tg1.volume", format = "hex" },
  { address = 0x73, mode = "performance", brightness = 3 }
}
```

| Setting | Choices |
|---|---|
| `type` | `"ht16k33"` (default) |
| `address` | 0x70 by default, up to 0x77 where the board allows |
| `kind` | `"seven"` (default) or `"alpha"` for 14 segments |
| `digits` | 2 (first two positions), 4 (default) or 8 (two fours) |
| `second` | Address of the right half of an eight, by default the first plus one |
| `map` | For a single chip, a list of RAM words numbered 0–7, one per digit from left to right. For example `{ 3, 4 }` uses the right half of a numeric four. This overrides the standard layout and disables the colon. |
| `brightness` | 0 (faintest) to 15, default 5 |
| `idle_ms`, `dim` | If set, dim after this long without a change to the text. The dim level defaults to 0. |
| `name_ms` | How long a four shows the label, 0–60000 ms |
| `target` | A fixed [control target](configuring.md) such as `"master_volume"` or `"tg3.cutoff"`. Include the TG for a TG parameter. |
| `mode` | See below |
| `format` | `"decimal"`, `"hex"` or `"normalised"` |
| `zeros`, `align` | Numbers align right. Leading zeros default on for two digits only. `align = "left"` pads on the right with spaces instead. |

| Mode | What shows |
|---|---|
| `auto` (default), `parameter` | Two digits show the value, four show name then value, eight show both when they fit |
| `name`, `value` | Only that part, useful on two displays beside each other |
| `performance`, `voice`, `tg`, `tempo` | Performance number, selected TG's voice number, selected TG number or beats per minute |
| `status` | Two digits or a word. Ready 01, loading 02, busy 03, recording 04, recent problem E1 for five seconds. Available once Lua runs. |
| `custom` | Blank until a script uses it |

Decimal shows the menu number, rounded to fit. On two digits, a parameter
whose range extends below −9 or above 99 uses 00–99 for the whole range.
Thus 64 out of 127 shows 50. Hex shows the actual integer (40 in that case).
Normalised maps any known parameter range to the full decimal width.
A point takes no extra place. Dashes mean no value, overflow or a fraction
in hex mode. A number without a parameter range, such as a performance
number, is never rescaled.

## From a script

```lua
local segments = require "segments"
segments.message("PLAY", 1000)       -- all automatic displays, for a second
segments.status(7, 1000)             -- 07
local d, why = segments.take(1)       -- the first entry in display.segments
if d then
  d:text("12.34")
  d:colon(true)
  require("sched").after(2000, function() segments.release(1) end)
end
```

A borrowed display updates automatically. The owning script releases it explicitly
or by unloading. The walkthrough test temporarily takes priority. A timed message
can also take a display number as its third argument. A message replaces the
previous one. Nothing waits for a message to finish.

For a board outside the list, draw the whole image, then send it.

```lua
local d, why = require("segments").open { address = 0x74 }
if d then
  d:number(42)
  d:point(2, true)
  d:brightness(4)
  local ok, error_text = d:flush()
  if not ok then print(error_text) end
end
```

`clear()`, `text(s)`, `number(n)` and `hex(n)` replace the image. `digit(i, c)`,
`raw(i, mask)` and `point(i, on)` change one digit, counted from 1 on the left.
`colon(on, board)` takes a board number from 1 (default 1) on a numeric four or pair.
`restart()` forces the next flush to initialise the board again.
The drawing methods return the display or `nil, why`. A failed flush returns
`nil, why` and the next one retries. Configured displays retry automatically
after two seconds. A periodic redraw also recovers a board that lost power while idle.

## Try it without hardware

Run this from the repository on Linux.

```sh
HOST_I2C="lcd:27 seven:70 alpha:71" tests/hostkernel/sim.sh
```

On the simulator console enter the following line.

```text
lua print(require("config").set("display.segments", {{mode="tg"},{kind="alpha",address=0x71,mode="name"}}))
```

The terminal draws the segments from the bytes sent on the bus. The simulator
has four positions per board. For a pair add another address to `HOST_I2C`.
