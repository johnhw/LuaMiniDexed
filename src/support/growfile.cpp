//
// growfile.cpp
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
#include "growfile.h"
#include <string.h>

CGrowFile::CGrowFile (void)
:	m_bOpen (false),
	m_bFull (false),
	m_nGrown (0),
	m_nSynced (0),
	m_nWritten (0),
	m_nKeep (0),
	m_nFirstRun (0),
	m_nRuns (0),
	m_nInRun (0),
	m_nLastCluster (0)
{
	m_Path[0] = '\0';
}

CGrowFile::~CGrowFile (void)
{
	Leave ();
}

FRESULT CGrowFile::Open (const char *pPath)
{
	Leave ();
	if (pPath == 0 || strlen (pPath) >= MaxPath)
	{
		return FR_INVALID_NAME;
	}
	strcpy (m_Path, pPath);
	m_bFull = false;
	m_nGrown = m_nSynced = m_nWritten = m_nKeep = 0;
	m_nFirstRun = m_nRuns = 0;
	m_nInRun = 0;
	m_nLastCluster = 0;

	FRESULT r = f_open (&m_File, pPath, FA_WRITE | FA_CREATE_ALWAYS);
	m_bOpen = r == FR_OK;

	return r;
}

int CGrowFile::Grow (void)
{
	if (!m_bOpen)
	{
		return -(int) FR_INVALID_OBJECT;
	}
	if (!CanGrow ())
	{
		return 0;
	}
	const FATFS *pFS = m_File.obj.fs;
	const uint64_t nClusterBytes = (uint64_t) pFS->csize * SectorBytes;
	DWORD nClusters = (1 << 20) / nClusterBytes < 256 ? (DWORD) ((1 << 20) / nClusterBytes) : 256;
	if (nClusters == 0) nClusters = 1;
	// (a volume may not know what it has free, FAT16 and exFAT never do: below)
	if (   pFS->free_clst <= pFS->n_fatent - 2
	    && (uint64_t) pFS->free_clst * nClusterBytes < KeepFree + nClusters * nClusterBytes)
	{
		m_bFull = true;
		return 0;
	}

	static const unsigned Most = 32;
	DWORD Runs[2 * Most];
	UINT nRuns = MaxRuns - m_nRuns < Most ? MaxRuns - m_nRuns : Most;
	FRESULT r = f_grow (&m_File, nClusters, Runs, &nRuns);
	if (r != FR_OK)
	{
		return -(int) r;
	}
	if (nRuns == 0)
	{
		m_bFull = true;
		if (pFS->fs_type == FS_EXFAT || m_nGrown + nClusterBytes <= 0xFFFFFFFF)	// (else it is FAT's longest file)
		{
			m_nKeep = KeepFree;
		}
		return 0;
	}
	for (unsigned i = 0; i < nRuns; i++)
	{
		const DWORD nFirst = Runs[2 * i], nCount = Runs[2 * i + 1];
		TRun &rLast = m_Run[(m_nFirstRun + m_nRuns - 1) % MaxRuns];
		if (m_nRuns > 0 && rLast.nFirst + rLast.nClusters == nFirst)
		{
			rLast.nClusters += nCount;
		}
		else
		{
			m_Run[(m_nFirstRun + m_nRuns) % MaxRuns] = { nFirst, nCount };
			m_nRuns++;
		}
		m_nGrown += nCount * nClusterBytes;
	}

	return 1;
}

FRESULT CGrowFile::Sync (void)
{
	if (!m_bOpen)
	{
		return FR_INVALID_OBJECT;
	}
	if (m_nSynced == m_nGrown)
	{
		return FR_OK;
	}
	FRESULT r = f_sync (&m_File);
	if (r == FR_OK)
	{
		m_nSynced = m_nGrown;
	}

	return r;
}

