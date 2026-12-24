//
// dexedadapter.h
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

#ifndef _dexedadapter_h
#define _dexedadapter_h

#include <synth_dexed.h>
#include <circle/spinlock.h>
#include <circle/synchronize.h>
#include <stdint.h>
#include <string.h>

// A Dexed whose notes and performance controls may be given a delay: they
// are then queued, and applied by the core that renders the TG, at the
// 64-frame block (_N_) of the chunk they are due in.
//
// An event with no delay is applied at once, on core 0, under the lock
// that keeps the engine apart from its rendering, as before; unless
// delayed events are still waiting, when it is queued too (so the order
// holds). Applying every event on the rendering core would take the notes'
// set-up (Dx7Note::init) out of core 0 and into the audio budget: measured
// on a Pi 4, 32 TGs of 24 notes all struck at once took 2876 us, not 1941.
//
// The queue has one writer, core 0 (the main loop, and MIDI IRQs: IRQs are
// masked while an event is written) and one reader, the rendering core.
class CDexedAdapter : public Dexed
{
public:
	// The performance controls (CSynthEngine::TTGControl has the same values)
	enum TControl
	{
		ControlSustain,
		ControlSostenuto,
		ControlHold,
		ControlPanic,
		ControlNotesOff,
		ControlModWheel,
		ControlBreath,
		ControlFoot,
		ControlAftertouch,
		ControlRefresh,
		ControlUnknown
	};

	CDexedAdapter (uint8_t maxnotes, int rate, int over = 1)
	: Dexed (maxnotes, rate, over),
	  m_nHead (0),
	  m_nTail (0),
	  m_nDone (0),
	  m_nDropped (0),
	  m_nPending (0),
	  m_nFrame (0),
	  m_nSeq (0),
	  m_nApplied (0)
	{
	}

	// Dexed's load silences every note and leaves the voice's refresh to
	// the next render, which puts each live note's envelopes at their
	// sustain (Env::update, for editing a held note): a note struck between
	// the load and that render would skip its attack (silent if level 3 is
	// 0). No note lives at the load, so the refresh is done here: the LFO's.
	void loadVoiceParameters (uint8_t* data)
	{
		m_SpinLock.Acquire ();
		Dexed::loadVoiceParameters (data);
		lfo.reset (this->data + 137);
		refreshVoice = false;
		m_SpinLock.Release ();
	}

	// Dexed's own, under the lock, so that a chunk being rendered never
	// sees half a change:
	// mono or poly: a change ends every note (notesOff writes all the
	// voices), which keydown and the render read
	void setMonoMode (bool bMono)		{ Locked ([&] { Dexed::setMonoMode (bMono); }); }
	// the operators' extension: a block sees an operator's bytes all old or
	// all new
	void setOpExt (uint8_t op, const uint8_t *ext)	{ Locked ([&] { Dexed::setOpExt (op, ext); }); }
	void resetOpExt (void)			{ Locked ([&] { Dexed::resetOpExt (); }); }
	// an operator's tables: once these return no block reads the old one
	// (lua/waves.lua may then have it rebuilt)
	void setOpTable (uint8_t op, int slot)	{ Locked ([&] { Dexed::setOpTable (op, slot); }); }
	void setOpTable2 (uint8_t op, int slot)	{ Locked ([&] { Dexed::setOpTable2 (op, slot); }); }
	// an amount offset, from core 0 or a curve (core 1): two changes at
	// once would else count as one (Dexed::opExtChanged), and one be missed
	void setOpAmountOffset (uint8_t op, int offset)
	{
		Locked ([&] { Dexed::setOpAmountOffset (op, offset); });
	}

	// The compressor's settings (dB, dBFS, the ratio, seconds), under the
	// lock: the render reads them sample by sample
	void setCompressorParameters (float fPreGain, float fThreshold, float fRatio,
				      float fAttack, float fRelease)
	{
		m_SpinLock.Acquire ();
		Dexed::setCompressorPreGain_dB (fPreGain);
		Dexed::setCompressorThresh_dBFS (fThreshold);
		Dexed::setCompressionRatio (fRatio);
		Dexed::setCompressorAttack_sec (fAttack);
		Dexed::setCompressorRelease_sec (fRelease);
		m_SpinLock.Release ();
	}

	// nDelay frames after the start of the next chunk (to the nearest
	// 64-frame block); 0: at once
	void keyup (int16_t pitch, unsigned nDelay = 0)
	{
		Event (EventKeyUp, (uint8_t) pitch, 0, nDelay);
	}

