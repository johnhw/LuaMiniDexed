//
// execmem.h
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
#ifndef _execmem_h
#define _execmem_h

#include <stddef.h>

// A pool of executable (read/write/execute) memory, for machine code
// generated at runtime: LuaJIT's JIT traces and FFI callbacks.
//
// Circle maps all memory above the kernel code (_etext) as non-executable.
// Initialize() allocates the pool from the heap and clears the "privileged
// execute never" bit in its page table entries. Only AArch64 is supported;
// elsewhere Initialize() returns false and Alloc() returns 0.
//
// Must be used from core 0 only.
class CExecutableMemory
{
public:
	// nPoolSize is rounded up to whole pages (64 KB on AArch64)
	static bool Initialize (size_t nPoolSize);

	static bool IsAvailable (void)		{ return s_pPool != 0; }
	static size_t GetPoolSize (void)	{ return s_nPoolSize; }
	static size_t GetUsed (void)		{ return s_nUsedBlocks * BlockSize; }

	// Returns 0 if not enough memory is available
	static void *Alloc (size_t nSize);
	static void Free (void *pMemory, size_t nSize);

private:
	static bool MakeExecutable (void *pStart, size_t nSize);

	static const size_t BlockSize = 4096;	// allocation granularity

	static unsigned char *s_pPool;
	static size_t s_nPoolSize;
	static unsigned s_nBlocks;
	static unsigned s_nUsedBlocks;
	static unsigned char *s_pBlockUsed;	// one entry per block
};

#endif
