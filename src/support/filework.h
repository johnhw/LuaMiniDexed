//
// filework.h
//
// One piece of work with a file, whole, done a step at a time by who has time for it: a task (lua_support/fileapi.cpp),
// while the main loop, whose Lua asked for it, goes on and plays. A card may pause for seconds in a write, and each step
// may take so long. A file is written beside its name and then put in its place, so a power cut, a card that fails
// or one that is taken out leaves the old one or the new.
//
// Who touches what: all of it is core 0's, in tasks of Circle's scheduler, which changes only where a task yields. In here
// that is within FatFs's calls (the drivers yield as they wait, its locks too). So:
//   - m_State and m_bInStep say whose the rest is. Idle, Done: the asker's. Running: whoever is in Step's, one at a time
//     (m_bInStep), and the asker only polls;
//   - nothing here points to the asker's memory: the names and the text are copied.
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
#ifndef _filework_h
#define _filework_h

#include <fatfs/ff.h>
#include <stddef.h>

class CFileWork
{
public:
	enum TWork
	{
		WorkWrite,		// the data into pOther, and that in the place of pPath
		WorkRead,		// all of pPath, if it has no more than nSize bytes
		WorkList,		// the folder pPath: an entry each (TEntry)
		WorkStat,		// one entry: pPath's
		WorkMakeDir,
		WorkRemove,
		WorkReplace,		// pOther in the place of pPath (f_replace)
		WorkCopy,		// the file whose name is the data into pOther, and that in the place of pPath: of any size, a
					// piece in memory at a time
		WorkSpace,		// what the volume pPath has free is counted, if that is not known
		WorkUnknown
	};

	// A result: 1, or FatFs's FRESULT negated, or one of these
	static const int ErrorFull = -100;		// no room for all of it
	static const int ErrorLarge = -101;		// more bytes than were wanted

	static const unsigned WritePiece = 0x2000;	// bytes under one lock of the volume: who else wants
	static const unsigned ReadPiece = 0x8000;	// the card waits no longer
	static const unsigned ListPiece = 32;		// (entries)
	static const unsigned MaxPath = 600;

	// What an entry of a folder is to be, in the result: its size, and how it is made of FatFs's
	typedef void TEntry (const FILINFO *pInfo, void *pEntry);
	CFileWork (size_t nEntrySize, TEntry *pEntry);
	~CFileWork (void);

	// The asker's. 1: begun; 0: the work before it is not done yet, ask again; or an error: it is not begun. A result
	// that nobody fetched is dropped (its asker is gone: there is only one, lua/jobs.lua's job)
	int Ask (TWork Work, const char *pPath, const char *pOther, const void *pData, size_t nSize);
	// 0 while it goes on; else its result, until the next Ask or Drop
	int GetResult (void) const	{ return m_State == StateDone ? m_nResult : 0; }
	const void *GetData (void) const { return m_State == StateDone ? m_pData : 0; }
	size_t GetSize (void) const	{ return m_State == StateDone ? m_nSize : 0; }
	void Drop (void);		// (the data freed; not while it goes on)

	// The worker's: the next step. False: there is none, or another is in one
	bool Step (void);
	bool IsRunning (void) const	{ return m_State == StateRunning; }

	// All that is left of it now, for who cannot wait: a restart of Lua, the boot. pYield lets the task that is in
	// a step end it
	void Finish (void (*pYield) (void));

private:
	int DoStep (void);		// 0: there is more
	int Begin (void);
	int End (int nResult);
	bool Room (size_t nSize);

private:
	enum TState { StateIdle, StateRunning, StateDone };

	// SHARED: the asker (the main loop) and the worker (a task), which take turns where the card makes one wait; guard: no yield; while it is StateRunning all below is the worker's, else the asker's
	volatile TState m_State;
	volatile bool m_bInStep;	// SHARED: a step waits for the card, and Finish or the task would begin the next; guard: no yield; looked at and set in one

	TWork m_Work;
	char m_Path[MaxPath], m_Other[MaxPath];
	char *m_pData;			// what is written, or read
	size_t m_nSize, m_nRoom, m_nAt;
	size_t m_nMost;
	bool m_bBegun, m_bRead, m_bClosed;	// (the source is at its end; the new file is whole)
	int m_nResult;
	FIL m_File, m_From;		// (m_From: WorkCopy's)
	DIR m_Dir;

	const size_t m_nEntrySize;
	TEntry *const m_pEntry;
};

#endif
