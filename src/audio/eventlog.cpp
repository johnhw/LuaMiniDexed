//
// eventlog.cpp
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2026  The MiniDexed Team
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
#include "eventlog.h"
#include <new>

CEventLog::CEventLog (void)
:	m_pEvents (0),
	m_nCapacity (0),
	m_nTotal (0),
	m_bOn (false)
{
}

CEventLog::~CEventLog (void)
{
	delete [] m_pEvents;
}

bool CEventLog::SetCapacity (size_t nEvents)
{
	m_bOn = false;
	m_nTotal = 0;
	if (nEvents <= m_nCapacity)
	{
		return m_pEvents != 0 || nEvents == 0;
	}
	TLoggedEvent *pNew = new (std::nothrow) TLoggedEvent[nEvents];
	if (pNew == 0)
	{
		return false;
	}
	delete [] m_pEvents;
	m_pEvents = pNew;
	m_nCapacity = nEvents;
	return true;
}

void CEventLog::Start (void)
{
	m_nTotal = 0;
	m_bOn = m_pEvents != 0;
}

void CEventLog::Add (double fFrame, unsigned nKind, unsigned nTG, unsigned nA, int nB)
{
	if (!m_bOn)
	{
		return;
	}
	TLoggedEvent &E = m_pEvents[m_nTotal % m_nCapacity];
	E.fFrame = fFrame;
	E.nKind = (uint8_t) nKind;
	E.nTG = (uint8_t) nTG;
	E.nA = (uint8_t) nA;
	E.nPad = 0;
	E.nB = nB;
	m_nTotal++;
}

size_t CEventLog::GetCount (void) const
{
	return m_nTotal < m_nCapacity ? (size_t) m_nTotal : m_nCapacity;
}

size_t CEventLog::Read (TLoggedEvent *pOut, size_t nMax) const
{
	size_t nCount = GetCount ();
	if (nCount > nMax)
	{
		nCount = nMax;
	}
	uint64_t nFirst = m_nTotal - GetCount ();
	for (size_t i = 0; i < nCount; i++)
	{
		pOut[i] = m_pEvents[(nFirst + i) % m_nCapacity];
	}
	return nCount;
}
