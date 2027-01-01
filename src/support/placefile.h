//
// placefile.h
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
// The end of every file that is written beside the one it is to replace: what Lua's jobs write (filework.cpp), and an upload
// (net/ftpworker.cpp).
//
#ifndef _placefile_h
#define _placefile_h

#include <fatfs/ff.h>

// pFile, which was written as pFrom, closed and put in the place of pTo. The volume is held for both: between the two a listing
// that removes what a cut left would take it for that. Not bGood, or an error: pFrom is removed, and pTo is as it was
// STEPS: 1 closed, 2 pFrom in the place of pTo (f_replace, in one), 3 pFrom removed if either failed; cut: the old one or the new; retry: write it again
// CRITICAL (transaction): a file lost, both the old one and the new: every save and upload ends here; held by: f_replace, one step on the card; the volume held from the close on
static inline FRESULT PlaceFile (FIL *pFile, bool bGood, const char *pFrom, const char *pTo)
{
	const int nVolume = pFile->obj.fs->ldrv;
	ff_mutex_take (nVolume);
	FRESULT nResult = f_close (pFile);
	if (nResult == FR_OK)
	{
		nResult = bGood ? f_replace (pFrom, pTo) : FR_INT_ERR;
	}
	if (nResult != FR_OK)
	{
		(void) f_unlink (pFrom);
	}
	ff_mutex_give (nVolume);
	return nResult;
}

#endif
