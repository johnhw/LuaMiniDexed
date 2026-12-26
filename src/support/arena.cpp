//
// arena.cpp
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
#include "arena.h"
#include <string.h>

CArena &CArena::Large (void)
{
	static CArena s_Large;
	return s_Large;
}

void CArena::Setup (void *pBase, size_t nBytes)
{
	const size_t nSkip = (Page - (uintptr_t) pBase % Page) % Page;
	m_nBytes = pBase != 0 && nBytes > nSkip ? (nBytes - nSkip) / Page * Page : 0;
	m_pBase = pBase != 0 ? (uint8_t *) pBase + nSkip : 0;
	m_nBlocks = m_nBytes > 0 ? 1 : 0;
	m_Block[0] = { 0, m_nBytes, 0 };
}

bool CArena::IsSound (void) const
{
	if (m_nBlocks > MaxBlocks) return false;
	size_t nAt = 0;
	for (unsigned i = 0; i < m_nBlocks; i++)
	{
		const TBlock &rB = m_Block[i];
		if (rB.nAt != nAt || rB.nBytes == 0 || rB.nUsed > 1 || rB.nBytes % Page != 0 || rB.nBytes > m_nBytes - nAt) return false;
		nAt += rB.nBytes;
	}
	return nAt == m_nBytes;
}

void *CArena::Allocate (size_t nBytes)
{
	if (nBytes == 0 || nBytes > m_nBytes || !IsSound ()) return 0;
	nBytes = (nBytes + Page - 1) / Page * Page;
	TBlock *pBest = 0;
	for (unsigned i = 0; i < m_nBlocks; i++)
	{
		TBlock &rB = m_Block[i];
		if (!rB.nUsed && rB.nBytes >= nBytes && (pBest == 0 || rB.nBytes < pBest->nBytes)) pBest = &rB;
	}
	if (pBest == 0) return 0;
	if (pBest->nBytes > nBytes)			// (the rest: a free block after it)
	{
		if (m_nBlocks == MaxBlocks) return 0;
		memmove (pBest + 1, pBest, (m_Block + m_nBlocks - pBest) * sizeof *pBest);
		m_nBlocks++;
		pBest[1].nAt += nBytes;
		pBest[1].nBytes -= nBytes;
		pBest->nBytes = nBytes;
	}
	pBest->nUsed = 1;
	return m_pBase + pBest->nAt;
}

bool CArena::Free (void *p)
{
	if (!Has (p) || !IsSound ()) return false;
	const size_t nAt = (uint8_t *) p - m_pBase;
	for (unsigned i = 0; i < m_nBlocks; i++)
	{
		if (m_Block[i].nAt != nAt) continue;
		if (!m_Block[i].nUsed) return false;
		m_Block[i].nUsed = 0;
		if (i + 1 < m_nBlocks && !m_Block[i + 1].nUsed) Join (i);
		if (i > 0 && !m_Block[i - 1].nUsed) Join (i - 1);
		return true;
	}
	return false;
}

// Free block i and the free one after it, as one
void CArena::Join (unsigned i)
{
	m_Block[i].nBytes += m_Block[i + 1].nBytes;
	memmove (&m_Block[i + 1], &m_Block[i + 2], (m_nBlocks - i - 2) * sizeof m_Block[0]);
	m_nBlocks--;
}

size_t CArena::GetFree (void) const
{
	size_t n = 0;
	for (unsigned i = 0; i < m_nBlocks; i++) if (!m_Block[i].nUsed) n += m_Block[i].nBytes;
	return n;
}

size_t CArena::GetLargest (void) const
{
	size_t n = 0;
	for (unsigned i = 0; i < m_nBlocks; i++) if (!m_Block[i].nUsed && m_Block[i].nBytes > n) n = m_Block[i].nBytes;
	return m_nBlocks < MaxBlocks ? n : 0;
}
