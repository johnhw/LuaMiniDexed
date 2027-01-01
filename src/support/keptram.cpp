//
// keptram.cpp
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
#include "keptram.h"
#include <circle/synchronize.h>
#include <stddef.h>
#include <string.h>

CKeptRAM::TPage *CKeptRAM::s_pThis = 0;
CKeptRAM::TPage *CKeptRAM::s_pLast = 0;
bool CKeptRAM::s_bWhole = false;
TBootEnd CKeptRAM::s_LastEnd = EndCut;

static const u32 Magic = 0x4B42444D;		// "MDBK", and the layout's size added

u32 CKeptRAM::Hash (const void *p, size_t nSize)
{
	const u8 *pByte = (const u8 *) p;
	u32 h = 2166136261u;
	while (nSize-- > 0)
	{
		h = (h ^ *pByte++) * 16777619u;
	}
	return h;
}

static u32 Check (const CKeptRAM::TPage &rPage)
{
	return CKeptRAM::Hash (&rPage.Record, sizeof rPage.Record) ^ rPage.nNext * 16777619u;
}

void CKeptRAM::Out (const void *p, size_t nSize)
{
	CleanAndInvalidateDataCacheRange ((uintptr) p, nSize);
	DataSyncBarrier ();
}

// SHARED: the record and the request: the main loop's, and an interrupt's request; guard: irq off
// CRITICAL (race): the next boot believes RAM that was half written; held by: interrupts off, a hash, the cache written back
void CKeptRAM::Seal (void)
{
	EnterCritical (IRQ_LEVEL);		// (a request may come from an IRQ meanwhile)
	s_pThis->nCheck = Check (*s_pThis);
	Out (s_pThis, offsetof (TPage, Box));
	LeaveCritical ();
}

void CKeptRAM::Install (void)
{
	TPage *pPage = (TPage *) ((uintptr) MEM_COHERENT_REGION - PAGE_SIZE);
	const u32 nMagic = Magic + sizeof (TPage);

	s_pLast = 0;
	if (pPage->nMagic == nMagic)
	{
		s_pLast = new TPage;
		memcpy ((void *) s_pLast, pPage, sizeof *s_pLast);
	}
	s_bWhole = s_pLast != 0 && s_pLast->nCheck == Check (*s_pLast);
	s_LastEnd = FindEnd ();

	memset ((void *) pPage, 0, sizeof *pPage);
	pPage->nMagic = nMagic;
	pPage->nEnd = Running;
	if (s_bWhole)				// (till CBootGuard::Begin: a boot may not come so far)
	{
		pPage->Record = s_pLast->Record;
	}
	s_pThis = pPage;
	CBlackBox::Install ();
	Seal ();
	Out (pPage, sizeof *pPage);
}

TBootEnd CKeptRAM::FindEnd (void)
{
	return   s_pLast == 0					? EndCut
	       : s_bWhole && s_pLast->Record.Reason[0] != '\0'	? EndCrashed
	       : s_pLast->nEnd == Closed			? EndWell
	       : CBlackBox::Damaged (s_pLast->Box)		? EndPowerDip
	       : s_pLast->nEnd == Hung				? EndHung
								: EndUnsaid;
}

void CKeptRAM::SetHung (bool bHung)
{
	if (s_pThis != 0 && s_pThis->nEnd != Closed)
	{
		s_pThis->nEnd = bHung ? Hung : Running;
		Out (s_pThis, 64);
	}
}

void CKeptRAM::Close (void)
{
	CBlackBox::Close ();
	s_pThis->nEnd = Closed;
	Out (s_pThis, 64);
}
