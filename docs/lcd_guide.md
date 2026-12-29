# New hardware, with only a small display

Have this beside you, on a phone or on paper, while MiniDexed tries your new build with you. The display has room for a few
words only: find them here for the rest. You need no monitor, keyboard or network.

On a phone: `github.com/johnhw/LuaMiniDexed`, then `docs`, `lcd_guide.md`.

## Start

1. On a computer, open `minidexed.lua` on the SD card in a plain editor (Notepad will do). Add this as the last line, and save:

   ```lua
   debug.walkthrough = true
   ```
2. Put the card in the Pi, and switch it on. After ten seconds or so the display says `Menu knob`.
3. Do what the second line says. That is all.

You have two minutes to begin, then a minute for each part, and longer while you do something. **Switch off before you touch
a wire.** You can switch off at any time: nothing breaks, and it begins again at the next start.

## The display shows nothing, or nonsense

- **Not lit:** it has no power. Switch off, and look at its VCC and GND wires.
- **An LCD that is lit, but empty or with a row of blocks:** turn the small screw on the board behind it, slowly, until there
  are letters.
- **Still nothing:** its SDA goes to pin 3, its SCL to pin 5. If they are swapped, swap them.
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
- `None? Wait` You have no such thing? It goes on by itself in half a minute.

### When it is stuck, more lines come

After 15 seconds with nothing:

- `GPIO 5 6 13` Where this part's wires should be: for a knob CLK, DT and SW, in that order. [Which pins those are](#gpio-numbers-and-pins).
- A few words on what it found, such as `+ and GND are swapped` or `swap GPIO 6 and 13?`. Switch off, put it right, and start again.
- `Skip: hold knob` You do not have this part? Hold down the knob that works for two seconds. `Skip: hold btn` is the same with a
  button.

## What it asks you

For what the Pi cannot see by itself. The question is above, and the answers below: `>Yes  No  Skip`

**Turn the knob** to move the mark, and **press it** to answer. While you turn, the first line says what each one does.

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

If all works:

- `Keep all this?`
  - `Keep` It is saved on the card, and from now on it starts normally: `Keep, all done`.
  - `Redo` All of it once more: `All once more`.
  - `No` Nothing is saved, and it asks again at the next start: `Keep nothing`.

If not, `Not working:` names the parts that do not work yet, one after another, and then:

- `Keep the rest?`
  - `Keep` What works is saved, and it runs again at the next start, for the others: `Keep, ask again`.
  - `Redo` All of it once more, now.
  - `End` What works is saved, and it starts normally from now on: `Keep, all done`. Choose this if you do not have the others at all.

Then it says how it ended:

- `All done: play!` That is it.
- `Fix the others` Switch off, look at the wires of what was named, and switch on again.
- `Asks next time` Nothing was saved.
- `Could not save` The SD card could not be written.
- `Restarting...` For the DAC. Wait.
- `Stopped:` `no one there` Nothing came from you for a long time. The Pi plays as it is. Switch off and on to begin again.

Put the card in your computer if you want to know more: `WIRING-REPORT.txt` has the whole story.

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
