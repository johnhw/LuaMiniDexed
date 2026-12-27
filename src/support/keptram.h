//
// keptram.h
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
// The page of RAM that a reset leaves as it is (a power cut does not), and how the last boot ended.
//
// It is below Circle's coherent region: Circle aligns that to a megabyte after leaving one free,
// so nothing is there, and nor is the heap. In it: the next boot's mode, if one was asked for (CBootMode);
// the boot record (CBootGuard); and the black box (CBlackBox). All that is written goes out of the
// caches at once (Seal, Out): a reset loses those.
//
// Install copies what the last boot left, once, and says how that boot ended (LastEnd). The others
// read the copy, and write this boot's in place.
//
#ifndef _keptram_h
#define _keptram_h

#include "bootguard.h"
#include "blackbox.h"
#include <circle/types.h>
#include <circle/sysconfig.h>
#include <circle/memorymap.h>

class CKeptRAM
{
public:
	struct TPage
	{
		u32 nMagic;			// (with the layout's size)
		u32 nEnd;			// how it ends: Running, Hung or Closed (SetHung, Close)
		u32 nCheck;			// of the request and the record (Seal)
		u32 nNext;			// the next boot's mode, + 1; 0: no request.
						// From bit 8: its minutes (none: 0)
		u32 Unused[12];
		TBootRecord Record;
		CBlackBox::TBox Box;
	};
	static_assert (sizeof (TPage) <= PAGE_SIZE, "a page holds it all");

	static void Install (void);		// (CBootMode::Install, first of all)

	static TPage *This (void)		{ return s_pThis; }	// this boot's; 0 before Install
	static const TPage *Last (void)		{ return s_pLast; }	// what the last boot left; 0: nothing
	static bool IsWhole (void)		{ return s_bWhole; }	// ... its request and record too

	// How the last boot ended, as far as the RAM says it (CBootGuard::Begin: the card may have the
	// reason of a halt whose RAM was lost)
	static TBootEnd LastEnd (void)		{ return s_LastEnd; }

	static void Seal (void);		// the request and the record as they are now. Any context
	static void Out (const void *p, size_t nSize);
	// This boot is about to be ended by the hardware watchdog, or is not after all; and
	// it ends as it should: after which it can no more hang. Any context, any core
	static void SetHung (bool bHung);
	static void Close (void);

	static u32 Hash (const void *p, size_t nSize);		// FNV-1a

private:
	enum : u32 { Running = 0x4E4E5552, Closed = 0x45534F4C, Hung = 0x474E5548 };
	static TBootEnd FindEnd (void);

	static TPage *s_pThis;
	static TPage *s_pLast;
	static bool s_bWhole;
	static TBootEnd s_LastEnd;
};

#endif
