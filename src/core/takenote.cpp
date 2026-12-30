//
// takenote.cpp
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
#include "takenote.h"
#include <fatfs/ff.h>
#include <circle/logger.h>
#include <string.h>

LOGMODULE ("recording");

const char CTakeNote::Name[] = "recording-unfinished.txt";

bool CTakeNote::SetVolume (const char *pPath)
{
	const char *pColon = strchr (pPath, ':');
	if (pColon == 0 || (size_t) (pColon - pPath) + 3 + sizeof Name > sizeof m_Path)
	{
		return false;
	}
	const size_t n = pColon - pPath + 1;
	memcpy (m_Path, pPath, n);
	m_Path[n] = '/';
	strcpy (m_Path + n + 1, Name);

	return true;
}

// Never over one that is there: it may be all that says which file an earlier cut left
// STEPS: 1 made, if there is none, 2 written, 3 closed; cut after 1: a note that names no file, which Mend takes away; retry: a new recording
int CTakeNote::Make (const char *pFile)
{
	FIL File;
	FRESULT r = f_open (&File, m_Path, FA_WRITE | FA_CREATE_NEW);
	if (r != FR_OK)
	{
		// (a folder of that name, or one that is read-only, is FR_DENIED, as no room is)
		FILINFO Info;
		return r == FR_EXIST || (r == FR_DENIED && f_stat (m_Path, &Info) == FR_OK) ? ErrorUnmended : -(int) r;
	}
	static const char Text[] = "\r\n(This recording is being written. If the power went, MiniDexed mends it at its next start.)\r\n";
	const UINT nPath = strlen (pFile), nText = sizeof Text - 1;
	UINT nWritten = 0, n = 0;
	r = f_write (&File, pFile, nPath, &nWritten);
	if (r == FR_OK)
	{
		r = f_write (&File, Text, nText, &n);
	}
	const FRESULT nClosed = f_close (&File);
	r = r != FR_OK ? r : nClosed;
	if (r == FR_OK && nWritten + n == nPath + nText)
	{
		return 0;
	}
	Remove ();

	return r != FR_OK ? -(int) r : ErrorRoom;	// (written in part, and no error: FatFs's way to say full)
}

int CTakeNote::Remove (void)
{
	const FRESULT r = f_unlink (m_Path);
	FILINFO Info;					// (an error after it has gone is none)
	if (r == FR_OK || r == FR_NO_FILE || f_stat (m_Path, &Info) == FR_NO_FILE)
	{
		return FR_OK;
	}
	LOGWARN ("Cannot remove %s (%d)", m_Path, (int) r);	// (a mend will, before the next take)

	return r;
}
