//
// luatest.cpp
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
// Test helpers: a MIDI source for the latency tests (the gen console
// command).
//
#include "luaapi.h"
#include "mididevice.h"
#include <circle/timer.h>
#include <string.h>

// A MIDI source in IRQ context, like a USB MIDI device: a kernel timer that
// injects nCount messages into a device's handler, one every nPeriodMs
// (rounded to timer ticks, at least one), alternating note on and note off
// on channel 1. For measuring latency.
static struct
{
	char Device[32];
	unsigned nTicks;
	unsigned nRemaining;
	unsigned nIndex;
}
s_Generator;

static void GeneratorHandler (TKernelTimerHandle hTimer, void *pParam, void *pContext)
{
	unsigned nNote = 48 + (s_Generator.nIndex / 2) % 24;
	u8 Message[3] = {(u8) (s_Generator.nIndex % 2 == 0 ? 0x90 : 0x80), (u8) nNote, 100};
	CMIDIDevice::InjectMessage (s_Generator.Device, Message, sizeof Message, 0);
	s_Generator.nIndex++;

	if (--s_Generator.nRemaining > 0)
	{
		CTimer::Get ()->StartKernelTimer (s_Generator.nTicks, GeneratorHandler);
	}
}

// Returns 0 if a generator is still running, or no device is given
int md_test_midi_gen (const char *pDevice, unsigned nPeriodMs, unsigned nCount)
{
	if (pDevice == 0 || s_Generator.nRemaining > 0)
	{
		return 0;
	}

	if (nCount == 0)
	{
		return 1;
	}

	strncpy (s_Generator.Device, pDevice, sizeof s_Generator.Device - 1);
	s_Generator.nTicks = MSEC2HZ (nPeriodMs) > 0 ? MSEC2HZ (nPeriodMs) : 1;
	s_Generator.nRemaining = nCount;
	s_Generator.nIndex = 0;
	CTimer::Get ()->StartKernelTimer (s_Generator.nTicks, GeneratorHandler);

	return 1;
}