	void keydown (int16_t pitch, uint8_t velo, unsigned nDelay = 0)
	{
		Event (EventKeyDown, (uint8_t) pitch, velo, nDelay);
	}

	// At frame nFrame (as the frames rendered count them; past: the next
	// chunk's start), queued: CSynthEngine's keys for several TGs at once,
	// which all start in the same chunk
	void keyupAt (int16_t pitch, uint32_t nFrame)
	{
		Event (EventKeyUp, (uint8_t) pitch, 0, nFrame, true);
	}

	void keydownAt (int16_t pitch, uint8_t velo, uint32_t nFrame)
	{
		Event (EventKeyDown, (uint8_t) pitch, velo, nFrame, true);
	}

	void Control (unsigned nControl, uint8_t uchValue, unsigned nDelay = 0)
	{
		if (nControl < ControlUnknown)
		{
			Event (EventControl, (uint8_t) nControl, uchValue, nDelay);
		}
	}

	// At once, under the lock: for the TG parameters, which curves set from
	// the audio loop (core 1), so not through the queue (core 0 only)
	void ControllersRefreshNow (void)	{ Locked ([&] { Dexed::ControllersRefresh (); }); }

	// The events dropped as the queue was full (a burst of over QueueSize
	// in one chunk)
	unsigned GetDropped (void) const { return m_nDropped; }
	// One of them, of any TG, would have ended sound (over QueueSize of
	// those in one chunk): set on core 0, cleared by who then lets every
	// note go (md_ev_pop's MD_EV_LOST)
	static volatile bool &EndLost (void)
	{
		static volatile bool bLost = false;
		return bLost;
	}

	// The voices sounding (Dexed::getNumNotesPlaying: not every carrier
	// silent), and in rDown the keys down as far as the sender knows: the
	// voices with their key down, as the events waiting (queued, or due
	// later) will leave them, and in rPedals the pedals down, the same way
	// (bits 0 to 2: sustain, sostenuto, hold). A TG that changes channel
	// lets them go if it holds any: lua/synth.lua
	unsigned GetVoiceCount (unsigned &rDown, unsigned &rPedals)
	{
		uint8_t Down[128] = { 0 };		// voices of each key down
		m_SpinLock.Acquire ();
		for (uint8_t i = 0; i < used_notes; i++)
		{
			// (not live but down: a key held under a mono note)
			if (voices[i].keydown && voices[i].key < 128)
			{
				Down[voices[i].key]++;
			}
		}
		rPedals =   (sustain ? 1 << ControlSustain : 0)
			  | (sostenuto ? 1 << ControlSostenuto : 0)
			  | (hold ? 1 << ControlHold : 0);
		// then the events waiting, in the order they came: m_Pending's
		// (Take appends, and every removal keeps the order), then the
		// queue's (Take moves them under the lock)
		for (unsigned i = 0; i < m_nPending; i++)
		{
			Replay (m_Pending[i], Down, rPedals);
		}
		for (unsigned n = m_nHead; n != m_nTail; n++)
		{
			Replay (m_Queue[n & (QueueSize-1)], Down, rPedals);
		}
		unsigned nSounding = getNumNotesPlaying ();
		m_SpinLock.Release ();
		unsigned nDown = 0;
		for (unsigned i = 0; i < 128; i++)
		{
			nDown += Down[i];
		}
		rDown = nDown;
		return nSounding;
	}

	// Voice nVoice: false if it is beyond those in use
	bool GetVoiceInfo (unsigned nVoice, int &rNote, bool &rDown, bool &rSustained,
			   bool &rSounding, float &rLevel, float &rGain, float &rPitch)
	{
		m_SpinLock.Acquire ();
		bool bOK = nVoice < used_notes;
		if (bOK)
		{
			const ProcessorVoice &rV = voices[nVoice];
			uint8_t uchCarriers = FmCore::get_carrier_operators (data[134]);
			rNote = rV.live ? rV.key : -1;
			rGain = rV.gain;
			rPitch = rV.dx7_note->getPitchOffset () * (12.0f / 16777216.0f);
			rDown = rV.live && rV.keydown;
			rSustained = rV.live && IsHeld (rV);
			rLevel = rV.live ? VoiceLevel (rV, uchCarriers) : 0.0f;
			rSounding = rV.live && IsSounding (rV, uchCarriers);
		}
		m_SpinLock.Release ();
		return bOK;
	}

