//
// bulkfile.cpp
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
#include "bulkfile.h"
#include <fatfs/diskio.h>
#include <string.h>

CBulkFile::CBulkFile (void)
:	m_bOpen (false),
	m_pMap (0),
	m_nRuns (0),
	m_nNextRun (0),
	m_nContiguous (0),
	m_nContiguousSectors (0)
{
	m_Path[0] = '\0';
}

CBulkFile::~CBulkFile (void)
{
	Abort ();
	delete [] m_pMap;
	m_pMap = 0;
}

FRESULT CBulkFile::Open (const char *pPath, uint64_t nBytes)
{
	Abort ();
	if (pPath == 0 || strlen (pPath) >= MaxPath)
	{
		return FR_INVALID_NAME;
	}
	strcpy (m_Path, pPath);
	m_nRuns = 0;
	m_nNextRun = 0;
	m_nContiguous = m_nContiguousSectors = 0;
	Rewind ();

	// The room first: a file that cannot be finished is not begun
	char Volume[16] = "SD:";
	const char *pColon = strchr (pPath, ':');
	if (pColon != 0 && (size_t) (pColon - pPath) < sizeof Volume - 1)
	{
		memcpy (Volume, pPath, pColon - pPath + 1);
		Volume[pColon - pPath + 1] = '\0';
	}
	DWORD nFree;
	FATFS *pFS;
	FRESULT r = f_getfree (Volume, &nFree, &pFS);
	if (r != FR_OK)
	{
		return r;
	}
	uint64_t nClusterBytes = (uint64_t) pFS->csize * SectorBytes;
	// (the clusters, and one more for the folder's entry if it grows)
	if ((nBytes + nClusterBytes - 1) / nClusterBytes + 1 > nFree)
	{
		return FR_DENIED;
	}

	r = f_open (&m_File, pPath, FA_WRITE | FA_CREATE_ALWAYS);
	if (r != FR_OK)
	{
		return r;
	}
	m_bOpen = true;

	// One piece if the volume has it (quicker to find than a chain is to
	// make: each cluster of a chain is a FAT entry written)
	if (nBytes > 0 && f_expand (&m_File, (FSIZE_t) nBytes, 1) == FR_OK)
	{
		m_nContiguous = pFS->database + (uint64_t) pFS->csize * (m_File.obj.sclust - 2);
		m_nContiguousSectors = (nBytes + SectorBytes - 1) / SectorBytes;
		m_nRuns = 1;

		return FR_OK;
	}

	// Else a chain, and its map
	r = f_lseek (&m_File, (FSIZE_t) nBytes);
	if (r != FR_OK || f_tell (&m_File) != nBytes)
	{
		Abort ();
		return r != FR_OK ? r : FR_DENIED;
	}
	if (m_pMap == 0)
	{
		m_pMap = new DWORD[MapEntries];
	}
	if (m_pMap != 0)
	{
		m_pMap[0] = MapEntries;
		m_File.cltbl = m_pMap;
		r = f_lseek (&m_File, CREATE_LINKMAP);
		m_File.cltbl = 0;		// (FatFs's own seeks: by the chain)
		if (r == FR_OK)
		{
			m_nRuns = (m_pMap[0] - 2) / 2;
		}
	}
	// (no map: written with f_write, from the start)
	r = f_lseek (&m_File, 0);
	if (r != FR_OK)
	{
		Abort ();
		return r;
	}

	return FR_OK;
}

bool CBulkFile::Write (const void *pData, size_t nBytes)
{
	if (!m_bOpen)
	{
		return false;
	}
	if (m_nRuns > 0)
	{
		return CRunWriter::Write (pData, nBytes);
	}

	// f_write, to the file's end (its size is set: a padded last write
	// is cut there)
	FSIZE_t nSize = f_size (&m_File);
	FSIZE_t nAt = f_tell (&m_File);
	if (nAt + nBytes > nSize)
	{
		nBytes = (size_t) (nSize - nAt);
	}
	UINT nWritten;
	return    f_write (&m_File, pData, (UINT) nBytes, &nWritten) == FR_OK
	       && nWritten == nBytes;
}

FRESULT CBulkFile::Close (void)
{
	if (!m_bOpen)
	{
		return FR_INVALID_OBJECT;
	}
	m_bOpen = false;
	if (m_nRuns > 0)
	{
		disk_ioctl (m_File.obj.fs->pdrv, CTRL_SYNC, 0);
	}
	FRESULT r = f_sync (&m_File);
	FRESULT r2 = f_close (&m_File);

	return r != FR_OK ? r : r2;
}

void CBulkFile::Abort (void)
{
	if (!m_bOpen)
	{
		return;
	}
	m_bOpen = false;
	f_close (&m_File);
	f_unlink (m_Path);
}

bool CBulkFile::NextRun (uint64_t *pSector, uint64_t *pSectors)
{
	FATFS *pFS = m_File.obj.fs;
	if (m_nContiguousSectors != 0)
	{
		if (m_nNextRun > 0)
		{
			return false;
		}
		m_nNextRun = 1;
		*pSector = m_nContiguous;
		*pSectors = m_nContiguousSectors;

		return true;
	}
	if (m_pMap == 0 || m_nNextRun >= m_nRuns)
	{
		return false;
	}
	DWORD nClusters = m_pMap[1 + 2 * m_nNextRun];
	DWORD nFirst = m_pMap[2 + 2 * m_nNextRun];
	m_nNextRun++;
	*pSector = pFS->database + (uint64_t) pFS->csize * (nFirst - 2);
	*pSectors = (uint64_t) pFS->csize * nClusters;

	return true;
}

bool CBulkFile::WriteSectors (uint64_t nSector, const void *pData, unsigned nCount)
{
	// (through diskio's sector cache, which takes the new contents)
	return disk_write (m_File.obj.fs->pdrv, (const BYTE *) pData, (LBA_t) nSector, nCount) == RES_OK;
}
