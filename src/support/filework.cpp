//
// filework.cpp
//
// See filework.h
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
#include "filework.h"
#include <stdlib.h>
#include <string.h>

static int Result (FRESULT Error)
{
	return Error == FR_OK ? 1 : -(int) Error;
}

CFileWork::CFileWork (size_t nEntrySize, TEntry *pEntry)
:	m_State (StateIdle),
	m_bInStep (false),
	m_Work (WorkUnknown),
	m_pData (0),
	m_nSize (0), m_nRoom (0), m_nAt (0),
	m_nMost (0),
	m_bBegun (false), m_bRead (false), m_bClosed (false),
	m_nResult (0),
	m_nEntrySize (nEntrySize),
	m_pEntry (pEntry)
{
	m_Path[0] = m_Other[0] = '\0';
}

CFileWork::~CFileWork (void)
{
	Drop ();
}

void CFileWork::Drop (void)
{
	if (m_State == StateRunning)
	{
		return;
	}
	free (m_pData);
	m_pData = 0;
	m_nSize = m_nRoom = 0;
	m_State = StateIdle;
}

int CFileWork::Ask (TWork Work, const char *pPath, const char *pOther, const void *pData, size_t nSize)
{
	if (m_State == StateRunning)
	{
		return 0;
	}
	Drop ();

	if (pOther == 0)
	{
		pOther = "";
	}
	const bool bTwo = Work == WorkWrite || Work == WorkReplace || Work == WorkCopy;
	const bool bData = Work == WorkWrite || Work == WorkCopy;
	if (   (unsigned) Work >= WorkUnknown || pPath == 0 || *pPath == '\0' || strlen (pPath) >= MaxPath
	    || strlen (pOther) >= MaxPath || (bTwo && *pOther == '\0') || (Work == WorkWrite && pData == 0 && nSize != 0)
	    || (Work == WorkCopy && (pData == 0 || nSize == 0 || nSize >= MaxPath)))
	{
		return -(int) FR_INVALID_NAME;
	}
	strcpy (m_Path, pPath);
	strcpy (m_Other, pOther);
	if (bData && nSize != 0)
	{
		if (!Room (Work == WorkCopy ? ReadPiece : nSize))
		{
			return -(int) FR_NOT_ENOUGH_CORE;
		}
		memcpy (m_pData, pData, nSize);
		m_nSize = nSize;
		if (Work == WorkCopy)
		{
			m_pData[nSize] = '\0';	// (its name, till it is open)
			m_nSize = 0;
		}
	}

	m_Work = Work;
	m_nMost = nSize;
	m_nAt = 0;
	m_bBegun = m_bRead = m_bClosed = false;
	m_State = StateRunning;
	return 1;
}

// So many bytes at least for the result, what there is kept
bool CFileWork::Room (size_t nSize)
{
	if (nSize <= m_nRoom)
	{
		return true;
	}
	char *p = (char *) realloc (m_pData, nSize);
	if (p == 0)
	{
		return false;
	}
	m_pData = p;
	m_nRoom = nSize;
	return true;
}

bool CFileWork::Step (void)
{
	if (m_State != StateRunning || m_bInStep)
	{
		return false;
	}
	m_bInStep = true;
	const int nResult = DoStep ();
	m_bInStep = false;
	if (nResult != 0)
	{
		m_nResult = nResult;
		m_State = StateDone;		// (last: all is the asker's now)
	}
	return true;
}

void CFileWork::Finish (void (*pYield) (void))
{
	while (m_State == StateRunning)
	{
		if (!Step ())
		{
			(*pYield) ();		// (the task is in one, and waits for the card)
		}
	}
}

// What is open is closed, and what was half written removed
int CFileWork::End (int nResult)
{
	if (m_Work == WorkList)
	{
		f_closedir (&m_Dir);
		return nResult;
	}
	const bool bWritten = m_Work == WorkWrite || m_Work == WorkCopy;
	const FRESULT Closed = f_close (&m_File);
	if (m_Work == WorkCopy)
	{
		f_close (&m_From);
		m_nSize = 0;			// (the last piece is no result)
	}
	if (bWritten && nResult == 1)
	{
		nResult = Result (Closed);
	}
	if (bWritten && nResult != 1)
	{
		(void) f_unlink (m_Other);
	}
	return nResult;
}

// FatFs then knows it, and keeps it right (md_fs_free_kb). FAT32 has it written down; where it has not, all of its FAT
// would be read, which may take half a minute, with the volume held: it stays unknown
static int CountFree (const char *pVolume)
{
	DIR Root;
	FRESULT r = f_opendir (&Root, pVolume);
	if (r != FR_OK)
	{
		return -(int) r;
	}
	const bool bLong = Root.obj.fs->fs_type == FS_FAT32;
	f_closedir (&Root);
	DWORD nClusters;
	FATFS *pFS;
	return bLong ? 1 : Result (f_getfree (pVolume, &nClusters, &pFS));
}