	// The notes' states, merged into pState[128] and pLevel[128] (each kept
	// at the most of what is there and this TG's voices of the note): state
	// 3 its key down, 2 held (sustain, sostenuto or hold), 1 sounding after
	// its key came up; level as GetVoiceInfo's * 16 (0-255; pLevel may be
	// NULL)
	void GetNotes (uint8_t *pState, uint8_t *pLevel)
	{
		m_SpinLock.Acquire ();
		uint8_t uchCarriers = FmCore::get_carrier_operators (data[134]);
		for (uint8_t i = 0; i < used_notes; i++)
		{
			const ProcessorVoice &rV = voices[i];
			if (!rV.live) continue;
			unsigned nNote = rV.key;
			if (nNote > 127) continue;
			uint8_t uchState = rV.keydown ? 3 : IsHeld (rV) ? 2 : 1;
			if (uchState == 1 && !IsSounding (rV, uchCarriers))	// up: only while it sounds
			{
				continue;
			}
			if (uchState > pState[nNote]) pState[nNote] = uchState;
			if (pLevel != 0)
			{
				float fLevel = VoiceLevel (rV, uchCarriers) * 16.0f;
				uint8_t uchLevel = fLevel <= 0.0f ? 0 : fLevel >= 255.0f ? 255 : (uint8_t) fLevel;
				if (uchLevel > pLevel[nNote]) pLevel[nNote] = uchLevel;
			}
		}
		m_SpinLock.Release ();
	}

	// For the tests: the modulation the controllers give, as last refreshed:
	// pitch << 16 | amplitude << 8 | EG bias (0..127 each)
	unsigned GetModulation (void) const
	{
		return controllers.pitch_mod << 16 | controllers.amp_mod << 8 | controllers.eg_mod;
	}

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

	// bDefer: when the compressor is on and the chunk renders in one
	// call, it is left to the caller (Compress, Compress4: the same
	// samples) and true returned. When events split the chunk it runs on
	// each part here, as Dexed does.
	bool getSamples (float32_t* buffer, uint16_t n_samples, bool bDefer)
	{
		m_SpinLock.Acquire ();
		Take ();
		bool bShrink = m_nVoicesTo != 0 && m_nVoicesTo < used_notes;
		if (bShrink)
		{
			BeginShrink (m_nVoicesTo);
		}

		// Apply the events due before each block, and render up to the
		// block of the next one: in one call when none is due inside the
		// chunk (Dexed's filter and compressor run on the whole of it)
		bool bCompress = bDefer && use_compressor;
		defer_compressor = bCompress;
		bool bWhole = true;
		unsigned nPos = 0;
		while (nPos < n_samples)
		{
			unsigned nNext = ApplyDue (nPos, n_samples);
			Dexed::getSamples (buffer + nPos, (uint16_t) (nNext - nPos));
			if (bCompress && !(nPos == 0 && nNext == n_samples))
			{
				compressor->doCompression (buffer + nPos, (uint16_t) (nNext - nPos));
				bWhole = false;
			}
			nPos = nNext;
		}
		defer_compressor = false;

		if (bShrink)
		{
			EndShrink ();
		}
		m_nFrame += n_samples;
		m_SpinLock.Release ();
		return bCompress && bWhole;
	}

	// The compressor on a chunk getSamples left to it, under the lock
	// (its settings change under it)
	void Compress (float32_t* buffer, uint16_t n_samples)
	{
		m_SpinLock.Acquire ();
		compressor->doCompression (buffer, n_samples);
		m_SpinLock.Release ();
	}

	// The filters, drive and compressor from silence (Dexed's), between
	// two chunks (CSynthEngine::FinishTGs)
	void clearSound (void)			{ Locked ([&] { Dexed::clearSound (); }); }

	// Compress on four TGs' chunks, at once where it can be (aarch64)
	static void Compress4 (CDexedAdapter *const pTG[4], float32_t *const pBuffer[4],
			       uint16_t n_samples)
	{
#if defined(__aarch64__)
		Compressor *c[4];
		for (unsigned k = 0; k < 4; k++)
		{
			c[k] = pTG[k]->compressor;
		}
		if (Compressor::canBatch (c, n_samples))
		{
			// (the TGs' locks taken in order: none is taken with another
			// anywhere else)
			for (unsigned k = 0; k < 4; k++)
			{
				pTG[k]->m_SpinLock.Acquire ();
			}
			Compressor::doCompression4 (c, pBuffer, n_samples);
			for (unsigned k = 4; k-- > 0; )
			{
				pTG[k]->m_SpinLock.Release ();
			}
			return;
		}
#endif
		for (unsigned k = 0; k < 4; k++)
		{
			pTG[k]->Compress (pBuffer[k], n_samples);
		}
	}

