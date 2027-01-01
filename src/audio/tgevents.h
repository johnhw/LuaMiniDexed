//
// tgevents.h
//
// MiniDexed - Dexed FM synthesizer for bare metal Raspberry Pi
// Copyright (C) 2022  The MiniDexed Team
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

#ifndef _tgevents_h
#define _tgevents_h

#include "tg.h"
#include <circle/spinlock.h>
#include <circle/synchronize.h>
#include <stdint.h>
#include <string.h>

// The notes and performance controls of a TG, for any synth core (cores/api.md):
// they may be given a delay, and are then queued, and applied by the core that
// renders the TG, at the block (BlockFrames) of the chunk they are due in.
//
// An event with no delay is applied at once, on core 0, under the lock
// that keeps the synth apart from its rendering; unless
// delayed events are still waiting, when it is queued too (so the order
// holds). Applying every event on the rendering core would take the notes'
// set-up out of core 0 and into the audio budget: measured
// on a Pi 4 (the DX7's), 32 TGs of 24 notes all struck at once took 2876 us, not 1941.
//
// The queue has one writer, core 0 (the main loop, and MIDI IRQs: IRQs are
// masked while an event is written) and one reader, the rendering core.
//
// TCore, the tone generator, derives from CTGEvents<TCore, its block's frames> and has
// (each called under the lock, m_SpinLock):
//   void OnKeyDown (uint8_t uchKey, uint8_t uchVelocity, float fGain)	the note's gain, 0..1
//   void OnKeyUp (uint8_t uchKey)
//   void OnControl (uint8_t uchControl, uint8_t uchValue)	a TControl
//   void OnNoteOwn (unsigned nWhat, uint8_t uchKey, float fValue)	what the key's notes have of their
//							own from now: a TOwn (right after OnKeyDown, if it
//							was set as the key waited)
template <class TCore, unsigned nBlockFrames>
class CTGEvents : public CTG
{
public:
	static const unsigned BlockFrames = nBlockFrames;

	// nDelay frames after the start of the next chunk (to the nearest
	// 64-frame block); 0: at once
	void keyup (int16_t pitch, unsigned nDelay = 0)
	{
		Event (EventKeyUp, (uint8_t) pitch, 0, nDelay);
	}

	// fGain: the note's from its start, as a soft layer has it (lua/layers.lua)
	void keydown (int16_t pitch, uint8_t velo, unsigned nDelay = 0, float fGain = 1.0f)
	{
		Event (EventKeyDown, (uint8_t) pitch, velo, nDelay, false, fGain);
	}

	// At frame nFrame (as the frames rendered count them; past: the next
	// chunk's start), queued: CSynthEngine's keys for several TGs at once,
	// which all start in the same chunk
	void keyupAt (int16_t pitch, uint32_t nFrame)
	{
		Event (EventKeyUp, (uint8_t) pitch, 0, nFrame, true);
	}

	void keydownAt (int16_t pitch, uint8_t velo, uint32_t nFrame, float fGain = 1.0f)
	{
		Event (EventKeyDown, (uint8_t) pitch, velo, nFrame, true, fGain);
	}

	void Control (unsigned nControl, uint8_t uchValue)
	{
		if (nControl < ControlUnknown)
		{
			Event (EventControl, (uint8_t) nControl, uchValue, 0);
		}
	}

	// A note's own gain (which its key's multiplies), pitch (semitones) and pressure (0..127): the
	// notes of the key that sound have it at once, and one still waiting to begin has it as it does
	void SetNoteGain (uint8_t uchKey, float fGain)			{ SetOwn (OwnGain, uchKey, fGain); }
	void SetNotePitch (uint8_t uchKey, float fSemitones)		{ SetOwn (OwnPitch, uchKey, fSemitones); }
	void SetNotePressure (uint8_t uchKey, uint8_t uchValue)		{ SetOwn (OwnPressure, uchKey, uchValue & 127); }

