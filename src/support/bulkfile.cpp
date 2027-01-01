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
#include <string.h>
#include <new>

CBulkFile::CBulkFile (void)
:	m_bOpen (false),
	m_pMap (0),
	m_nRuns (0),
	m_nNextRun (0),
	m_nTarget (0),
	m_nReserved (0),
	m_Phase (PhaseReady)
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
	Rewind ();

	FRESULT r = f_open (&m_File, pPath, FA_WRITE | FA_CREATE_ALWAYS);
	if (r != FR_OK)
	{
		return r;
	}
	m_bOpen = true;

	// The room: a file that cannot be finished is not begun. (If the volume
	// does not know its free clusters, as some are formatted, f_getfree would
	// read its whole FAT at once, 10 s on a large drive: Reserve finds out
	// then.)
	const FATFS *pFS = m_File.obj.fs;
	uint64_t nClusterBytes = (uint64_t) pFS->csize * SectorBytes;
	// (the clusters, and one more for the folder's entry if it grows)
	if (   pFS->free_clst <= pFS->n_fatent - 2
	    && (nBytes + nClusterBytes - 1) / nClusterBytes + 1 > pFS->free_clst)
	{
		Abort ();
		return FR_DENIED;
	}
	m_nTarget = nBytes;
	m_nReserved = 0;
	m_Phase = nBytes > 0 ? PhaseFind : PhaseReady;

	return FR_OK;
}

// A step of reserving the file's space (Open's caller calls it until the
// file is ready, between other work: on a volume of small clusters each
// cluster of a chain is a FAT entry written, 64 MB in about 7 s): 1 ready,
// 0 more to do, else -FRESULT (the file aborted)
int CBulkFile::Reserve (void)
{
	if (!m_bOpen)
	{
		return -(int) FR_INVALID_OBJECT;
	}
	FRESULT r;
	switch (m_Phase)
	{
	case PhaseReady:
		return 1;

	case PhaseFind:
		// One run if the volume has it: only found (the 0), the chain
		// below then begins there. (None, or an error: the chain as it
		// comes, and it tells.) f_expand would make the whole chain at
		// once: seconds, with small clusters. Not looked for in a very
		// large FAT, which it might read to its end in this one step
		if (m_File.obj.fs->fs_type == FS_EXFAT || m_File.obj.fs->fsize <= MaxFindSectors)
		{
			(void) f_expand (&m_File, (FSIZE_t) m_nTarget, 0);
		}
		m_Phase = PhaseChain;

		return 0;

	case PhaseChain:
		{
			uint64_t nTo = m_nReserved + ReserveStep < m_nTarget ? m_nReserved + ReserveStep : m_nTarget;
			r = f_lseek (&m_File, (FSIZE_t) nTo);
			if (r != FR_OK || f_tell (&m_File) != nTo)
			{
				Abort ();
				return -(int) (r != FR_OK ? r : FR_DENIED);
			}
			m_nReserved = nTo;
			if (nTo < m_nTarget)
			{
				return 0;
			}
		}
		// and its map
		if (m_pMap == 0)
		{
			m_pMap = new (std::nothrow) DWORD[MapEntries];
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
			return -(int) r;
		}
		m_Phase = PhaseReady;

		return 1;
	}

	return -(int) FR_INT_ERR;
}

bool CBulkFile::Write (const void *pData, size_t nBytes)
{
	if (!m_bOpen || m_Phase != PhaseReady)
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

FRESULT CBulkFile::Sync (void)
{
	return m_bOpen ? f_sync (&m_File) : FR_INVALID_OBJECT;
}

bool CBulkFile::WriteStart (const void *pData, size_t nBytes)
{
	if (!m_bOpen || m_Phase != PhaseReady || nBytes % SectorBytes != 0)
	{
		return false;
	}
	if (m_nRuns == 0)
	{
		const FSIZE_t nAt = f_tell (&m_File);
		UINT nWritten = 0;
		return    f_lseek (&m_File, 0) == FR_OK
		       && f_write (&m_File, pData, (UINT) nBytes, &nWritten) == FR_OK && nWritten == nBytes
		       && f_lseek (&m_File, nAt) == FR_OK && f_sync (&m_File) == FR_OK;
	}
	const FATFS *pFS = m_File.obj.fs;
	unsigned nRun = 0;
	uint64_t nBefore = 0;			// (sectors in the runs before it)
	for (size_t n = 0; n < nBytes / SectorBytes; n++)
	{
		while (n - nBefore >= (uint64_t) pFS->csize * m_pMap[1 + 2 * nRun])
		{
			nBefore += (uint64_t) pFS->csize * m_pMap[1 + 2 * nRun];
			if (++nRun >= m_nRuns)
			{
				return false;
			}
		}
		const uint64_t nFirst = pFS->database + (uint64_t) pFS->csize * (m_pMap[2 + 2 * nRun] - 2);
		if (!WriteSectors (nFirst + n - nBefore, (const uint8_t *) pData + n * SectorBytes, 1))
		{
			return false;
		}
	}

	return true;
}

FRESULT CBulkFile::Close (void)
{
	if (!m_bOpen)
	{
		return FR_INVALID_OBJECT;
	}
	m_bOpen = false;

	return f_close (&m_File);		// (it syncs the volume: the space reserved changed the file)
}

FRESULT CBulkFile::Abort (void)
{
	if (!m_bOpen)
	{
		return FR_OK;
	}
	m_bOpen = false;
	f_close (&m_File);
	const FRESULT r = f_unlink (m_Path);

	return r == FR_NO_FILE ? FR_OK : r;
}

bool CBulkFile::NextRun (uint64_t *pSector, uint64_t *pSectors)
{
	if (m_pMap == 0 || m_nNextRun >= m_nRuns)
	{
		return false;
	}
	FATFS *pFS = m_File.obj.fs;
	DWORD nClusters = m_pMap[1 + 2 * m_nNextRun];
	DWORD nFirst = m_pMap[2 + 2 * m_nNextRun];
	m_nNextRun++;
	*pSector = pFS->database + (uint64_t) pFS->csize * (nFirst - 2);
	*pSectors = (uint64_t) pFS->csize * nClusters;

	return true;
}

// CRITICAL (hardware): a wrong sector is another file's; held by: sectors of the file's own runs only (NextRun)
bool CBulkFile::WriteSectors (uint64_t nSector, const void *pData, unsigned nCount)
{
	// (through diskio's sector cache, which takes the new contents; under the
	// volume's lock: another task's transfer, FTP's, may be running)
	return f_write_sectors (&m_File, pData, (LBA_t) nSector, nCount) == FR_OK;
}