	// The voices in use, 1 to maxnotes, without the panic setMaxNotes has.
	// More: at once. Fewer: in the next render, the notes kept are those
	// whose key is down, then those sustained, then the loudest of the
	// rest (they move to the first voices); the others fade out over a
	// block and stop (no click), the notes kept play on.
	void SetVoices (uint8_t nVoices)
	{
		if (nVoices < 1) nVoices = 1;
		if (nVoices > max_notes) nVoices = max_notes;
		m_SpinLock.Acquire ();
		if (nVoices >= used_notes)
		{
			used_notes = nVoices;
			m_nVoicesTo = 0;
		}
		else
		{
			m_nVoicesTo = nVoices;
		}
		m_SpinLock.Release ();
	}

private:
	template <typename F> void Locked (F Do)
	{
		m_SpinLock.Acquire ();
		Do ();
		m_SpinLock.Release ();
	}

	// A live voice, for GetVoiceInfo and GetNotes (under m_SpinLock),
	// found by its key (ProcessorVoice::key, synth-dexed-keys.diff: as it
	// went down, before the transpose): held by sustain, sostenuto or
	// hold; its level (log2, 0 silent); and as Dexed::getNumNotesPlaying,
	// sounding unless every carrier is at the end of its release and below
	// VOICE_SILENCE_LEVEL
	static bool IsHeld (const ProcessorVoice &rV)
	{
		return rV.sustained || rV.sostenuted || rV.held;
	}
	static float VoiceLevel (const ProcessorVoice &rV, uint8_t uchCarriers)
	{
		return rV.dx7_note->loudness (uchCarriers) / (float) (1 << 24);
	}
	static bool IsSounding (const ProcessorVoice &rV, uint8_t uchCarriers)
	{
		VoiceStatus Status;
		rV.dx7_note->peekVoiceStatus (Status);
		for (uint8_t op = 0; op < 6; op++)
		{
			if (   (uchCarriers & (1 << op))
			    && !(Status.amp[op] <= VOICE_SILENCE_LEVEL && Status.ampStep[op] == 4))
			{
				return true;
			}
		}
		return false;
	}

	// SetVoices, fewer: the notes to keep into voices 0..nVoices-1, the
	// others to fade to silence over this render's first block (held as by
	// sostenuto meanwhile, and the newest, so no new note takes them: one
	// that came in this render would stop with them)
	void BeginShrink (uint8_t nVoices)
	{
		uint8_t nUsed = used_notes;
		uint8_t carriers = FmCore::get_carrier_operators (data[134]);
		int64_t Score[MaxVoices];
		bool Keep[MaxVoices];
		for (uint8_t i = 0; i < nUsed; i++)
		{
			const ProcessorVoice &v = voices[i];
			int64_t nClass = !v.live ? 0
				: v.keydown ? 3
				: (v.sustained || v.sostenuted || v.held) ? 2 : 1;
			Score[i] = nClass << 40 | (v.live ? (int64_t) v.dx7_note->loudness (carriers) + 0x80000000LL : 0);
			Keep[i] = false;
		}
		for (uint8_t k = 0; k < nVoices; k++)
		{
			int nBest = -1;
			for (uint8_t i = 0; i < nUsed; i++)
			{
				if (!Keep[i] && (nBest < 0 || Score[i] > Score[nBest]))
				{
					nBest = i;
				}
			}
			Keep[nBest] = true;
		}
		// the kept first (in their order), then the rest
		ProcessorVoice Old[MaxVoices];
		for (uint8_t i = 0; i < nUsed; i++)
		{
			Old[i] = voices[i];
		}
		uint8_t nTo = 0;
		for (int pass = 1; pass >= 0; pass--)
		{
			for (uint8_t i = 0; i < nUsed; i++)
			{
				if (Keep[i] == (pass == 1))
				{
					voices[nTo++] = Old[i];
				}
			}
		}
		for (uint8_t i = nVoices; i < nUsed; i++)
		{
			ProcessorVoice &v = voices[i];
			v.keydown = false;
			v.sustained = false;
			v.held = false;
			v.sostenuted = true;
			v.key_pressed_timer = 0xffffffff;	// (Dexed::keydown steals the oldest)
			v.gain = 0.0f;
		}
		m_nShrinkFrom = nUsed;
	}