	// The events dropped as the queue was full (a burst of over QueueSize
	// in one chunk)
	unsigned GetDropped (void) const { return m_nDropped; }
	// Another synth's place is taken (CSynthEngine::SetCore): the frame the next chunk begins at
	void SetFrame (uint32_t nFrame)		{ Locked ([&] { m_nFrame = nFrame; }); }

	// For the tests: the last events applied, each as two words: type << 16
	// | A << 8 | B (type: 0 key down, 1 key up, 2 control), and the frame it
	// applied at. Returns how many were applied in all; up to the last
	// AppliedSize are in pOut (nMax words).
	static const unsigned AppliedSize = 32;
	unsigned GetApplied (uint32_t *pOut, unsigned nMax) const
	{
		unsigned nCount = m_nApplied;
		DataMemBarrier ();
		unsigned nFirst = nCount > AppliedSize ? nCount - AppliedSize : 0;
		unsigned k = 0;
		for (unsigned i = nFirst; i < nCount && k + 2 <= nMax; i++)
		{
			const TApplied &rA = m_Applied[i % AppliedSize];
			pOut[k++] = rA.nEvent;
			pOut[k++] = rA.nFrame;
		}
		return nCount;
	}

protected:
	enum TOwn { OwnGain, OwnPitch, OwnPressure, Owns };

	CTGEvents (void)
	: m_nTail (0),
	  m_nDropped (0),
	  m_nHead (0),
	  m_nDone (0),
	  m_nPending (0),
	  m_nFrame (0),
	  m_nSeq (0),
	  m_nApplied (0)
	{
	}

	// A chunk of nFrames, under the lock: the events due before each block are
	// applied, and Do (nPos, nCount) renders up to the block of the next one:
	// in one call when none is due inside the chunk
	template <typename F> void RenderEvents (unsigned nFrames, F Do)
	{
		unsigned nPos = 0;
		while (nPos < nFrames)
		{
			unsigned nNext = ApplyDue (nPos, nFrames);
			Do (nPos, nNext - nPos);
			nPos = nNext;
		}
		m_nFrame += nFrames;
	}

	// For GetVoiceCount, under the lock: the keys down (how many voices of each
	// of 128) and the pedals (bits 0 to 2) as the events waiting, queued or due
	// later, will leave them. In the order they came: m_Pending's
	// (Take appends, and every removal keeps the order), then the
	// queue's (Take moves them under the lock)
	void ReplayWaiting (uint8_t *pDown, unsigned &rPedals) const
	{
		for (unsigned i = 0; i < m_nPending; i++)
		{
			Replay (m_Pending[i], pDown, rPedals);
		}
		for (unsigned n = m_nHead; n != m_nTail; n++)
		{
			Replay (m_Queue[n & (QueueSize-1)], pDown, rPedals);
		}
	}

	// Never one within another: the lock knows no owner, and the Pi hangs. What a core's Apply does is
	// under it already, so there it calls its engine's own, not its method of that name that locks
	// CRITICAL (stall): taken twice by one core it waits for itself with its interrupts off; held by: nothing inside Do locks; a TG's lock is the last one taken
	template <typename F> void Locked (F Do)
	{
		m_SpinLock.Acquire ();
		Do ();
		m_SpinLock.Release ();
	}

private:
	TCore *Core (void)	{ return static_cast<TCore *> (this); }

	enum TEventType : uint8_t
	{
		EventKeyDown,
		EventKeyUp,
		EventControl
	};

	struct TEvent
	{
		uint8_t	 Type;
		uint8_t	 A;		// the note, or the TControl
		uint8_t	 B;		// the velocity, or the value
		bool	 bAt;		// queued with the frame it is due (keydownAt)
		uint32_t nTime;		// in the queue: the delay (frames), or the frame if bAt;
					// pending: the frame it is due
		uint32_t nSeq;		// pending: the order it came in
		float	 fGain;		// a key down's
		float	 fOwn[Owns];	// and what its note was given as it waited:
		uint8_t	 uchOwn;	// [bit]: it was
	};

	static const unsigned QueueSize = 256;		// a power of 2
	static const unsigned ReserveSize = 32;		// Push's
	static const unsigned MaxPending = 128;

