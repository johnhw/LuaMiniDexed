# Wiring and hardware setup

Use this guide when adding a display, knob, pedal or other hardware
to your Pi. Start with the board preset and pinout that match your build.
Then choose an interactive check or a report you can read on a computer.
If a working instrument has developed a fault, start with
[Troubleshooting](troubleshooting.md#a-display-or-control-does-not-work).

[Pinout](#pinout) · [Knobs, buttons and pedals](#knobs-buttons-and-pedals) ·
[Other connections](#displays-leds-and-midi-sockets) ·
[Wiring checks](#choose-a-wiring-check) · [GPIO rules](#the-rules)

## Pinout

Switch the Pi off before connecting or moving wires.

The diagram shows the 40-pin header for the release's `luaminidexed` board preset. It lays out
an I²S DAC, serial MIDI, two rotary encoders and the connections for an I²C or SPI display.
All of these GPIO devices are optional. If you use a different board or display, check the
pin assignments before using a pin marked free. [Board presets](configuring.md#board-presets)

![Raspberry Pi 40-pin header. Labels show both physical pin numbers and GPIO numbers for the two encoders, the DAC, MIDI, I²C, SPI and spare connections.](images/gpio-pinmap.svg)

The release card selects `board = "luaminidexed"` in `minidexed.lua`. This preset chooses
an I²S DAC and a 16×2 I²C LCD at address `0x27`. On a card without the preset, the default
menu encoder uses GPIO 10, 9 and 11. Those pins overlap SPI, so use another encoder pin
assignment with an SPI display. [Preset file](../hwconfig/luaminidexed.lua)

Use **GPIO numbers in the settings** and **physical pin numbers to
find the contacts on the header**. For example, GPIO 5 is physical pin 29.
Find pin 1 before counting along the header. If you are using a different
preset, use the diagram for your own board's assignments.

## Knobs, buttons and pedals

For a KY-040-style rotary encoder with a push switch, connect its `CLK`, `DT` and `SW`
signals as shown below. Connect the module's `+` to 3.3 V and `GND` to ground.
Use the labels printed on your module to identify the terminals.

| Encoder signal | Menu knob | Volume knob |
|---|---|---|
| `CLK` (clock) | GPIO 5, pin 29 | GPIO 12, pin 32 |
| `DT` (data) | GPIO 6, pin 31 | GPIO 16, pin 36 |
| `SW` (push switch) | GPIO 13, pin 33 | GPIO 26, pin 37 |
| `+` (3.3 V) | Pin 1 or 17 | Pin 1 or 17 |
| `GND` | Any ground pin, such as pin 30 | Any ground pin, such as pin 34 |

- **Push button or passive footswitch.** Use a normally open switch between an unused GPIO
  input and ground. The input is pulled up and goes low when you press the switch.
  Set the GPIO in `controls.buttons` and assign an action. Use a click to step through
  performances, or press and release actions for sustain. [Controls](configuring.md#controls)
- **Sustain or expression pedal on a MIDI keyboard or controller.** Plug the pedal into its
  matching controller input and let the controller send MIDI. Check the MIDI channel and
  the control change it sends. The default map uses CC 64 for sustain and CC 11 for
  expression. The Pi has no analogue input, so an analogue expression pedal needs a controller
  that reads it, or an I²C converter and a script such as [`sensor.lua`](../examples/scripts/sensor.lua).
  [MIDI mapping](configuring.md#midi)
- **Foot controller sending MIDI buttons.** For a button action, configure the controller
  to send a press and a release. LuaMiniDexed treats a value of 64 or higher as down and a
  lower value as up. [MIDI button actions](configuring.md#controls)

For example, this assigns a push button on GPIO 27 (physical pin 13) to panic. Use that
pin only if it is free in your setup. If you already have entries in `controls.buttons`,
add the button to that list.

```lua
controls.buttons = { { pin = 27, click = "panic" } }
```

Other useful actions for a button or pedal are `tap` (tap tempo), `perf_up` and `perf_down` (the next
performance, or the one before), `record_toggle` and `tg_mute:2` (TG 2 silent, or heard again).
[All the actions](configuring.md#controls)

## Displays, LEDs and MIDI sockets

- **An I²S DAC** uses GPIO 18 (pin 12) for BCK, GPIO 19 (pin 35) for LCK and GPIO 21 (pin 40) for
  DIN. Connect its power and ground as the board's maker says. These pins are fixed.
- **I²C displays** use SDA on GPIO 2 (pin 3) and SCL on GPIO 3 (pin 5). Give each device on
  the bus a distinct address. Set the display type and address to match your hardware.
  [LCD and OLED settings](configuring.md#displays) · [HT16K33 segment displays](segments.md)
- **SPI displays** use the SPI signals in the diagram. The ST7789 also needs its D/C pin
  set to match the wiring. A parallel HD44780 uses a different set of GPIOs. Check the
  display setting before reusing pins for controls. [Display wiring and settings](configuring.md#displays)
- **Activity LEDs** can use spare output pins. With the preset wiring above and those pins
  free, GPIO 23 (pin 16) and GPIO 24 (pin 18) are examples for `fault_led.pin` and
  `midi_led.pin`. Use a series resistor with each LED. [LED settings](settings.md#midi_led)
- **DIN MIDI sockets** need a MIDI interface circuit between the socket and the Pi's UART.
  On the Pi's side, MIDI OUT is TXD, GPIO 14 (pin 8), and MIDI IN is RXD, GPIO 15 (pin 10). See the circuit
  examples before wiring a socket. [MiniDexed hardware wiki](https://github.com/probonopd/MiniDexed/wiki/Hardware)

## Choose a wiring check

| What you want to do | Which check to use |
|---|---|
| Try a new build and confirm each control, display and output | Enable `debug.walkthrough = true`. The interactive guide asks you to try each part and lets you keep the detected changes. [Interactive walkthrough](#let-it-try-each-part-with-you) |
| Find out why a part has stopped working, or diagnose a build with no console or screen | Enable `debug.pinsafe = true`. The Pi surveys the wiring without asking for answers. Read `WIRING-REPORT.txt` on the SD card for pin numbers and suggested fixes. [Report-only mode](#let-it-only-look) |
| Use the instrument normally | The pin guard runs by default and reports problems such as shorted outputs, chattering buttons and a stuck I²C bus. [Pin protection](#the-protection-that-is-always-on) |

## Let it try each part with you

Use a monitor, a small display, or a serial or telnet console for the prompts.
The guide first surveys the wiring, then waits for you to operate controls or
answer questions. If you have no way to read the prompts, use the report-only check.

If the front panel is all you have, put the
[small display guide](lcd_guide.md) beside you. It gives the full instructions
for messages such as `Turn right >>`.

1. With the Pi off, open `minidexed.lua` on the SD card in a plain text editor.
   Add this at the end and save the file.

   ```lua
   debug.walkthrough = true
   ```
2. Put the card back and start the Pi. Wait for the first prompt. The
   walkthrough shows the expected GPIO numbers and header pins for each
   part.
3. Try each part when asked.

   | Part | What to do |
   |---|---|
   | Knob or button | Turn the knob clockwise and press it when asked. For a separate button, press and release it. |
   | MIDI | Play a few notes over USB or the DIN input, whichever it asks for. |
   | LED or small display | Check that the light comes on or the test text is readable. |
   | HT16K33 display | Check that all segments light and the digits appear in order. Confirm an address only if you know the device uses an HT16K33. [Segment display test](segments.md#connect-one) |
   | Audio output | Listen for the test scale. |

What it can see by itself is ticked off at once. For the rest there are three answers:

| | On a PC keyboard or console | A MIDI keyboard | A button |
|---|---|---|---|
| **Yes, it works** | `Y` | any C, three times | press once |
| **No, try again** | `N` | any D, three times | press twice |
| **No, switch it off for now,** and go on | `D` | any E, three times | hold |

A knob that works answers too: turn it to choose, press it. On a game controller, A is yes and B is no. If nothing comes from a part for 15 seconds, holding a knob
that works for two seconds passes over it: you may not have it. A MIDI keyboard, a button and a knob can answer once they have been seen to work.

**It adapts to your wiring where it can.** A knob that counts backwards is turned round. A knob, or a single wire of it, on
the wrong free pin is used where it is, and so is a button. An LED that lights the wrong way round, an OLED of another size,
a DAC that the settings do not use and a volume that is too low are set right. "Try again" tries the next way, or shows more help.

**At the end** the guide lists anything that still needs attention. Choose **Keep**
to save the accepted changes to `minidexed.lua`. The previous settings are saved
in `minidexed.before.lua`. If a part still needs work, you can keep the parts that
work and run the guide again at the next start. For a normal boot, finish the guide
or turn off `debug.walkthrough` in the settings. Check `WIRING-REPORT.txt` before rewiring.

- The walkthrough waits two minutes for the first input and usually one
  minute per part after that. If no input arrives for three steps, it stops
  and the instrument returns to normal operation.
- **To leave it,** press Esc on a PC keyboard or enter `pinsafe off` on the console.
  The guide writes the report as it goes. See `minidexed.log` for the full log.
- **To begin again** while the Pi runs: `pinsafe walk` on a console.
- **To stop it for good:** take the line out again, or set it to `false`.

## The green LED

The Pi's own LED says that it is alive, even if nothing else works yet:

| The LED | Means |
|---|---|
| A quick flicker | it looks at the wiring, or something was just seen to work |
| On and off, half a second each | it waits for you |
| Two short blinks every two seconds | all is well |
| 1 to 9 long blinks, then a pause | so many things are wrong: see the report |

(This is while the walkthrough, `debug.pinsafe` or the demo runs. After that it flashes for
MIDI: [the Pi's own LEDs](configuring.md#the-pis-own-leds).)

## Let it only look

`debug.pinsafe = true` in place of the line above only looks, and asks nothing. So does the demo (`debug.demo = true`), which plays a slow
scale as well. What it finds is in five places, so that one of them works whatever is wrong:

- **On the SD card,** in `WIRING-REPORT.txt`. Switch the Pi off after ten seconds or so, and open the file on your computer. It has
  the whole story: what is wrong, what to try, what works, and a picture of the header with what is on each pin.
- **On an HDMI monitor:** a page over the dashboard. Esc or Enter closes it.
- **On the LCD or OLED:** a few words on each fault in turn, and the **Problems** menu.
- **In the log,** so on a serial console and over telnet (the command `pinsafe` says it all again).
- **Over FTP,** if the network is on: the same file.

Then **turn each knob and press each button.** The report changes as you do: a knob that works says so, and one
that half works is told apart ("as it turns only GPIO 5 moves").

Fix what is at the top first. **Switch off before you touch a wire.** When all is well, take the line out again.

## What it can tell

| Of | It finds |
|---|---|
| [Segment displays](segments.md) | each configured HT16K33 address, including both halves of an eight, checked for a reply, swaps, misplaced wires and conflicts with the LCD or DAC. The walkthrough asks before trying any unconfigured backpack. |
| A display on I2C | one that the settings do not have, or have at another address; an OLED where an LCD is set up or the other way round; SDA and SCL swapped; the display on other pins; a line held to ground |
| The I2C bus | a bus that cannot work: it is then left alone at once, so that nothing waits for it |
| An LCD on GPIO pins | a data wire that is loose, a pin that is shorted, no power |
| Knobs | + and GND swapped, two wires swapped, one that does not move and where its wire is instead, a switch held down, the header's pins counted in place of the GPIO numbers, a knob on pins that no setting uses |
| Buttons | wired across the wrong legs (always pressed), wired to the supply |
| A DAC | its pins shorted, or touching each other; a DAC there that the settings do not use |
| LEDs | a pin shorted to ground |
| MIDI IN | its circuit upside down or without power, input and output swapped, damaged bytes |
| Wi-Fi | mistakes in `wpa_supplicant.conf`: no country, a missing quote, a password that is too short; your network not in range, or its name a little different; a refused password; a router that takes WPA3 only; a router that gives no address (DHCP) |
| A network cable | no link, no address, a fixed address that does not fit |
| HDMI | no monitor found, the wrong one of a Pi 4's two sockets, a monitor that takes no sound |
| The power | a supply that is too weak: the cause of many strange faults |

**What it does by itself,** until you switch off: it uses a display that answers at another address. The report has the lines
for `minidexed.lua` that make it so for good. A knob on other pins, or with a wire in the wrong hole, it only tells you of:
the report has the lines for that too, and the [walkthrough](#let-it-try-each-part-with-you) uses it where it is.

**What it cannot tell:** most DAC boards (a PCM5102A) and SPI displays only listen, so it cannot ask if they are there. A bare
knob looks like no knob until it is turned. And it cannot tell 5 V from 3.3 V: see below.

## The rules

- **Switch the Pi off before connecting or moving wires.**
- **GPIO uses 3.3 V logic.** Keep every signal at the Pi's GPIO within 0–3.3 V.
  A 5 V I²C backpack may pull SDA and SCL up to its supply. Use a backpack that
  supports 3.3 V operation or use a suitable I²C level shifter.
  [Raspberry Pi GPIO documentation](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#voltage-specifications)
- **GPIO numbers are not pin numbers.** `clock = 5` means GPIO 5, which is pin 29 of the header. The report gives both.
- **Pin 1** is at the end of the header where the SD card is, in the row nearer the middle of the board.
- **An LED needs a resistor,** 330 Ohm or so, in line with it.
- **Every part needs ground:** the display, each knob, the DAC, the MIDI circuit.

## How it looks, and why that is safe

At power on, before the display, the sound and the knobs have their pins, it pulls each pin up and then down with the Pi's own
weak resistors, and reads it. A few pins are then driven, for 8 millionths of a second
at most, to tell a wire to ground from a resistor. It takes about a fifth of a second. The header's first two memory pins
(GPIO 0 and 1), and GPIO 14 and 15 if the serial console is on them, are left alone.

## The protection that is always on

This is for everyone, demo or not (`controls.guard`, on unless you set it to `false`):

- **A shorted pin is not driven.** An LED's or a GPIO display's pin that is shorted is found at power on, and that LED or display
  stays off until the next power on, also through a reset: driving it could break the Pi. Scripts and the walkthrough cannot
  drive it either.
- **A button that is down at power on does nothing** until it is let go, so a wire to ground presses nothing.
- **A button that chatters** (20 presses in a second, which no hand does) is switched off until it has been quiet for 3 seconds.
- **A signal on a knob's pin** would take all of the Pi's time. The knob is switched off, and tried again later.
  The menu's *Problems* says so, and whose signal it is if that can be told. With an I2S DAC it is mostly the knob's GND wire on
  pin 35, the DAC's clock, in place of a ground pin near it (34 or 39): the knob clicks, and does not turn.
- **An I2C display that was cut off** by a restart, and holds the bus, is freed.
- **A weak power supply,** and a MIDI input whose bytes come in damaged, are said.

Each is a problem: see the **Problems** menu and the log. The rest plays on.
