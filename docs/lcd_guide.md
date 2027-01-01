# Check new hardware with a small display

Use this guide beside your instrument if you are running the interactive
wiring check on an LCD or OLED. Look up the words shown on its two lines.
For a larger monitor or a report you can read later, see
[Wiring checks](wiring.md#choose-a-wiring-check).

## Start

1. Turn the Pi off and open the card on a computer. In a plain text editor,
   add this line to the end of `minidexed.lua` and save it.

   ```lua
   debug.walkthrough = true
   ```
2. Put the card back, turn the Pi on and wait for the first prompt, such as
   `Menu knob`. The lower line tells you what to do.
3. Turn or press the requested control. If a device is missing or you want
   to check it later, skip it when offered. At the end choose what to keep.
   [Finishing and saving](#at-the-end)

You have two minutes to begin. Each part normally waits a minute, longer
while you use its controls. Switch off before you move any wires.

## The display shows nothing, or nonsense

- **No backlight on an LCD:** check the module's power and ground with
  the Pi switched off. OLED modules can stay dark until they are set up.
- **An LCD that is lit, but empty or with a row of blocks:** turn the small screw on the board behind it, slowly, until there
  are letters.
- **An I²C display is still blank:** check SDA on physical pin 3 and
  SCL on physical pin 5. Check the selected display type and address as
  well. [Display settings](configuring.md#displays)
- **An OLED with half the picture, or shifted:** go on without reading. Turn the menu knob five clicks to the right, then
  press it. Wait three seconds. Now it asks whether you can read it: turn the knob **one click to the right**, and press. It
  tries another way to drive the display, each time you do that.

**The Pi's green LED** helps too. On and off, half a second each: it waits for you. A quick flicker: that worked.

## What it asks you to do

The first line is the part, and how far you are: `2/9  Volume knob`.

### A knob

- `Turn right >>` Turn it clockwise, five clicks or so. No hurry.
- `Good! Go on >>` It counts. A few more clicks.
- `Left? Again >>` It counted to the left. Stop for a second, then turn it to the right once more. If it counts to the left again,
  its two wires are swapped, and it is turned round for you.
- `Found! Turn >>` It is on other pins than expected, and is used there. Go on.
- `Fixed! Turn >>` One wire is in another hole, or two are swapped. That is allowed for. Go on.
- `The other one!` You turned or pressed a knob that is not the one asked for. Stop for a second, then use the other.
- `The other one?` `Or go on >>` The same; but if this *is* the one you want here, go on turning it.
- `This one! >>` Agreed: this is the one. Go on turning it to the right.
- `Now press it` Push the knob in, and let go.
- `Press it again` The same, once more.

Nothing happens? See [its wires](#the-wires).

### A button

- `Press it` And let go.

### MIDI

- `Plug in a` `USB keyboard,` `and play it` Into any of the Pi's large USB sockets.
- `Play some notes` Under `USB MIDI`: on the USB keyboard. Under `MIDI IN`: on a keyboard joined to the round socket.
- `Damaged bytes` Something comes in at the round socket, but garbled: look at its circuit.
- `None? Wait` If this input is unused, wait about half a minute for the next test.

### When it is stuck, more lines come

After 15 seconds with nothing:

- `GPIO 5 6 13` Where this part's wires should be: for a knob CLK, DT and SW, in that order. [Which pins those are](#gpio-numbers-and-pins).
- A few words on what it found, such as `+ and GND are swapped` or `swap GPIO 6 and 13?`. Switch off, put it right, and start again.
- `Skip: hold knob` You do not have this part? Hold down the knob that works for two seconds. `Skip: hold btn` is the same with a
  button.

## What it asks you

For what the Pi cannot see by itself. The question is above, and the answers below: `>Yes  No  Skip`

`Turn, and press` **Turn the knob** to move the mark, and **press it** to answer. While you turn, the first line says what each one does.

- `Yes` It works.
- `No` It does not: it tries the next way, and asks again.
- `Skip` Leave it for now, and go on.

Without such a knob:

- `Turn, then wait` The knob's press does not work: turn to the answer, and leave it alone for four seconds (`Wait to take it`).
- `1x Yes 2x No` `Hold: Skip` With a button: press once, press twice quickly, or hold.
- `C, C, C: Yes` `D: No E: Skip` With a MIDI keyboard: the same key three times, any C, D or E.
- `Y=Yes N=No` `D=Skip` With a computer keyboard.
- `A=Yes B=No` With a game controller.
- `Look, and wait` Nothing works yet that could answer. Look, remember it, and it goes on by itself.

The questions:

- `HT16K33?` Answer Yes only for a [segment display](segments.md) with this chip at the address shown. Skip any other device.
- `Digits in turn?` All segments light, then 12, 1234 or 12345678. On a newly found board, No tries other sizes, types and brightness levels. Yes accepts the pattern.
- `Is this clear?` Can you read the display well, and is it the right way up?
- `Is this better?` It is now driven another way.
- `Is it lit?` `(flashes: No)` An LED: lit, and out for a moment each second, is **Yes**. Dark with short flashes, or just dark, is **No**.
- `Lit this way?` The LED again, the other way round. Dark both ways: turn the LED itself round, and look at its resistor.
- `Hear a scale?` A slow scale plays. Is the amplifier on, and turned up?
- `Hear it now?` A little louder, each time you say No: so have your amplifier turned low. Not heard at all? The volume goes back to what it was.
- `Use the DAC?` There is a DAC, but the settings do not use it. Yes: the sound goes there from the next start.

## The answer to each

- `Works!` Done. The next one comes.
- `Works, changed` It works, and the settings were made to fit your wiring.
- `Turns, no press` The knob turns, but its press was not seen: look at its SW wire.
- `Off for now` or `No sound yet` Left for later.
- `Not tried` or `Not there` Nothing came, and it went on.

## At the end

If every part works, the display asks `Keep all this?`.

| Answer | Message and result |
|---|---|
| `Keep` | `Keep, all done` saves the settings and returns to normal startup. |
| `Redo` | `All once more` starts the checks again. |
| `No` | `Keep nothing` leaves your settings as they were. The checks run again at the next startup. |

If a part still needs attention, `Not working:` lists it and the display
asks `Keep the rest?`.

| Answer | Result |
|---|---|
| `Keep` | `Keep, ask again` saves what works and checks the remaining parts at the next startup. |
| `Redo` | `All once more` starts the checks again now. |
| `End` | `Keep, all done` saves what works and boots normally next time. Use this if the other devices are intentionally absent. |

The last message tells you what to do next.

- `All done: play!` Try a sound with the controls you just checked.
- `Fix the others` Turn the Pi off and check the parts it named.
- `Asks next time` The walkthrough will run again at startup.
- `Could not save` Check that the SD card is writable. `WIRING-REPORT.txt` has the lines to copy into `minidexed.lua`.
- `Restarting...` Wait for the DAC settings to take effect.
- `Stopped:` `no one there` The walkthrough timed out. To begin again
  reboot with the walkthrough setting still enabled.

Read `WIRING-REPORT.txt` on the card for the detailed results.

## The wires

For the wiring that the release's card is set to. Pins are counted on the 40-pin header: **pin 1** is at the end where the SD card
is, in the row nearer the middle of the board, and pin 2 is beside it, at the edge.

| Part | Its wires |
|---|---|
| Menu knob | CLK pin 29, DT pin 31, SW pin 33 |
| Volume knob | CLK pin 32, DT pin 36, SW pin 37 |
| Both knobs | + pin 1 or 17 (3.3 V, **never 5 V**), GND to ground |
| LCD or OLED | SDA pin 3, SCL pin 5, VCC pin 1 or 17, GND to ground |
| DAC | BCK pin 12, LCK pin 35, DIN pin 40, VIN pin 2, GND to ground |
| MIDI IN | its circuit's output to pin 10 |
| An LED | its GPIO's pin, a 330 Ohm resistor, the LED's long leg; its short leg to ground |
| A button | its GPIO's pin, and ground |

Ground is pin 6, 9, 14, 20, 25, 30, 34 or 39: any of them. 5 V is pin 2 or 4.

An LCD may be too faint with 3.3 V. With 5 V its two data lines are at 5 V as well, which the Pi is not made for:
[Wiring](wiring.md#the-rules) says what to do.

## GPIO numbers and pins

The display and the settings count GPIOs. The header's pins have other numbers:

| GPIO | Pin | | GPIO | Pin | | GPIO | Pin |
|---|---|---|---|---|---|---|---|
| 2 | 3 | | 11 | 23 | | 20 | 38 |
| 3 | 5 | | 12 | 32 | | 21 | 40 |
| 4 | 7 | | 13 | 33 | | 22 | 15 |
| 5 | 29 | | 14 | 8 | | 23 | 16 |
| 6 | 31 | | 15 | 10 | | 24 | 18 |
| 7 | 26 | | 16 | 36 | | 25 | 22 |
| 8 | 24 | | 17 | 11 | | 26 | 37 |
| 9 | 21 | | 18 | 12 | | 27 | 13 |
| 10 | 19 | | 19 | 35 | | | |
