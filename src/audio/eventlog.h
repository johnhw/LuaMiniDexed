//
// eventlog.h
//
// What the TGs were given, kept while recording (notes/recording.md,
// The files): each key down and up, control and parameter change, with its frame
// on the recording's clock, in a ring the main loop set aside. Saved with
// the WAV as the TGs' tracks of its MIDI file (lua/record.lua).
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
#ifndef _eventlog_h
#define _eventlog_h

#include <stddef.h>
#include <stdint.h>

struct TLoggedEvent
{
	double fFrame;			// on the recording's clock (CRecorder::ClockAt)
	uint8_t nKind;			// CEventLog's Kind...
	uint8_t nTG;			// from 0
	uint8_t nA;			// a key, control or parameter
	uint8_t nPad;
	int32_t nB;			// a velocity or value
};

// One side adds (the main loop, and its interrupts: the caller keeps them
// apart), the same side reads: no locking here.
class CEventLog
{
public:
	enum TKind
	{
		KindKeyUp,		// nA the key
		KindKeyDown,		// nA the key, nB the velocity
		KindControl,		// nA the control (CTG::TControl), nB the value
		KindParam,		// nA the parameter (tgparam.h), nB the value
		KindUnknown
	};

	CEventLog (void);
	~CEventLog (void);

	// Room for nEvents (only ever more: the heap keeps large blocks);
	// false if there is no memory for it. What was kept is forgotten.
	bool SetCapacity (size_t nEvents);
	size_t GetCapacity (void) const		{ return m_nCapacity; }

	// From empty, keeping (bOn), or not keeping (what was kept stays)
	void Start (void);
	void Pause (void)			{ m_bOn = false; }
	bool IsOn (void) const			{ return m_bOn; }

	// Kept if on (the oldest goes when it is full)
	void Add (double fFrame, unsigned nKind, unsigned nTG, unsigned nA, int nB);

	size_t GetCount (void) const;		// kept now
	uint64_t GetTotal (void) const		{ return m_nTotal; }	// since the start
	// Up to nMax of what is kept, the oldest first: how many
	size_t Read (TLoggedEvent *pOut, size_t nMax) const;

private:
	// SHARED: core 0 adds and reads, its interrupts add (the panics); guard: irq off
	TLoggedEvent *m_pEvents;
	size_t m_nCapacity;
	uint64_t m_nTotal;
	bool m_bOn;
};

#endif