bool CGrowFile::Write (const void *pData, size_t nBytes)
{
	const uint64_t nRoom = m_nSynced == 0 ? m_nGrown - m_nWritten : GetRoom ();
	if (!m_bOpen || nBytes % SectorBytes != 0 || nBytes > nRoom)
	{
		return false;
	}
	const FATFS *pFS = m_File.obj.fs;
	const uint8_t *p = (const uint8_t *) pData;
	uint64_t nLeft = nBytes / SectorBytes;
	while (nLeft > 0)
	{
		if (m_nRuns == 0)
		{
			return false;
		}
		const TRun &rRun = m_Run[m_nFirstRun];
		const uint64_t nRunSectors = (uint64_t) rRun.nClusters * pFS->csize;
		const uint64_t nCount = nLeft < nRunSectors - m_nInRun ? nLeft : nRunSectors - m_nInRun;
		const LBA_t nSector = pFS->database + (LBA_t) pFS->csize * (rRun.nFirst - 2) + m_nInRun;
		if (f_write_sectors (&m_File, p, nSector, (UINT) nCount) != FR_OK)
		{
			return false;
		}
		for (uint64_t i = 0; i < nCount && m_nWritten / SectorBytes + i < StartSectors; i++)
		{
			m_nStart[m_nWritten / SectorBytes + i] = nSector + i;
		}
		m_nInRun += nCount;
		m_nLastCluster = rRun.nFirst + (DWORD) ((m_nInRun - 1) / pFS->csize);
		if (m_nInRun == nRunSectors)
		{
			m_nFirstRun = (m_nFirstRun + 1) % MaxRuns;
			m_nRuns--;
			m_nInRun = 0;
		}
		p += nCount * SectorBytes;
		m_nWritten += nCount * SectorBytes;
		nLeft -= nCount;
	}

	return true;
}

bool CGrowFile::WriteStart (const void *pData)
{
	if (!m_bOpen || m_nWritten < StartSectors * SectorBytes)
	{
		return false;
	}
	const uint8_t *p = (const uint8_t *) pData;
	for (unsigned i = 0; i < StartSectors; )
	{
		unsigned n = 1;
		while (i + n < StartSectors && m_nStart[i + n] == m_nStart[i] + n) n++;
		if (f_write_sectors (&m_File, p + i * SectorBytes, m_nStart[i], n) != FR_OK)
		{
			return false;
		}
		i += n;
	}

	return true;
}

FRESULT CGrowFile::End (uint64_t nSize)
{
	if (!m_bOpen)
	{
		return FR_INVALID_OBJECT;
	}
	FRESULT r = FR_INVALID_PARAMETER;
	if (nSize > 0 && nSize <= m_nWritten && nSize + SectorBytes > m_nWritten)
	{
		r = f_shorten (&m_File, (FSIZE_t) nSize, m_nLastCluster);
	}
	m_bOpen = false;
	const FRESULT nClosed = f_close (&m_File);
	if (r == FR_OK) r = nClosed;

	// (it is there, and so long? Of a folder's sector that FatFs could not write, for whoever came next, only that one
	// was told)
	FILINFO Info;
	if (r == FR_OK) r = f_stat (m_Path, &Info);

	return r == FR_OK && Info.fsize != nSize ? FR_DISK_ERR : r;
}

void CGrowFile::Leave (void)
{
	if (m_bOpen)
	{
		m_bOpen = false;
		f_close (&m_File);
	}
}

FRESULT CGrowFile::Remove (void)
{
	if (!m_bOpen)
	{
		return FR_OK;
	}
	Leave ();			// (what is to go need not be whole)
	return f_unlink (m_Path);
}

FRESULT CGrowFile::Cut (const char *pPath, uint64_t nSize)
{
	FIL File;
	FRESULT r = f_open (&File, pPath, FA_READ | FA_WRITE);
	if (r != FR_OK)
	{
		return r;
	}
	if (nSize > 0 && nSize < f_size (&File))
	{
		r = f_lseek (&File, (FSIZE_t) nSize);
		if (r == FR_OK)
		{
			r = f_shorten (&File, (FSIZE_t) nSize, File.clust);
		}
	}
	const FRESULT nClosed = f_close (&File);

	return r != FR_OK ? r : nClosed;
}
