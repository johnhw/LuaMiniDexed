//
// bootmark.cpp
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
#include "bootmark.h"
#include "bootguard.h"
#include <circle/timer.h>
#include <stdio.h>
#include <string.h>

// The names are copied (Lua's go when its strings do), to 23 characters
static const unsigned MaxMarks = 64;
// SHARED: made and read in passes of the main loop; guard: one context: core 0, no interrupt
static char s_Name[MaxMarks][24];
static u64 s_nTicks[MaxMarks];
static volatile unsigned s_nMarks = 0;

void BootMark (const char *pName, u64 nTicks)
{
	CBootGuard::Kick ();		// each step may take the watchdog's time again

	unsigned n = s_nMarks;
	if (n < MaxMarks)
	{
		s_nTicks[n] = nTicks != 0 ? nTicks : CTimer::GetClockTicks64 ();
		strncpy (s_Name[n], pName, sizeof s_Name[0] - 1);
		s_Name[n][sizeof s_Name[0] - 1] = '\0';
		s_nMarks = n + 1;
	}
}

unsigned BootMarksText (char *pBuffer, unsigned nSize)
{
	unsigned n = 0;
	for (unsigned i = 0; i < s_nMarks && n < nSize; i++)
	{
		n += snprintf (pBuffer + n, nSize - n, "%s %llu\n", s_Name[i],
			       (unsigned long long) s_nTicks[i]);
	}
	return n < nSize ? n : nSize;
}