	// A panic or all notes off: every key let go
	static bool EndsAll (const TEvent &rEvent)
	{
		return    rEvent.Type == EventControl && rEvent.B == 0
		       && (rEvent.A == ControlPanic || rEvent.A == ControlNotesOff);
	}

	// GetVoiceCount's: an event waiting, applied to the voices of each key
	// down (a key up lets one voice of the key go), and the pedals
	static void Replay (const TEvent &rEvent, uint8_t *pDown, unsigned &rPedals)
	{
		if (rEvent.Type == EventKeyDown)
		{
			pDown[rEvent.A & 127]++;
		}
		else if (rEvent.Type == EventKeyUp)
		{
			if (pDown[rEvent.A & 127] > 0) pDown[rEvent.A & 127]--;
		}
		else if (EndsAll (rEvent))
		{
			memset (pDown, 0, 128);
			if (rEvent.A == ControlPanic) rPedals = 0;
		}
		else if (rEvent.A <= ControlHold)
		{
			unsigned nBit = 1 << rEvent.A;
			rPedals = rEvent.B != 0 ? rPedals | nBit : rPedals & ~nBit;
		}
	}

	void SetOwn (unsigned nWhat, uint8_t uchKey, float fValue)
	{
		auto Give = [&] (TEvent &rEvent)
		{
			if (rEvent.Type != EventKeyDown || rEvent.A != uchKey) return;
			rEvent.fOwn[nWhat] = fValue;
			rEvent.uchOwn |= 1 << nWhat;
		};
		Locked ([&]		// (Take, which moves the queue's events, has it too)
		{
			for (unsigned i = 0; i < m_nPending; i++) Give (m_Pending[i]);
			for (unsigned n = m_nHead; n != m_nTail; n++) Give (m_Queue[n & (QueueSize-1)]);
			Core ()->OnNoteOwn (nWhat, uchKey, fValue);
		});
	}

	// Core 0 (thread or IRQ): at once, or queued (bAt: nTime is the frame
	// it is due, always queued)
	// CRITICAL (race): a key up lost hangs a note; the audio core reads half an event; held by: interrupts off: one writer; the event, a barrier, then m_nTail; the last places are for what ends sound
	void Event (uint8_t uchType, uint8_t uchA, uint8_t uchB, unsigned nTime, bool bAt = false,
		    float fGain = 1.0f)
	{
		EnterCritical ();
		if (!bAt && nTime == 0 && m_nTail == m_nDone)	// none waiting
		{
			TEvent Now = { uchType, uchA, uchB, false, 0, 0, fGain, { 0 }, 0 };
			m_SpinLock.Acquire ();
			Apply (Now, m_nFrame);		// the next chunk's start
			m_SpinLock.Release ();
		}
		else
		{
			Push (uchType, uchA, uchB, nTime, bAt, fGain);
		}
		LeaveCritical ();
	}

