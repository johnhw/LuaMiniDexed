//
// blackbox.cpp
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
#include "blackbox.h"
#include "bootmode.h"
#include <circle/startup.h>
#include <circle/synchronize.h>
#include <circle/timer.h>
#include <string.h>

CBlackBox::TBox *CBlackBox::s_pBox = 0;
CBlackBox::TBox *CBlackBox::s_pLast = 0;

static const u32 Magic = 0x58424400 + 0x1000000;	// "\1DBX", and the layout's size added
static const u32 Pattern = 0x5A3CC3A5;

const char *CBlackBox::GetKindName (unsigned nKind)
{
	static const char *const Names[] = { "none", "boot", "late", "refused", "not finite", "slow pass",
					     "reset", "audio stopped", "load", "guard", "problem", "lost",
					     "drive", "script" };
	static_assert (sizeof Names / sizeof Names[0] == KindUnknown, "each kind has a name");
	return nKind < KindUnknown ? Names[nKind] : 0;
}

CBlackBox::TKind CBlackBox::GetKind (const char *pName)
{
	for (unsigned i = KindNone + 1; i < KindUnknown; i++)
	{
		if (strcmp (pName, GetKindName (i)) == 0)
		{
			return (TKind) i;
		}
	}
	return KindNone;
}

void CBlackBox::Out (const void *p, size_t nSize)
{
	CleanAndInvalidateDataCacheRange ((uintptr) p, nSize);
}

u8 CBlackBox::Check (const TEvent &rEvent)
{
	TEvent Event = rEvent;
	Event.nCheck = 0x5A;
	const u8 *p = (const u8 *) &Event;
	u32 h = 2166136261u;				// FNV-1a
	for (unsigned i = 0; i < sizeof Event; i++)
	{
		h = (h ^ p[i]) * 16777619u;
	}
	return (u8) (h >> 24 ^ h);
}

void CBlackBox::Install (void)
{
	TBox *pBox = (TBox *) ((uintptr) MEM_COHERENT_REGION - PAGE_SIZE + Offset);
	const u32 nMagic = Magic + sizeof (TBox);

	if (   pBox->nMagic == nMagic
	    && (pBox->nState == Running || pBox->nState == Closed || pBox->nState == Kept))
	{
		s_pLast = new TBox;
		memcpy ((void *) s_pLast, pBox, sizeof *s_pLast);
	}

	memset ((void *) pBox, 0, sizeof *pBox);
	pBox->nMagic = nMagic;
	pBox->nState = Running;
	pBox->nLogCheck = ~0u;
	pBox->Main.nCountCheck = pBox->Audio.nCountCheck = ~0u;
	for (u32 &r : pBox->Pattern) r = Pattern;
	for (u32 &r : pBox->Main.Pattern) r = Pattern;
	for (u32 &r : pBox->Audio.Pattern) r = Pattern;
	Out (pBox, sizeof *pBox);
	DataSyncBarrier ();
	s_pBox = pBox;

	g_pLogWriteHook = LogWritten;
}

void CBlackBox::Close (void)
{
	if (s_pBox == 0)
	{
		return;
	}
	if (CBootMode::IsLocked () && s_pLast != 0 && s_pLast->nState != Closed)
	{
		TBox *pBox = s_pBox;
		g_pLogWriteHook = 0;		// (nothing more is added)
		s_pBox = 0;
		s_pLast->nState = Kept;
		memcpy ((void *) pBox, s_pLast, sizeof *pBox);
		Out (pBox, sizeof *pBox);
	}
	else
	{
		s_pBox->nState = Closed;
		Out (s_pBox, 64);
	}
	DataSyncBarrier ();
}

void CBlackBox::SetHung (bool bHung)
{
	TBox *pBox = s_pBox;
	if (pBox != 0)
	{
		pBox->nHung = bHung ? Hung : 0;
		Out (pBox, 64);
		DataSyncBarrier ();
	}
}

bool CBlackBox::LastCut (void)
{
	return s_pLast != 0 && s_pLast->nState == Running;
}

bool CBlackBox::LastHung (void)
{
	return LastCut () && s_pLast->nHung == Hung;
}

template <unsigned N> unsigned CBlackBox::Flipped (const u32 (&rPattern)[N])
{
	unsigned n = 0;
	for (u32 v : rPattern) n += __builtin_popcount (v ^ Pattern);
	return n;
}

// (measured on a Pi 4: after a hang that the watchdog ended not one bit of 260,000; after the power was away, one in 100)
bool CBlackBox::LastPowerLost (void)
{
	return    s_pLast != 0 && s_pLast->nState != Closed
	       && Flipped (s_pLast->Pattern) + Flipped (s_pLast->Main.Pattern) + Flipped (s_pLast->Audio.Pattern) >= 2;
}

