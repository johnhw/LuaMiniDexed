//
// gpio.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
//
// The GPIO pins that Lua reads and writes (md_gpio_read, md_gpio_write),
// and the MIDI activity LED, which the MIDI handler flashes directly (also
// when Lua is busy or stopped). Lua configures it (md_midi_led). And the
// fault LED, which shows that Lua failed (CFaultLED). Both also show on the
// Pi's own LEDs (CBoardLED).
//
#ifndef _gpio_h
#define _gpio_h

#include <circle/gpiopin.h>

class CGPIO
{
public:
	// GPIO 0 to 27, the header's. The others are the board's own chips (the SD card,
	// Wi-Fi, the headphones, the LED: which, by the model), and even a read makes a
	// pin an input: it took the card from the Pi
	static const unsigned MaxPins = 28;
	// One that may be given to something (GPIO 0 is none: 0 is a setting's "no pin"). Asked before any pin of a setting's or a
	// script's is set up: Circle asserts one that there is not, and has the board's own
	static bool IsPin (unsigned nPin)	{ return nPin >= 1 && nPin < MaxPins; }

	// An input with pull-up (set up on the first read); an output pin
	// gives the level last written. Returns 0 or 1, -1 for an invalid pin.
	static int Read (unsigned nPin);

	// Makes the pin an output (if it is not); false for an invalid pin, or
	// one that is shorted (Shorted): it is never driven
	static bool Write (unsigned nPin, bool bHigh);

	// The pin is let go: an output becomes an input, without a pull-up until
	// the next read sets it up (another driver, a display's, may have made
	// it an output meanwhile)
	static void Release (unsigned nPin);

	// To test the wiring (lua/pinguard.lua, lua/pinsafe.lua). None of
	// them touches a pin that is an output here (an LED).

	// The levels of GPIO 0 to 27 now, a bit each, whatever has the pins
	static u32 Levels (void);

	// An input with a pull-up (nPull > 0), a pull-down (< 0) or none, until
	// the next Read sets it up; false for a pin it cannot be
	static bool Pull (unsigned nPin, int nPull);

	// The pin driven for nMicros (MaxTryMicros at most), then an input again
	// without a pull: the levels just before its end into *pLevels. A pin
	// that is not at the level it was given is shorted. So short that no
	// harm comes of it, and with interrupts off so that it stays short.
	static const unsigned MaxTryMicros = 20;
	static bool Try (unsigned nPin, bool bHigh, unsigned nMicros, u32 *pLevels);

	// The pins (a bit each) are shorted, and not driven from now on until the
	// next start, by anything here: Write, the LEDs. All those that are
	static u32 Shorted (u32 nPins);

	// How often GPIO 0 to 27 change in nMicros (MaxWatchMicros at most), as
	// fast as they can be read: added to pChanges[MaxPins]. The times read
	static const unsigned MaxWatchMicros = 5000;
	static unsigned Watch (unsigned nMicros, u32 *pChanges);

	// Whether an I2C device answers at nAddress, asked slowly (50 kHz) on any
	// two pins, never driven high: 1, 0, or -1 if the lines are not both high
	// at rest or are no such pins. They are inputs with a pull-up after.
	static int ProbeI2C (unsigned nSDA, unsigned nSCL, unsigned nAddress);

	// The I2C bus (GPIO 2 and 3): a device that was cut off in a transfer (a
	// restart) and holds SDA low is clocked until it lets go; the pins are
	// the I2C controller's again after. Bits: 1 SDA was low, 2 SCL was; 4 SDA
	// still is, 8 SCL still is
	static unsigned RecoverI2C (void);
};

// The Pi's own LEDs: both are lit while it boots, then dark; the green one
// flashes with the MIDI LED, the red one (power) blinks at a fault. The
// Zeros, the Pi 400 and the first Pi 1s have no red one that can be switched:
// nothing is done there.
class CBoardLED
{
public:
	static void Booting (void);		// the green one lit (the firmware lit the red)
	static void Booted (void);		// both free for what they show
	static bool IsBooting (void);

	// Whether the green one shows MIDI (midi_led.board)
	static void ShowMIDI (bool bOn);

	// The green one is lit (1) or dark (0) for someone else (pinsafe), whatever
	// MIDI comes, until it is given back (-1)
	static void Take (int nLit);
};

class CMIDILED
{
public:
	// nPin 0: none. Lit for nFlashMs after the last message (not clock or
	// active sensing); bActiveLow: lit when the pin is low.
	static void Configure (unsigned nPin, unsigned nFlashMs, bool bActiveLow);

	// A message came (the MIDI handler, also from an interrupt)
	static void Trigger (void);

	// The main loop: off when the flash is over
	static void Update (void);

	// Lit until let go: a recording's save, while MIDI is not played
	static void Hold (bool bHold);
};

// Lua failed: lit for a while after an error that Lua caught (and went on),
// blinking in safe mode (a reset after Lua stopped), lit while Lua is
// stopped or could not start. The kernel sets it up from the settings at
// boot, so it works without Lua.
class CFaultLED
{
public:
	enum TState
	{
		StateNormal,
		StateSafe,		// blinks
		StateFailed		// lit
	};

	// nPin 0: none. nHoldMs: lit for so long after an error; 0: until a
	// reset. bActiveLow: lit when the pin is low. bBoard: the Pi's red LED
	// too, which blinks for all of them.
	static void Configure (unsigned nPin, unsigned nHoldMs, bool bActiveLow, bool bBoard);
	static unsigned GetPin (void);		// 0: none

	// An error was caught (Lua, md_fault_led)
	static void Error (void);

	// The kernel: after a reset (normal or safe), when Lua fails; clears
	// the errors
	static void SetState (TState State);

	// The main loop: hold time and blinking
	static void Update (void);
};

#endif
