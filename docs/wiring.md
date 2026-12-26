# Wiring, and finding its faults

Most trouble with a new MiniDexed is a wire: in the wrong hole, loose, or two that touch. MiniDexed can look for that
itself, and say what to do in plain words.

## Let it look

1. Put the SD card in your computer, and open `minidexed.lua` in a plain editor (Notepad will do).
2. Add this line at the end, and save:

   ```lua
   debug.demo = true
   ```
3. Put the card back, and switch the Pi on.

It plays a slow scale (the demo, so that you can check the sound) and looks at everything that is plugged in. What it
finds is in five places, so that one of them works whatever is wrong:

- **On the SD card,** in `WIRING-REPORT.txt`. Switch the Pi off after ten seconds or so, and open the file on your computer. It has
  the whole story: what is wrong, what to try, what works, and a picture of the header with what is on each pin.
- **On an HDMI monitor:** a page over the dashboard. Esc or Enter closes it.
- **On the LCD or OLED:** a few words on each fault in turn, and the **Problems** menu.
- **In the log,** so on a serial console and over telnet (the command `pinsafe` says it all again).
- **Over FTP,** if the network is on: the same file.

Then **turn each knob and press each button.** The report changes as you do: a knob that works says so, and one
that half works is told apart ("as it turns only GPIO 5 moves").

Fix what is at the top first. **Switch off before you touch a wire.** When all is well, take the line out again.

To look without the scale, use `debug.pinsafe = true` instead.

## What it can tell

| Of | It finds |
|---|---|
| A display on I2C | another address than the settings', an OLED where an LCD is set up or the other way round, SDA and SCL swapped, the display on other pins, a line held to ground |
| An LCD on GPIO pins | a data wire that is loose, a pin that is shorted, no power |
| Knobs | + and GND swapped, two wires swapped, one that does not move, a switch held down, the header's pins counted in place of the GPIO numbers, a knob on pins that no setting uses |
| Buttons | wired across the wrong legs (always pressed), wired to the supply |
| A DAC | its pins shorted, or touching each other; a DAC there that the settings do not use |
| LEDs | a pin shorted to ground |
| MIDI IN | its circuit upside down or without power, input and output swapped, damaged bytes |
| Wi-Fi | mistakes in `wpa_supplicant.conf`: no country, a missing quote, a password that is too short; your network not in range, or its name a little different; a refused password; a router that takes WPA3 only; a router that gives no address (DHCP) |
| A network cable | no link, no address, a fixed address that does not fit |
| HDMI | no monitor found, the wrong one of a Pi 4's two sockets, a monitor that takes no sound |
| The power | a supply that is too weak: the cause of many strange faults |

**What it does by itself,** until you switch off: it uses a display that answers at another address, and a knob
that it finds on other pins. The report has the lines for `minidexed.lua` that make it so for good.

**What it cannot tell:** most DAC boards (a PCM5102A) and SPI displays only listen, so it cannot ask if they are there. A bare
knob looks like no knob until it is turned. And it cannot tell 5 V from 3.3 V: see below.

## The rules

- **3.3 V only.** No GPIO pin may see 5 V. A knob's + goes to 3.3 V (pin 1 or 17), never to 5 V. An LCD's I2C backpack powered
  from 5 V pulls its two lines up to 5 V: power it from 3.3 V, or take its pull-up resistors off.
- **GPIO numbers are not pin numbers.** `clock = 5` means GPIO 5, which is pin 29 of the header. The report gives both.
- **Pin 1** is at the end of the header where the SD card is, in the row nearer the middle of the board.
- **An LED needs a resistor,** 330 Ohm or so, in line with it.
- **Every part needs ground:** the display, each knob, the DAC, the MIDI circuit.

## How it looks, and why that is safe

At power on, before the display, the sound and the knobs have their pins, it pulls each pin up and then down with the Pi's own
weak resistors, and reads it. That tells most things and can harm nothing. A few pins are then driven, for 8 millionths of a second
at most, to tell a wire to ground from a resistor. It takes about a fifth of a second. The header's first two memory pins
(GPIO 0 and 1), and GPIO 14 and 15 if the serial console is on them, are left alone.

## The protection that is always on

This is for everyone, demo or not (`controls.guard`, on unless you set it to `false`):

- **A shorted pin is not driven.** An LED's or a GPIO display's pin that is shorted is found at power on, and that LED or display
  stays off: driving it could break the Pi.
- **A button that is down at power on does nothing** until it is let go, so a wire to ground presses nothing.
- **A button that chatters** (20 presses in a second, which no hand does) is switched off until it has been quiet for 3 seconds.
- **A signal on a knob's pin** would take all of the Pi's time. The knob is switched off, and tried again later.
- **An I2C display that was cut off** by a restart, and holds the bus, is freed.
- **A weak power supply,** and a MIDI input whose bytes come in damaged, are said.

Each is a problem: see the **Problems** menu and the log. The rest plays on.
