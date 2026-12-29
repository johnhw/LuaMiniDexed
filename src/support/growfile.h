//
// growfile.h
//
// A large file whose end is not known as it is begun: a recording written while it is played
// (notes/recording.md). It is given clusters ahead of what is written, a few at a time (FatFs's f_grow), and
// the sectors go straight to the device, as CBulkFile's do. The order of the writes is what a power cut asks
// for: the folder has the size of what was laid out (Sync) before anything is written there, and at the end
// it has the size of the whole before the rest is freed (f_shorten). So the file is there and whole at any
// moment, with a tail that is not its own: how much is, its contents have to say (WriteStart, again and again).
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
#ifndef _growfile_h
#define _growfile_h

#include <fatfs/ff.h>
#include <stddef.h>
#include <stdint.h>

class CGrowFile
{
public:
	static const unsigned SectorBytes = 512;
	static const unsigned MaxPath = 256;
	static const unsigned MaxRuns = 512;		// laid out and not written yet
	static const unsigned StartSectors = 2;		// what WriteStart may write again
	static const uint64_t KeepFree = 4 << 20;	// bytes of the volume left to others (its MIDI file)

	CGrowFile (void);
	~CGrowFile (void);

	// A new file; one of that name is written over
	FRESULT Open (const char *pPath);
	bool IsOpen (void) const		{ return m_bOpen; }
	const char *GetPath (void) const	{ return m_Path; }

	// Some more clusters, at most 1 MB or 256 of them (two sectors of the FAT: the volume is locked no
	// longer): 1; 0 if there are to be no more (IsFull), or first some have to be written; -FRESULT
	int Grow (void);
	bool IsFull (void) const		{ return m_bFull; }
	bool CanGrow (void) const		{ return !m_bFull && m_nRuns < MaxRuns; }
	// What was laid out may be written once the folder has it
	FRESULT Sync (void);
	uint64_t GetGrown (void) const		{ return m_nGrown; }
	uint64_t GetWritten (void) const	{ return m_nWritten; }
	bool IsSynced (void) const		{ return m_nSynced == m_nGrown; }
	uint64_t GetRoom (void) const
	{
		const uint64_t n = m_nSynced - m_nWritten;
		return n > m_nKeep ? n - m_nKeep : 0;
	}

	// The next nBytes, whole sectors, within GetRoom. (Before the first Sync, within what was laid out: the
	// start of a file is to be right before the folder says that there is one)
	bool Write (const void *pData, size_t nBytes);
	// The file's first StartSectors again
	bool WriteStart (const void *pData);

	// It ends after nSize bytes, in the last sector written. Closed, also if that fails
	// STEPS: 1 the clusters past its end given back, 2 the folder has its size; cut after 1: the size of the last Sync; retry: none, the file is closed
	FRESULT End (uint64_t nSize);
	// Closed as it is (the device has gone, or takes no more)
	void Leave (void);
	// Closed and removed, if it is open. An error: it may be there still
	FRESULT Remove (void);

	// A file that a power cut left as it was laid out, cut to nSize
	static FRESULT Cut (const char *pPath, uint64_t nSize);

private:
	FIL m_File;
	bool m_bOpen;
	bool m_bFull;
	char m_Path[MaxPath];
	uint64_t m_nGrown;		// bytes laid out,
	uint64_t m_nSynced;		// of which the folder knows,
	uint64_t m_nWritten;		// and written
	uint64_t m_nKeep;		// of what was laid out, given back at the end (KeepFree)

	// What was laid out and not written, a ring: the first run's first m_nInRun sectors are written
	struct TRun { DWORD nFirst, nClusters; };
	TRun m_Run[MaxRuns];
	unsigned m_nFirstRun, m_nRuns;
	uint64_t m_nInRun;
	DWORD m_nLastCluster;		// the last written
	LBA_t m_nStart[StartSectors];
};

#endif
