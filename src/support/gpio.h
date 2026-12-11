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
// when Lua is busy or stopped). Lua configures it (md_midi_led).
//
#ifndef _gpio_h
#define _gpio_h

class CGPIO
{
public:
	static const unsigned MaxPins = 54;

	// An input with pull-up (set up on the first read); an output pin
	// gives the level last written. Returns 0 or 1, -1 for an invalid pin.
	static int Read (unsigned nPin);

	// Makes the pin an output (if it is not); false for an invalid pin
	static bool Write (unsigned nPin, bool bHigh);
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
};

#endif
