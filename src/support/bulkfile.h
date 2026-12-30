//
// bulkfile.h
//
// A large file written fast (notes/recording.md, step 1's measurements):
// its whole size reserved when it is created (f_lseek past the end, a step
// at a time, in one piece where f_expand finds one), its runs of clusters
// mapped (FatFs's fast seek), then written a run at a time straight to the
// device with f_write_sectors. f_write stops each write at a cluster's end,
// which on a card with small clusters is a write a sector (0.4 MB/s
// against 12-15). If the map does not fit (a very fragmented volume),
// f_write it is.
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
#ifndef _bulkfile_h
#define _bulkfile_h

#include "runwriter.h"
#include <fatfs/ff.h>

class CBulkFile : public CRunWriter
{
public:
	static const unsigned MapEntries = 65536;	// 256 KB: 32767 runs (a heap bucket's size)
	static const unsigned MaxPath = 256;

	CBulkFile (void);
	~CBulkFile (void);

	// Creates pPath (replacing one there), to be nBytes long. FR_OK, or why
	// not: FR_DENIED if the volume has not the room (no file is left).
	// Its space is then reserved by Reserve, a step a call, before writing
	FRESULT Open (const char *pPath, uint64_t nBytes);
	int Reserve (void);			// 1 ready, 0 more, else -FRESULT
	bool IsReady (void) const		{ return m_bOpen && m_Phase == PhaseReady; }
	uint64_t GetReserved (void) const	{ return m_nReserved; }

	// In order from the start, whole sectors (the last padded past the
	// file's end)
	bool Write (const void *pData, size_t nBytes);

	// The folder told how long it is, as it goes on (its space reserved, and what is there already written)
	FRESULT Sync (void);
	// Whole sectors over its start, one after the other; Write goes on where it was
	bool WriteStart (const void *pData, size_t nBytes);

	// The directory entry written, the file closed
	FRESULT Close (void);
	// The file closed and removed (a save given up). An error: it may be there still
	FRESULT Abort (void);

	// The file's path, open or not ("" before the first)
	const char *GetPath (void) const	{ return m_Path; }

	// How it is written: straight to the device (the runs it has), or with
	// f_write (0 runs)
	unsigned GetRuns (void) const		{ return m_nRuns; }

private:
	bool NextRun (uint64_t *pSector, uint64_t *pSectors);
	bool WriteSectors (uint64_t nSector, const void *pData, unsigned nCount);

private:
	FIL m_File;
	bool m_bOpen;
	char m_Path[MaxPath];
	DWORD *m_pMap;			// FatFs's map: its length, then (clusters, first) pairs, 0
	unsigned m_nRuns;
	unsigned m_nNextRun;		// the map's pair that comes next
	uint64_t m_nTarget;		// the file's size
	uint64_t m_nReserved;		// its space so far
	enum TPhase { PhaseFind, PhaseChain, PhaseReady } m_Phase;
	static const uint64_t ReserveStep = 1 << 20;	// of the chain: 1 MB a step
	static const unsigned MaxFindSectors = 16384;	// of a FAT one run is looked for in (about 4 s)
};

#endif
