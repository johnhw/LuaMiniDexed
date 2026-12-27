//
// bootmode.cpp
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
#include "bootmode.h"
#include "bootguard.h"
#include <SDCard/emmc.h>
#include <fatfs/ff.h>
#include <fatfs/diskio.h>
#include <circle/logger.h>
#include <circle/memorymap.h>
#include <circle/synchronize.h>
#include <string.h>

LOGMODULE ("bootmode");

static const u32 Magic = 0x4B42444D;		// "MDBK"
static const unsigned RecordSize = 512;
static const BYTE CardDrive = 0;		// FatFs's "SD:"

// What a reset leaves (all of it written by Store)
struct TKept
{
	u32 nMagic;
	u32 nNext;				// the next boot's mode, + 1; 0: no request.
						// From bit 8: its minutes (none: 0)
	u8 Record[RecordSize];
	u32 nCheck;
};

// The page below the coherent region: Circle aligns that to a megabyte
// after leaving one free, so nothing is there, and nor is the heap
static TKept *const s_pPage = (TKept *) (uintptr) (MEM_COHERENT_REGION - PAGE_SIZE);

static TKept s_Kept;				// (as in the page, or to be)

volatile bool CBootMode::s_bLocked = false;
CBootMode::TMode CBootMode::s_Mode = CBootMode::Unknown;
CBootMode::TMode CBootMode::s_Request = CBootMode::Unknown;
unsigned CBootMode::s_nMinutes = 0;
bool CBootMode::s_bKept = false;

static u32 Check (const TKept &K)
{
	const u8 *p = (const u8 *) &K;
	u32 h = 2166136261u;				// FNV-1a
	for (unsigned i = 0; i < sizeof K - sizeof K.nCheck; i++)
	{
		h = (h ^ p[i]) * 16777619u;
	}
	return h;
}

void CBootMode::Lock (bool bOn)
{
	CEMMCDevice::SetReadOnly (bOn);
	disk_protect (CardDrive, bOn);
	s_bLocked = bOn;
}

// To the page, and out of the caches: a reset loses those
void CBootMode::Store (void)
{
	s_Kept.nMagic = Magic;
	s_Kept.nCheck = Check (s_Kept);
	memcpy (s_pPage, &s_Kept, sizeof s_Kept);
	CleanAndInvalidateDataCacheRange ((uintptr) s_pPage, sizeof s_Kept);
	DataSyncBarrier ();
}

void CBootMode::Install (void)
{
	Lock (true);

	memcpy (&s_Kept, s_pPage, sizeof s_Kept);
	s_bKept = s_Kept.nMagic == Magic && s_Kept.nCheck == Check (s_Kept);
	if (!s_bKept)
	{
		memset (&s_Kept, 0, sizeof s_Kept);
		return;
	}
	const unsigned nMode = s_Kept.nNext & 0xFF, nMinutes = s_Kept.nNext >> 8;
	if (nMode >= 1 && nMode <= Unknown && nMinutes <= MostMinutes)
	{
		s_Request = (TMode) (nMode - 1);
		s_nMinutes = nMinutes;
	}
	s_Kept.nNext = 0;			// (this boot's only, however it ends)
	Store ();
}

const char *CBootMode::GetName (TMode Mode)
{
	static const char *const Names[] = { "normal", "readonly", "iron", "lockdown",
					     "headless-lockdown", "unknown" };
	return Names[Mode <= Unknown ? Mode : Unknown];
}

// (Request may come from an IRQ while the main loop keeps the record)
void CBootMode::Request (TMode Mode, unsigned nMinutes)
{
	EnterCritical (IRQ_LEVEL);
	s_Kept.nNext = Mode < Unknown ? (Mode + 1) | nMinutes << 8 : 0;
	Store ();
	LeaveCritical ();
}

bool CBootMode::ReadRecord (void *pRecord)
{
	if (s_bKept)
	{
		memcpy (pRecord, s_Kept.Record, RecordSize);
	}
	return s_bKept;
}

void CBootMode::KeepRecord (const void *pRecord)
{
	EnterCritical (IRQ_LEVEL);
	memcpy (s_Kept.Record, pRecord, RecordSize);
	Store ();
	LeaveCritical ();
}

bool CBootMode::CanLock (void)
{
	return s_bKept || CBootGuard::GetRAMState () != CBootGuard::RAMTriedTwice;
}

void CBootMode::Settle (TMode Configured, unsigned nResetPin)
{
	if (s_Mode != Unknown)
	{
		return;
	}

	const bool bSeen = s_bKept || CBootGuard::GetRAMState () == CBootGuard::RAMKept;
	if (Configured != Normal && !bSeen)
	{
		Lock (false);
		if (   CanLock ()
		    && CBootGuard::SetRAMState (  CBootGuard::GetRAMState () == CBootGuard::RAMTried
						? CBootGuard::RAMTriedTwice : CBootGuard::RAMTried)
		    && CBootGuard::Commit ())
		{
			LOGNOTE ("The card is about to be locked (boot.mode): one reboot first, "
				 "to see that this Pi's RAM lives through it (the way back needs that)");
			CBootGuard::Reboot ();		// (does not return)
		}
		LOGWARN ("The card is not locked: a request to unlock it might not live through a reboot");
		Configured = Normal;
	}

	// (written once a Pi and a card, by the first boot after a reset. In a
	// locked boot, the last thing the card is written)
	bool bNew = s_bKept && CBootGuard::GetRAMState () != CBootGuard::RAMKept;
	if (bNew)
	{
		CBootGuard::SetRAMState (CBootGuard::RAMKept);
	}
	// (nor may the count the last unlocked boot left stay there: nothing
	// would take it off a locked card, and every power-on would be a safe
	// boot. This boot's is in RAM)
	// (and a reset button the card's record does not know yet would not be
	// looked at at power on, which may be the way back)
	const bool bLock = Configured != Normal;
	const bool bPin = bLock && CBootGuard::KeepResetPin (nResetPin);
	s_Mode = Configured;
	Lock (bLock && !bNew && !bPin && !CBootGuard::CardCounts ());
	CBootGuard::Commit (bLock);
	Lock (bLock);

	if (s_bLocked)
	{
		LOGNOTE ("The SD card is locked: boot.mode %s%s", GetName (s_Mode),
			 s_Request != Unknown ? " (asked for, this boot only)" : "");
	}
	else if (s_Request == Normal)
	{
		LOGNOTE ("The SD card can be written: asked for, this boot only");
	}
}
