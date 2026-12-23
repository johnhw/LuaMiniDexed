//
// runwriter.h
//
// Whole sectors written in order across a file's runs of contiguous
// sectors (notes/recording.md): each write goes straight to the device in
// as few calls as the runs allow. The runs and the device are a subclass's
// (CBulkFile: FatFs's; the host test's: arrays), so the splitting is
// tested apart from FatFs.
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
#ifndef _runwriter_h
#define _runwriter_h

#include "wavsave.h"
#include <stddef.h>
#include <stdint.h>

class CRunWriter : public CRecordSink
{
public:
	static const unsigned SectorBytes = 512;

	CRunWriter (void) : m_nRunSector (0), m_nRunLeft (0), m_nSectorsDone (0) {}

	// nBytes: a multiple of SectorBytes; false if it is not, if the runs
	// end first, or if the device fails
	bool Write (const void *pData, size_t nBytes)
	{
		if (nBytes % SectorBytes != 0)
		{
			return false;
		}
		const uint8_t *p = (const uint8_t *) pData;
		uint64_t nLeft = nBytes / SectorBytes;
		while (nLeft > 0)
		{
			if (m_nRunLeft == 0 && !NextRun (&m_nRunSector, &m_nRunLeft))
			{
				return false;
			}
			if (m_nRunLeft == 0)
			{
				continue;		// (an empty run)
			}
			uint64_t nCount = nLeft < m_nRunLeft ? nLeft : m_nRunLeft;
			if (!WriteSectors (m_nRunSector, p, (unsigned) nCount))
			{
				return false;
			}
			p += nCount * SectorBytes;
			nLeft -= nCount;
			m_nRunSector += nCount;
			m_nRunLeft -= nCount;
			m_nSectorsDone += nCount;
		}

		return true;
	}

	uint64_t GetSectorsDone (void) const	{ return m_nSectorsDone; }

protected:
	// From the first run again
	void Rewind (void)
	{
		m_nRunSector = m_nRunLeft = m_nSectorsDone = 0;
	}

	// The next run: its first sector and its length in sectors; false if
	// there is none
	virtual bool NextRun (uint64_t *pSector, uint64_t *pSectors) = 0;
	virtual bool WriteSectors (uint64_t nSector, const void *pData, unsigned nCount) = 0;

private:
	uint64_t m_nRunSector;
	uint64_t m_nRunLeft;
	uint64_t m_nSectorsDone;
};

#endif