int CFileWork::Begin (void)
{
	FILINFO Info;
	switch (m_Work)
	{
	case WorkWrite:
		return Result (f_open (&m_File, m_Other, FA_CREATE_ALWAYS | FA_WRITE));

	case WorkCopy:
	{
		int nResult = Result (f_open (&m_From, m_pData, FA_READ));
		if (nResult != 1)
		{
			return nResult;
		}
		nResult = Result (f_open (&m_File, m_Other, FA_CREATE_ALWAYS | FA_WRITE));
		if (nResult != 1)
		{
			f_close (&m_From);
		}
		return nResult;
	}

	case WorkRead:
	{
		const int nResult = Result (f_open (&m_File, m_Path, FA_READ));
		if (nResult != 1)
		{
			return nResult;
		}
		if (f_size (&m_File) > m_nMost)
		{
			return End (ErrorLarge);
		}
		return Room ((size_t) f_size (&m_File) + 1) ? 1 : End (-(int) FR_NOT_ENOUGH_CORE);
	}

	case WorkList:
		return Result (f_opendir (&m_Dir, m_Path));

	case WorkStat:
	{
		const int nResult = Result (f_stat (m_Path, &Info));
		if (nResult != 1)
		{
			return nResult;
		}
		if (!Room (m_nEntrySize))
		{
			return -(int) FR_NOT_ENOUGH_CORE;
		}
		(*m_pEntry) (&Info, m_pData);
		m_nSize = m_nEntrySize;
		return 1;
	}

	case WorkMakeDir:	return Result (f_mkdir (m_Path));
	case WorkRemove:	return Result (f_unlink (m_Path));
	case WorkReplace:	return Result (f_replace (m_Other, m_Path));
	case WorkSpace:		return CountFree (m_Path);
	default:		return -(int) FR_INVALID_PARAMETER;
	}
}

// STEPS: 1 (WorkWrite, WorkCopy) all of it to m_Other, 2 closed, 3 m_Other in the place of m_Path (f_replace, in one); cut after 1: the old one is whole, datafile.lua's recover_dir removes the rest; retry: from 1
int CFileWork::DoStep (void)
{
	if (!m_bBegun)
	{
		m_bBegun = true;
		const int nResult = Begin ();
		const bool bMore = m_Work == WorkWrite || m_Work == WorkCopy || m_Work == WorkRead || m_Work == WorkList;
		return nResult == 1 && bMore ? 0 : nResult;
	}

	switch (m_Work)
	{
	case WorkCopy:
		// (what was read is written: the next of it, if there is any. Then as a file that is written)
		if (m_nAt == m_nSize && !m_bRead)
		{
			UINT nRead = 0;
			const FRESULT Error = f_read (&m_From, m_pData, ReadPiece, &nRead);
			if (Error != FR_OK)
			{
				return End (Result (Error));
			}
			m_nAt = 0, m_nSize = nRead;
			m_bRead = nRead < ReadPiece;	// (the end of it)
			return 0;
		}
		// fall through
	case WorkWrite:
		if (m_nAt < m_nSize)
		{
			const size_t nLeft = m_nSize - m_nAt;
			const UINT n = nLeft < WritePiece ? nLeft : WritePiece;
			UINT nWritten = 0;
			const FRESULT Error = f_write (&m_File, m_pData + m_nAt, n, &nWritten);
			if (Error != FR_OK || nWritten != n)
			{
				return End (Error != FR_OK ? Result (Error) : ErrorFull);
			}
			m_nAt += n;
			return 0;
		}
		if (!m_bClosed)
		{
			m_bClosed = true;		// (its name is what is left)
			const int nResult = End (1);
			return nResult == 1 ? 0 : nResult;
		}
		{
			const int nResult = Result (f_replace (m_Other, m_Path));
			if (nResult != 1)
			{
				(void) f_unlink (m_Other);
			}
			return nResult;
		}

	case WorkRead:
	{
		// (to its size as it was opened: nobody can write to a file that is open)
		const size_t nLeft = (size_t) f_size (&m_File) - m_nSize;
		const UINT n = nLeft < ReadPiece ? nLeft : ReadPiece;
		UINT nRead = 0;
		const FRESULT Error = n == 0 ? FR_OK : f_read (&m_File, m_pData + m_nSize, n, &nRead);
		if (Error != FR_OK)
		{
			return End (Result (Error));
		}
		m_nSize += nRead;
		return nRead == n && n != nLeft ? 0 : End (1);
	}

	default:					// WorkList
		for (unsigned i = 0; i < ListPiece; i++)
		{
			FILINFO Info;
			const FRESULT Error = f_readdir (&m_Dir, &Info);
			if (Error != FR_OK)
			{
				return End (Result (Error));	// (with those before it)
			}
			if (Info.fname[0] == '\0')
			{
				return End (1);
			}
			if (m_nSize + m_nEntrySize > m_nRoom && !Room (m_nRoom == 0 ? 32 * m_nEntrySize : 2 * m_nRoom))
			{
				return End (-(int) FR_NOT_ENOUGH_CORE);
			}
			(*m_pEntry) (&Info, m_pData + m_nSize);
			m_nSize += m_nEntrySize;
		}
		return 0;
	}
}