	// IRQs are masked: one writer. The last ReserveSize places are kept
	// for what ends sound: key ups, and pedals let go, notes off and panic.
	// A burst of note ons, or of controls (a mod wheel's CCs behind a
	// queued note: all wait for the next chunk), that fills the queue must
	// not leave a note hanging.
	void Push (uint8_t uchType, uint8_t uchA, uint8_t uchB, unsigned nTime, bool bAt, float fGain)
	{
		unsigned nTail = m_nTail;
		bool bEnds =    uchType == EventKeyUp
			     || (uchType == EventControl && uchA <= ControlNotesOff && uchB == 0);
		unsigned nRoom = bEnds ? QueueSize : QueueSize - ReserveSize;
		if (nTail - m_nHead < nRoom)
		{
			TEvent &rEvent = m_Queue[nTail & (QueueSize-1)];
			rEvent.Type = uchType;
			rEvent.A = uchA;
			rEvent.B = uchB;
			rEvent.nTime = nTime;
			rEvent.bAt = bAt;
			rEvent.fGain = fGain;
			rEvent.uchOwn = 0;
			DataMemBarrier ();		// the event before the index
			m_nTail = nTail + 1;
		}
		else
		{
			m_nDropped++;
			if (bEnds) EndLost () = true;
		}
	}

protected:
	// (GCC 13 takes m_Pending for the lock, whose address it has at hand)
#ifndef __clang__
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wstringop-overflow"
#endif
	// The rendering core, under the lock: the queue's events to the pending list, each due
	// its delay after the start of this chunk
	// CRITICAL (race): a slot written again while it is read; held by: m_nHead and m_nDone move only once the event is copied
	void Take (void)
	{
		unsigned nHead = m_nHead;
		unsigned nTail = m_nTail;
		DataMemBarrier ();			// the index before the events
		while (nHead != nTail)
		{
			if (m_nPending == MaxPending)
			{
				MakeRoom ();
			}
			TEvent Event = m_Queue[nHead & (QueueSize-1)];
			nHead++;
			if (!Event.bAt)
			{
				Event.nTime += m_nFrame;
			}
			Event.nSeq = m_nSeq++;

			// A panic or notes off drops the keys still waiting
			// (queued before it, due later): a strum stops too, and no
			// key up of it ends a note struck afterwards. A
			// panic (also a full reset's) drops every event due later:
			// a delayed sustain or hold would come on after it, and
			// every note then hang
			if (EndsAll (Event))
			{
				const bool bPanic = Event.A == ControlPanic;
				unsigned j = 0;
				for (unsigned i = 0; i < m_nPending; i++)
				{
					const TEvent &rOld = m_Pending[i];
					if (!(   (bPanic || rOld.Type != EventControl)
					      && (int32_t) (rOld.nTime - Event.nTime) > 0))
					{
						m_Pending[j++] = rOld;
					}
				}
				Done (m_nPending - j);
				m_nPending = j;
			}

			// A key up is never applied before a key down of its note
			// that waits (a quick key under a strum): it follows it,
			// or the note would hang
			if (Event.Type == EventKeyUp)
			{
				for (unsigned i = 0; i < m_nPending; i++)
				{
					const TEvent &rOld = m_Pending[i];
					if (   rOld.Type == EventKeyDown && rOld.A == Event.A
					    && (int32_t) (rOld.nTime - Event.nTime) > 0)
					{
						Event.nTime = rOld.nTime;
					}
				}
			}

			m_Pending[m_nPending++] = Event;
		}
		DataMemBarrier ();			// the events read before the slots are freed
		m_nHead = nHead;
	}
#ifndef __clang__
#pragma GCC diagnostic pop
#endif

private:
	// The pending list is full: an event leaves it, so that the queue
	// behind it moves (a panic in it must not wait for far-off events).
	// The key down due last is dropped (a note not yet begun: nothing
	// hangs); if there is none, the event due first is applied now.
	void MakeRoom (void)
	{
		int nLast = -1, nFirst = 0;
		for (unsigned i = 0; i < m_nPending; i++)
		{
			if (   m_Pending[i].Type == EventKeyDown
			    && (nLast < 0 || Earlier (m_Pending[nLast], m_Pending[i])))
			{
				nLast = (int) i;
			}
			if (Earlier (m_Pending[i], m_Pending[nFirst]))
			{
				nFirst = (int) i;
			}
		}
		unsigned nOut = nLast >= 0 ? (unsigned) nLast : (unsigned) nFirst;
		TEvent Event = m_Pending[nOut];
		for (unsigned i = nOut; i + 1 < m_nPending; i++)
		{
			m_Pending[i] = m_Pending[i+1];
		}
		m_nPending--;
		if (nLast < 0)
		{
			Apply (Event, m_nFrame);
		}
		Done (1);
	}

	// The offset from the chunk's start of the block an event applies at:
	// its time rounded to the nearest block (past-due: 0)
	unsigned BlockOf (const TEvent &rEvent) const
	{
		int32_t nOffset = (int32_t) (rEvent.nTime - m_nFrame);
		if (nOffset <= 0)
		{
			return 0;
		}
		return (((unsigned) nOffset + BlockFrames/2) / BlockFrames) * BlockFrames;
	}

