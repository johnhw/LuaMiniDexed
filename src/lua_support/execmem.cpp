//
// execmem.cpp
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
#include "execmem.h"
#include <circle/logger.h>
#include <circle/synchronize.h>
#include <circle/types.h>
#include <assert.h>
#include <string.h>

#if AARCH == 64
#include <circle/armv8mmu.h>
#endif

LOGMODULE ("execmem");

unsigned char *CExecutableMemory::s_pPool = 0;
size_t CExecutableMemory::s_nPoolSize = 0;
unsigned CExecutableMemory::s_nBlocks = 0;
unsigned CExecutableMemory::s_nUsedBlocks = 0;
unsigned char *CExecutableMemory::s_pBlockUsed = 0;

bool CExecutableMemory::Initialize (size_t nPoolSize)
{
	assert (s_pPool == 0);

#if AARCH == 64
	const size_t PageSize = ARMV8MMU_LEVEL3_PAGE_SIZE;

	nPoolSize = (nPoolSize + PageSize-1) & ~(PageSize-1);

	// The pool is never freed. It is allocated early, so it is placed low in
	// the heap, close to the kernel code: LuaJIT's machine code must be
	// within branch range (+/-128 MB) of its interpreter.
	unsigned char *pMemory = new unsigned char[nPoolSize + PageSize];
	if (pMemory == 0)
	{
		LOGERR ("Cannot allocate %u KB", (unsigned) (nPoolSize / 1024));

		return false;
	}

	unsigned char *pPool =
		(unsigned char *) (((uintptr) pMemory + PageSize-1) & ~(uintptr) (PageSize-1));

	if (!MakeExecutable (pPool, nPoolSize))
	{
		delete [] pMemory;

		return false;
	}

	s_nBlocks = nPoolSize / BlockSize;
	s_pBlockUsed = new unsigned char[s_nBlocks];
	assert (s_pBlockUsed != 0);
	memset (s_pBlockUsed, 0, s_nBlocks);

	s_pPool = pPool;
	s_nPoolSize = nPoolSize;

	LOGNOTE ("%u KB at %p", (unsigned) (nPoolSize / 1024), pPool);

	return true;
#else
	LOGNOTE ("Not supported on this architecture");

	return false;
#endif
}

// First fit over blocks of BlockSize
void *CExecutableMemory::Alloc (size_t nSize)
{
	if (s_pPool == 0 || nSize == 0)
	{
		return 0;
	}

	unsigned nNeeded = (nSize + BlockSize-1) / BlockSize;

	unsigned nRun = 0;
	for (unsigned i = 0; i < s_nBlocks; i++)
	{
		nRun = s_pBlockUsed[i] ? 0 : nRun + 1;

		if (nRun == nNeeded)
		{
			unsigned nFirst = i + 1 - nNeeded;
			memset (s_pBlockUsed + nFirst, 1, nNeeded);
			s_nUsedBlocks += nNeeded;

			return s_pPool + nFirst * BlockSize;
		}
	}

	return 0;
}

void CExecutableMemory::Free (void *pMemory, size_t nSize)
{
	if (pMemory == 0)
	{
		return;
	}

	unsigned char *p = (unsigned char *) pMemory;
	assert (p >= s_pPool && p + nSize <= s_pPool + s_nPoolSize);

	unsigned nFirst = (p - s_pPool) / BlockSize;
	unsigned nCount = (nSize + BlockSize-1) / BlockSize;

	memset (s_pBlockUsed + nFirst, 0, nCount);
	assert (s_nUsedBlocks >= nCount);
	s_nUsedBlocks -= nCount;
}

#if AARCH == 64

// Clears PXN in the level 3 page descriptors covering the given range.
// Circle uses an identity mapping with 64 KB pages: TTBR0_EL1 points to a
// level 2 table (512 MB per entry), whose entries point to level 3 tables.
bool CExecutableMemory::MakeExecutable (void *pStart, size_t nSize)
{
	u64 nTTBR0;
	asm volatile ("mrs %0, ttbr0_el1" : "=r" (nTTBR0));

	TARMV8MMU_LEVEL2_DESCRIPTOR *pLevel2 =
		(TARMV8MMU_LEVEL2_DESCRIPTOR *) (uintptr) (nTTBR0 & 0x0000FFFFFFFFFFFEULL);

	for (uintptr nAddress = (uintptr) pStart;
	     nAddress < (uintptr) pStart + nSize;
	     nAddress += ARMV8MMU_LEVEL3_PAGE_SIZE)
	{
		TARMV8MMU_LEVEL2_DESCRIPTOR *pDesc2 =
			&pLevel2[nAddress / ARMV8MMU_LEVEL2_BLOCK_SIZE];
		if (pDesc2->Table.Value11 != 3)
		{
			LOGERR ("No level 3 table for %p", (void *) nAddress);

			return false;
		}

		TARMV8MMU_LEVEL3_DESCRIPTOR *pLevel3 = (TARMV8MMU_LEVEL3_DESCRIPTOR *)
			ARMV8MMUL2TABLEPTR ((uintptr) pDesc2->Table.TableAddress);

		TARMV8MMU_LEVEL3_PAGE_DESCRIPTOR *pPage =
			&pLevel3[(nAddress / ARMV8MMU_LEVEL3_PAGE_SIZE) % ARMV8MMU_TABLE_ENTRIES].Page;
		assert (pPage->Value11 == 3);
		assert (pPage->OutputAddress == ARMV8MMUL3PAGEADDR (nAddress));

		pPage->PXN = 0;

		// make the change visible to the table walker
		asm volatile ("dc cvac, %0" : : "r" (pPage) : "memory");
	}

	// invalidate the TLBs of all cores
	DataSyncBarrier ();
	asm volatile ("tlbi vmalle1is" : : : "memory");
	DataSyncBarrier ();
	InstructionSyncBarrier ();

	return true;
}

#else

bool CExecutableMemory::MakeExecutable (void *pStart, size_t nSize)
{
	return false;
}

#endif

// Hooks for LuaJIT (built with LUAJIT_MCODE_EXTERNAL, see LuaJIT.mk)
extern "C" void *lj_mcode_ext_alloc (size_t sz)
{
	return CExecutableMemory::Alloc (sz);
}

extern "C" void lj_mcode_ext_free (void *p, size_t sz)
{
	CExecutableMemory::Free (p, sz);
}

// Around LuaJIT's change of its dispatch table: the watchdog's interrupt sets a hook, which changes it too
// (luaengine.cpp, SetHookSafely)
// SHARED: LuaJIT's dispatch table and its hooks: the main loop and the watchdog's interrupt change them; guard: irq off
extern "C" void lj_dispatch_ext_lock (void)	{ EnterCritical (IRQ_LEVEL); }
extern "C" void lj_dispatch_ext_unlock (void)	{ LeaveCritical (); }
