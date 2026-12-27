//
// ramcard.h
//
// The SD card in RAM (boot.sdram; notes/design.md, The card in RAM): what matters of the card is read as
// MiniDexed starts, and from then on no command goes to it. All that uses files goes on as before, as this is
// below FatFs: diskio.cpp asks here first. It costs nothing while it is off but a test of the state.
//
//   Off       the card is used as ever
//   Loading   from Begin: lua/sdram.lua names the folders and files (Hold), and each step reads some sectors. The
//             card is used still: reads are its, and what is written goes to it (if boot.mode lets it) and here
//   On        from LetGo: reads and writes are here. A sector that was not read, of a file left out, is an
//             error; one of a cluster that was free reads as zeros
//
// Sync writes to the card what has changed, in one step for whoever switches the power off meanwhile: what
// goes over something of the card's (the FAT, folders, a file changed where it is) is first written to a free
// place, the journal, then named in SD:/data/sync.dat, then written where it belongs. A start that finds a
// journal named finishes the work (Finish). So the card is as before the sync, or as after it.
//
// Core 0 only, no interrupt. The memory is CArena::Large's.
//
// This file is part of MiniDexed (GPL v3 or later).
//
#ifndef _ramcard_h
#define _ramcard_h

#include <fatfs/ff.h>
#include <stdint.h>

class CRAMCard
{
public:
	enum TState { Off, Loading, On };
	static TState GetState (void)	{ return s_State; }
	static bool IsOn (void)		{ return s_State == On; }

	// (0, or why not)
	static const char *Begin (void);
	// The folder or file to read next (all its clusters), "": what FatFs itself needs, which is first.
	// Its size in KB (a folder's: 0), or -FRESULT. Then steps of up to nSectors: how many were read,
	// 0 all are, -1 the card failed, -2 no memory
	static int Hold (const char *pPath);
	static int HoldStep (unsigned nSectors);
	static const char *LetGo (void);
	static void GiveUp (void);			// Loading: the card is used on

	// Whether a file can be read: false if it was left out (pPath, or an open one)
	static bool Holds (const char *pPath);
	static bool Holds (const FIL &rFile);

	// What has changed to the card. 0: all is on it (also if it was never let go), or why not: what was not
	// written then waits still. Holds the volume, and its caller: pKick is called every so often
	static const char *Sync (void (*pKick) (void));
	// As the card is mounted: a sync that the power cut finished. Finished: it has to be mounted again. Unfinished: the
	// card failed, or the journal is damaged. The card may be half written then: nothing may be written to it, and the
	// journal stays, for the next start to try again (CBootMode::Lock)
	enum TFinish { NoSync, Finished, Unfinished };
	static TFinish Finish (void);
	static bool IsUnfinished (void)	{ return s_bUnfinished; }

	// In KB: what it takes, what it can still take, what the card has not yet
	static unsigned GetHeld (void);
	static unsigned GetRoom (void);
	static unsigned GetUnwritten (void)	{ return (s_nDirty + 1) / 2; }

	// diskio.cpp's, under the volume's lock.
	// Read: 1 done, 0 (Loading) ask the card, -1 it is not here
	static int Read (uint8_t *pData, LBA_t nSector, UINT nCount);
	static bool Write (const uint8_t *pData, LBA_t nSector, UINT nCount);		// On
	static void Written (const uint8_t *pData, LBA_t nSector, UINT nCount, bool bOK);	// Loading: to the card
	static void Trim (LBA_t nFirst, LBA_t nLast);					// free clusters

private:
	static TState s_State;
	static bool s_bUnfinished;
	static unsigned s_nDirty;		// sectors
};

#endif