	// Applies the pending events that are due at block nPos, in time order
	// (in a tie, the order they came in); returns where the next one is due,
	// or nEnd
	unsigned ApplyDue (unsigned nPos, unsigned nEnd)
	{
		for (;;)
		{
			int nBest = -1;
			for (unsigned i = 0; i < m_nPending; i++)
			{
				if (   BlockOf (m_Pending[i]) <= nPos
				    && (   nBest < 0
					|| Earlier (m_Pending[i], m_Pending[nBest])))
				{
					nBest = (int) i;
				}
			}
			if (nBest < 0)
			{
				break;
			}

			TEvent Event = m_Pending[nBest];
			for (unsigned i = (unsigned) nBest; i + 1 < m_nPending; i++)
			{
				m_Pending[i] = m_Pending[i+1];
			}
			m_nPending--;
			Apply (Event, m_nFrame + nPos);
			Done (1);
		}

		unsigned nNext = nEnd;
		for (unsigned i = 0; i < m_nPending; i++)
		{
			unsigned nBlock = BlockOf (m_Pending[i]);
			if (nBlock > nPos && nBlock < nNext)
			{
				nNext = nBlock;
			}
		}
		return nNext;
	}

	static bool Earlier (const TEvent &rA, const TEvent &rB)
	{
		int32_t nDiff = (int32_t) (rA.nTime - rB.nTime);
		return nDiff < 0 || (nDiff == 0 && (int32_t) (rA.nSeq - rB.nSeq) < 0);
	}

	// Queued events that have been applied or dropped
	void Done (unsigned nCount)
	{
		DataMemBarrier ();
		m_nDone = m_nDone + nCount;
	}

	void Apply (const TEvent &rEvent, uint32_t nFrame)
	{
		TApplied &rA = m_Applied[m_nApplied % AppliedSize];
		rA.nEvent = (uint32_t) rEvent.Type << 16 | rEvent.A << 8 | rEvent.B;
		rA.nFrame = nFrame;
		DataMemBarrier ();
		m_nApplied = m_nApplied + 1;

		switch (rEvent.Type)
		{
		case EventKeyDown:
			Core ()->OnKeyDown (rEvent.A, rEvent.B, rEvent.fGain);
			for (unsigned i = 0; i < Owns; i++)
			{
				if (rEvent.uchOwn & 1 << i) Core ()->OnNoteOwn (i, rEvent.A, rEvent.fOwn[i]);
			}
			break;
		case EventKeyUp:	Core ()->OnKeyUp (rEvent.A);			break;
		case EventControl:	Core ()->OnControl (rEvent.A, rEvent.B);	break;
		}
	}

protected:
	// SHARED: the synth itself: core 0 (its notes at once, questions) and the core that renders it; guard: lock m_SpinLock
	CSpinLock m_SpinLock;

private:
	// SHARED: core 0 and its interrupts add, the rendering core takes; guard: flag m_nTail + irq off
	TEvent m_Queue[QueueSize];
	volatile unsigned m_nTail;
	volatile unsigned m_nDropped;

	// SHARED: the rendering core moves them, core 0 reads what is free and whether any waits; guard: flag m_nHead + flag m_nDone
	volatile unsigned m_nHead;
	volatile unsigned m_nDone;		// queued events applied or dropped

	// SHARED: the rendering core's, and core 0's for a question or a note's own gain; guard: lock m_SpinLock
	TEvent m_Pending[MaxPending];
	unsigned m_nPending;
	uint32_t m_nFrame;			// frames rendered
	uint32_t m_nSeq;

	struct TApplied
	{
		uint32_t nEvent;
		uint32_t nFrame;
	};
	// SHARED: written under the lock, core 0 reads it (tests); guard: flag m_nApplied
	TApplied m_Applied[AppliedSize];	// GetApplied
	volatile unsigned m_nApplied;
};

#endif