// The event first, then the count that says it is there
template <unsigned N> void CBlackBox::Put (TRing<N> &rRing, TKind Kind, s32 a, s32 b)
{
	const u32 nNow = (u32) (CTimer::GetClockTicks64 () / (CLOCKHZ / 1000));

	if (rRing.nCount > 0)
	{
		TEvent &rLast = rRing.Event[(rRing.nCount - 1) % N];
		if (rLast.nKind == Kind && nNow - rLast.nTime < RepeatMs)
		{
			if (rLast.nCount < 0xFFFF) rLast.nCount++;
			if (a > rLast.a) rLast.a = a;
			rLast.b = b;
			rLast.nCheck = Check (rLast);
			Out (&rLast, sizeof rLast);
			return;
		}
	}

	TEvent &rEvent = rRing.Event[rRing.nCount % N];
	rEvent.nTime = nNow;
	rEvent.nKind = (u8) Kind;
	rEvent.nCount = 1;
	rEvent.a = a;
	rEvent.b = b;
	rEvent.nCheck = Check (rEvent);
	Out (&rEvent, sizeof rEvent);

	rRing.nCount = rRing.nCount + 1;
	rRing.nCountCheck = ~rRing.nCount;
	Out (&rRing, 64);
}

void CBlackBox::Add (TKind Kind, s32 a, s32 b)
{
	if (s_pBox == 0 || Kind <= KindNone || Kind >= KindUnknown)
	{
		return;
	}
	EnterCritical (IRQ_LEVEL);
	Put (s_pBox->Main, Kind, a, b);
	LeaveCritical ();
}

void CBlackBox::AddAudio (TKind Kind, s32 a, s32 b)
{
	if (s_pBox != 0)
	{
		Put (s_pBox->Audio, Kind, a, b);
	}
}

// (an event being written as it is read fails its check, and is left out)
template <unsigned N> unsigned CBlackBox::Get (const TRing<N> &rRing, TEvent *pOut, unsigned nMax)
{
	const u32 nCount = rRing.nCount;
	if (rRing.nCountCheck != ~nCount)
	{
		return 0;
	}
	unsigned nOut = 0;
	for (u32 i = nCount > N ? nCount - N : 0; i != nCount && nOut < nMax; i++)
	{
		const TEvent Event = rRing.Event[i % N];
		if (Event.nCheck == Check (Event) && Event.nKind != KindNone)
		{
			pOut[nOut++] = Event;
		}
	}
	return nOut;
}

unsigned CBlackBox::GetEvents (bool bLast, TEvent *pOut, unsigned nMax)
{
	const TBox *pBox = bLast ? s_pLast : s_pBox;
	if (pBox == 0 || pOut == 0)
	{
		return 0;
	}
	const unsigned nMain = Get (pBox->Main, pOut, nMax);
	return nMain + Get (pBox->Audio, pOut + nMain, nMax - nMain);
}

// The logger's, under its lock: whichever core writes
void CBlackBox::LogWritten (const char *pText, unsigned nLength)
{
	TBox *pBox = s_pBox;
	if (pBox == 0)
	{
		return;
	}
	const unsigned nSkip = nLength > LogSize ? nLength - LogSize : 0;
	pText += nSkip;
	nLength -= nSkip;

	const unsigned nAt = pBox->nLogIn % LogSize;
	const unsigned nFirst = nLength < LogSize - nAt ? nLength : LogSize - nAt;
	memcpy (pBox->Log + nAt, pText, nFirst);
	Out (pBox->Log + nAt, nFirst);
	if (nLength > nFirst)
	{
		memcpy (pBox->Log, pText + nFirst, nLength - nFirst);
		Out (pBox->Log, nLength - nFirst);
	}
	pBox->nLogIn = pBox->nLogIn + nLength;
	pBox->nLogCheck = ~pBox->nLogIn;
	Out (pBox, 64);
}

unsigned CBlackBox::GetLog (bool bLast, char *pOut, unsigned nSize)
{
	const TBox *pBox = bLast ? s_pLast : s_pBox;
	if (pBox == 0 || pOut == 0 || pBox->nLogCheck != ~pBox->nLogIn)
	{
		return 0;
	}
	const u32 nIn = pBox->nLogIn;
	unsigned nCount = nIn < LogSize ? nIn : LogSize;
	if (nCount > nSize) nCount = nSize;
	for (unsigned i = 0; i < nCount; i++)
	{
		pOut[i] = pBox->Log[(nIn - nCount + i) % LogSize];
	}
	return nCount;
}

unsigned CBlackBox::GetLastEnd (void)
{
	return s_pLast == 0 ? 0 : s_pLast->nState == Closed ? 1 : 2;
}