	// After the render: the faded voices stop
	void EndShrink (void)
	{
		uint8_t nVoices = m_nVoicesTo;
		for (uint8_t i = nVoices; i < m_nShrinkFrom; i++)
		{
			ProcessorVoice &v = voices[i];
			// (its key too: a note that took it in this render)
			endNote (v);
			v.key_pressed_timer = 0;
			v.gain = v.gain_now = 1.0f;
		}
		used_notes = nVoices;
		if (currentNote >= nVoices) currentNote = 0;
		m_nVoicesTo = 0;
	}

public:
	static const unsigned MaxVoices = 64;	// (CConfig::MaxNotes)
private:
	uint8_t m_nVoicesTo = 0;	// SetVoices: fewer from the next render; 0: none
	uint8_t m_nShrinkFrom = 0;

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
		uint32_t nTime;		// in the queue: the delay (frames), or the frame if bAt;
					// pending: the frame it is due
		uint32_t nSeq;		// pending: the order it came in
		bool	 bAt;		// queued with the frame it is due (keydownAt)
	};

	static const unsigned QueueSize = 256;		// a power of 2
	static const unsigned ReserveSize = 32;		// Push's
	static const unsigned MaxPending = 128;
	static const unsigned BlockFrames = _N_;

	// A panic or all notes off: every key let go
	static bool EndsAll (const TEvent &rEvent)
	{
		return    rEvent.Type == EventControl && rEvent.B == 0
		       && (rEvent.A == ControlPanic || rEvent.A == ControlNotesOff);
	}

	// GetVoiceCount's: an event waiting, applied to the voices of each key
	// down (Dexed::keyup lets one voice of the key go), and the pedals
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

	// Core 0 (thread or IRQ): at once, or queued (bAt: nTime is the frame
	// it is due, always queued)
	void Event (uint8_t uchType, uint8_t uchA, uint8_t uchB, unsigned nTime, bool bAt = false)
	{
		EnterCritical ();
		if (!bAt && nTime == 0 && m_nTail == m_nDone)	// none waiting
		{
			TEvent Now = { uchType, uchA, uchB, 0, 0, false };
			m_SpinLock.Acquire ();
			Apply (Now, m_nFrame);		// the next chunk's start
			m_SpinLock.Release ();
		}
		else
		{
			Push (uchType, uchA, uchB, nTime, bAt);
		}
		LeaveCritical ();
	}

	// IRQs are masked: one writer. The last ReserveSize places are kept
	// for what ends sound: key ups, and pedals let go, notes off and panic.
	// A burst of note ons, or of controls (a mod wheel's CCs behind a
	// queued note: all wait for the next chunk), that fills the queue must
	// not leave a note hanging.
	void Push (uint8_t uchType, uint8_t uchA, uint8_t uchB, unsigned nTime, bool bAt)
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
			DataMemBarrier ();		// the event before the index
			m_nTail = nTail + 1;
		}
		else
		{
			m_nDropped++;
			if (bEnds) EndLost () = true;
		}
	}

	// The rendering core: the queue's events to the pending list, each due
	// its delay after the start of this chunk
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

			// A panic or notes off drops the note ons still waiting
			// (queued before it, due later): a strum stops too. A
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
					if (!(   (bPanic || rOld.Type == EventKeyDown)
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
		case EventKeyDown:	Dexed::keydown (rEvent.A, rEvent.B);	break;
		case EventKeyUp:	Dexed::keyup (rEvent.A);		break;
		case EventControl:
			switch (rEvent.A)
			{
			case ControlSustain:	setSustain (rEvent.B != 0);		break;
			case ControlSostenuto:	setSostenuto (rEvent.B != 0);		break;
			case ControlHold:	setHold (rEvent.B != 0);		break;
			case ControlPanic:
				if (rEvent.B == 0)
				{
					panic ();
					setSustain (false);
					setSostenuto (false);
					setHold (false);
				}
				break;
			case ControlNotesOff:	if (rEvent.B == 0) notesOff ();		break;
			case ControlModWheel:	setModWheel (rEvent.B);			break;
			case ControlBreath:	setBreathController (rEvent.B);		break;
			case ControlFoot:	setFootController (rEvent.B);		break;
			case ControlAftertouch:	setAftertouch (rEvent.B);		break;
			case ControlRefresh:	ControllersRefresh ();			break;
			}
			break;
		}
	}

	CSpinLock m_SpinLock;

	TEvent m_Queue[QueueSize];
	volatile unsigned m_nHead;		// written by the rendering core
	volatile unsigned m_nTail;		// written by core 0
	volatile unsigned m_nDone;		// queued events applied or dropped (rendering core)
	volatile unsigned m_nDropped;

	TEvent m_Pending[MaxPending];		// the rendering core's only
	unsigned m_nPending;
	uint32_t m_nFrame;			// frames rendered
	uint32_t m_nSeq;

	struct TApplied
	{
		uint32_t nEvent;
		uint32_t nFrame;
	};
	TApplied m_Applied[AppliedSize];	// GetApplied
	volatile unsigned m_nApplied;
};

#endif
