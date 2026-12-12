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
#include <circle/timer.h>
#include <stdio.h>

static const unsigned MaxMarks = 48;
static const char *s_pName[MaxMarks];
static u64 s_nTicks[MaxMarks];
static volatile unsigned s_nMarks = 0;

void BootMark (const char *pName)
{
	unsigned n = s_nMarks;
	if (n < MaxMarks)
	{
		s_nTicks[n] = CTimer::GetClockTicks64 ();
		s_pName[n] = pName;
		s_nMarks = n + 1;
	}
}

unsigned BootMarksText (char *pBuffer, unsigned nSize)
{
	unsigned n = 0;
	for (unsigned i = 0; i < s_nMarks && n < nSize; i++)
	{
		n += snprintf (pBuffer + n, nSize - n, "%s %llu\n", s_pName[i],
			       (unsigned long long) s_nTicks[i]);
	}
	return n < nSize ? n : nSize;
}
