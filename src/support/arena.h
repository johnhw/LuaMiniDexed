//
// arena.h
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
#ifndef _arena_h
#define _arena_h

#include <stddef.h>
#include <stdint.h>

// Large blocks (samples, a recording) out of one region of memory: a block given back is
// joined to the free ones beside it and used again, which Circle's heap does not do
// above its largest bucket. What is where is kept apart from the memory, so a program
// that writes past a block cannot spoil it. Core 0 only, not from an interrupt.
//
// The kernel has one (Large), taken from the heap as it starts (CKernel): what is in it
// never takes memory from the rest (Lua, the synth, the network), nor the rest from it.
// So a recording or a sound that does not fit is refused, and nothing else is the worse
// (notes/memory.md).
class CArena
{
public:
	static const unsigned MaxBlocks = 512;		// free ones too
	static const size_t Page = 4096;		// a block starts and ends at one

	static CArena &Large (void);

	void Setup (void *pBase, size_t nBytes);

	// The smallest free block that will do, or 0: no memory, or too many blocks
	void *Allocate (size_t nBytes);
	// False if it is not a block of this arena's
	bool Free (void *p);
	bool Has (const void *p) const	{ return (const uint8_t *) p >= m_pBase && (const uint8_t *) p < m_pBase + m_nBytes; }

	// The list of blocks is whole: they follow one another from the start of the memory to its
	// end. Looked at before every change: if it is not (something wrote over it), no memory is
	// given or taken back any more, and what there is stays as it is
	bool IsSound (void) const;

	size_t GetSize (void) const	{ return m_nBytes; }
	size_t GetFree (void) const;
	size_t GetLargest (void) const;			// the largest block there can be now

private:
	void Join (unsigned i);
	struct TBlock { size_t nAt, nBytes, nUsed; };
	uint8_t *m_pBase = 0;
	size_t m_nBytes = 0;
	TBlock m_Block[MaxBlocks];			// in the order of the memory, all of it
	unsigned m_nBlocks = 0;
};

#endif
