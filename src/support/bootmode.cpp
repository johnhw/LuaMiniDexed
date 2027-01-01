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
#include "diskio.h"
#include "keptram.h"
#include "ramcard.h"
#include <SDCard/emmc.h>
#include <circle/logger.h>

LOGMODULE ("bootmode");

static const unsigned CardDrive = 0;		// FatFs's "SD:"

volatile bool CBootMode::s_bLocked = false;
CBootMode::TMode CBootMode::s_Mode = CBootMode::Unknown;
CBootMode::TMode CBootMode::s_Request = CBootMode::Unknown;
unsigned CBootMode::s_nMinutes = 0;

void CBootMode::Lock (bool bOn)
{
	bOn = bOn || CRAMCard::IsUnfinished ();	// (half written: whatever the mode)
	CEMMCDevice::SetReadOnly (bOn);
	DiskProtect (CardDrive, bOn);
	s_bLocked = bOn;
}

void CBootMode::Install (void)
{
	Lock (true);

	CKeptRAM::Install ();			// (without the request: it is this boot's only, however it ends)
	if (!CKeptRAM::IsWhole ())
	{
		return;
	}
	const u32 nNext = CKeptRAM::Last ()->nNext;
	const unsigned nMode = nNext & 0xFF, nMinutes = nNext >> 8;
	if (nMode >= 1 && nMode <= Unknown && nMinutes <= MostMinutes)
	{
		s_Request = (TMode) (nMode - 1);
		s_nMinutes = nMinutes;
	}
}

const char *CBootMode::GetName (TMode Mode)
{
	static const char *const Names[] = { BOOT_MODES, "unknown" };		// (made from lua/bootmodes.lua)
	return Names[Mode <= Unknown ? Mode : Unknown];
}

void CBootMode::Request (TMode Mode, unsigned nMinutes)
{
	CKeptRAM::This ()->nNext = Mode < Unknown ? (Mode + 1) | nMinutes << 8 : 0;
	CKeptRAM::Seal ();
}

bool CBootMode::CanLock (void)
{
	return CKeptRAM::IsWhole () || CBootGuard::GetRAMState () != CBootGuard::RAMTriedTwice;
}

// STEPS: 1 (not known yet whether RAM lives) the trial written down, 2 a reboot, 3 what came of it written, 4 the card locked; cut after 1: the next boot tries once more, then never; retry: twice in all
// CRITICAL (transaction): a locked card that only a PC opens, or an open one that was to be locked; held by: locked only once RAM is known to last over a restart, which is how it is opened
void CBootMode::Settle (TMode Configured, unsigned nResetPin, bool bLetGo)
{
	if (s_Mode != Unknown)
	{
		return;
	}

	const bool bSeen = CKeptRAM::IsWhole () || CBootGuard::GetRAMState () == CBootGuard::RAMKept;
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
	bool bNew = CKeptRAM::IsWhole () && CBootGuard::GetRAMState () != CBootGuard::RAMKept;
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
	const bool bPin = (bLock || bLetGo) && CBootGuard::KeepResetPin (nResetPin);
	s_Mode = Configured;
	Lock (bLock && !bNew && !bPin && !CBootGuard::CardCounts ());
	CBootGuard::Commit (bLock || bLetGo);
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
