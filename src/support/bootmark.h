//
// bootmark.h: the time of each step of the boot, from the system timer
// (which starts at reset, so the firmware's time is included)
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
#ifndef _bootmark_h
#define _bootmark_h

#include <circle/types.h>

// Records the step (its name copied, to 23 characters); the first 64 only.
// nTicks: its time (CTimer::GetClockTicks64), if not now. Core 0 only.
void BootMark (const char *pName, u64 nTicks = 0);

// The steps as text, "name microseconds\n" each; returns the length
unsigned BootMarksText (char *pBuffer, unsigned nSize);

#endif
