//
// encoder.h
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
// The controls' rotary encoders (controls.encoders, the menu encoder
// among them): rotation only, decoded from GPIO interrupts. Each detent is
// a UI event for Lua (MD_UI_CONTROL: the encoder's slot, from 1 as Lua
// counts, and +1 or -1),
// which runs the action bound to it. An encoder's switch is a button
// (lua/ui.lua).
//
#ifndef _encoder_h
#define _encoder_h

#include <circle/gpiopin.h>
#include <circle/gpiomanager.h>

class CControlEncoder
{
public:
	static const unsigned MaxEncoders = 16;

	// The GPIO manager; registers the encoders' event device, "ui"
	// (CUserInterface's constructor: the devices' ids in that order)
	static void Initialize (CGPIOManager *pManager);

	// Slot nIndex (from 0: md_control_encoder converts Lua's): an encoder
	// on these pins (nClock 0: none);
	// nTransitions per event: 4 full step, 2 half, 1 quarter. The same
	// again keeps the encoder. False if it cannot be made.
	static bool Set (unsigned nIndex, unsigned nClock, unsigned nData, unsigned nTransitions);

	// Levels of the clock and data pins (the interrupt handler; tests)
	static void Feed (unsigned nIndex, unsigned nClock, unsigned nData);

	// An encoder whose pins change more than nEdges times in nMs is switched
	// off, and Lua told (MD_UI_STORM); Set starts it again. No hand does that:
	// a wire that touches a clock, say, would take all of core 0's time.
	// nEdges 0: never
	static void SetStorm (unsigned nEdges, unsigned nMs);

private:
	CControlEncoder (unsigned nIndex, unsigned nClock, unsigned nData, unsigned nTransitions);
	~CControlEncoder (void);

	void Step (unsigned nLevels);	// bit 1: clock, bit 0: data
	static void ClockHandler (void *pParam);
	static void DataHandler (void *pParam);
	void ReadPins (void);
	void CountEdge (void);
	void SwitchOff (void);

	unsigned m_nIndex;
	unsigned m_nClockPin;
	unsigned m_nDataPin;
	unsigned m_nTransitions;
	CGPIOPin m_Clock;
	CGPIOPin m_Data;
	// SHARED: the GPIO interrupt's, and core 0's as it is made or ended; guard: irq off
	unsigned m_nState;		// the last two levels, 2 bits each
	int m_nCount;			// transitions since the last event
	unsigned m_nStormStart;		// us: the interrupts counted from here
	unsigned m_nStormEdges;
	volatile bool m_bOff;		// switched off (its interrupts disabled)
};

#endif
