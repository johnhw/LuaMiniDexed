//
// tonegenerator.h (the core dexed: the DX7's engine, Synth_Dexed)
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

#ifndef _tonegenerator_h
#define _tonegenerator_h

#include <synth_dexed.h>
#include "tap.h"
#include "tgbase.h"
#include "tgparam.h"
#include <stdint.h>
#include <string.h>

class CSynthEngine;

namespace dexed
{

// A TG's synth: a Dexed whose notes and controls come through the TG's event
// queue (audio/tgevents.h). What CSynthEngine asks of it is what it asks of any
// core (cores/api.md); the voice (bytes, operators, tables) is the core's own
// natives' (coreapi.cpp).
class CToneGenerator : public Dexed, public CTGBase<CToneGenerator, _N_>
{
public:
	typedef CTGEvents<CToneGenerator, _N_> CEvents;
	using CEvents::keydown;			// (not Dexed's: the queue's)
	using CEvents::keyup;

	static const unsigned MaxVoices = 64;	// (CConfig::MaxNotes)
	static const bool HasTone = true;
	static int GetTGDefault (unsigned nParam, int nDefault);	// the compressor is on (lua/dexed.lua: tone)

	// nTG: from 0; nType: the engine (0 msfa, 1 mki, 2 opl: engine.type)
	CToneGenerator (const TTGSetup &rSetup)
	: Dexed ((uint8_t) rSetup.nMaxNotes, (int) rSetup.nSampleRate, (int) rSetup.nOversampling),
	  m_nTG (rSetup.nTG)
	{
		setEngineType ((uint8_t) rSetup.nType);
		seedPhase (0x9E3779B9u * (rSetup.nTG + 1));	// each TG its own random phases
		activate ();
	}


	// Dexed's load ends every note and leaves the LFO's settings to the next
	// render's refresh (refreshNotes): done here, as there is no note to refresh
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
	// all new. The notes playing take its frequency, EG shift and key curve
	// as they take an edit of the voice's bytes
	void setOpExt (uint8_t op, const uint8_t *ext)
	{
		Locked ([&]
		{
			uint8_t Old[OP_EXT_SIZE] = { 0 };
			getOpExt (op, Old);
			Dexed::setOpExt (op, ext);
			if (memcmp (Old + OP_EXT_FREQ_SYSTEM, ext + OP_EXT_FREQ_SYSTEM,
				    OP_EXT_KEY_CURVE + 1 - OP_EXT_FREQ_SYSTEM) != 0)
				doRefreshVoice ();
		});
	}
	void resetOpExt (void)			{ Locked ([&] { Dexed::resetOpExt (); }); }
	// an operator's tables: once these return no block reads the old one
	// (lua/waves.lua may then have it rebuilt)
	void setOpTables (uint8_t op, const int8_t *slots, int n)
	{
		Locked ([&] { Dexed::setOpTables (op, slots, n); });
	}
	// an amount offset, from core 0 or a curve (core 1): two changes at
	// once would else count as one (Dexed::opExtChanged), and one be missed
	void setOpAmountOffset (uint8_t op, int offset)
	{
		Locked ([&] { Dexed::setOpAmountOffset (op, offset); });
	}
	void setOpGain (uint8_t op, int gain)	{ Locked ([&] { Dexed::setOpGain (op, gain); }); }
	void setOpPitch (uint8_t op, float semitones) { Locked ([&] { Dexed::setOpPitch (op, semitones); }); }

	// The compressor's settings, all five (dB, dBFS, the ratio, ms), under the
	// lock: the render reads them sample by sample. Read under it too: of two set at once, by core 0
	// and by a curve, the later one here has both
	void setCompressorParameters (const float *pApplied)	{ Locked ([&] { CompressorParameters (pApplied); }); }
	void CompressorParameters (const float *pApplied)
	{
		Dexed::setCompressorPreGain_dB (ReadShared (pApplied[TGParamCompressorPreGain]));
		Dexed::setCompressorThresh_dBFS (ReadShared (pApplied[TGParamCompressorThreshold]));
		Dexed::setCompressionRatio (ReadShared (pApplied[TGParamCompressorRatio]));
		Dexed::setCompressorAttack_sec (ReadShared (pApplied[TGParamCompressorAttack]) / 1000.0f);
		Dexed::setCompressorRelease_sec (ReadShared (pApplied[TGParamCompressorRelease]) / 1000.0f);
	}

	// The TG's volume and expression together, 0..1 (taken as a chunk is rendered)
	void SetGain (float fGain)		{ m_fGainSet = fGain; }
	// A parameter of core/tgparam.h that is not the host's (its own and the
	// playing ones), as pApplied has it; the others' values are there too
	void ApplyParam (unsigned nParam, const float *pApplied);
	// A controller's response (0 wheel, 1 foot, 2 breath, 3 aftertouch): 128
	// values, kept by the caller; 0: none
	void SetResponse (unsigned nSource, const uint8_t *pTable)
	{
		Locked ([&] { setControllerCurve ((uint8_t) nSource, pTable); Dexed::ControllersRefresh (); });
	}
	// The voices of a key: a gain of their own, a pitch offset in semitones
	void OnNoteOwn (unsigned nWhat, uint8_t uchKey, float f)
	{
		if (nWhat == OwnGain) setNoteGain (uchKey, f);
		else if (nWhat == OwnPitch) setNotePitch (uchKey, (int32_t) lrintf (f * (16777216.0f / 12.0f)));
	}
	// Each note's log2 (Hz) * (1 << 24), kept by the caller; 0: equal temperament
	void SetTuning (const int32_t *pLogFreq)	{ Locked ([&] { setTuning (pLogFreq); }); }
	void Retune (void)				{ Locked ([&] { doRefreshVoice (); }); }

	// Curve targets of its own (CCurves::TargetCore on)
	static const unsigned CurveTargets = 18;
	static const TCurveTarget CurveTarget[CurveTargets];
	void ApplyCurveTarget (unsigned n, float fValue);
	float GetCurveTarget (unsigned n);

	// Tests: its state, as text; as many characters as it takes
	unsigned Dump (char *pBuffer, unsigned nSize);

	// The voice (156 bytes). Each byte is held to its largest (VoiceByteMax),
	// which Lua's limits are too (md_voice_byte_max). LoadVoice: every operator
	// on, and no extension (Dexed::setOpExt), as a DX7 voice has none.
	void LoadVoice (const uint8_t *pVoice);
	void GetVoice (uint8_t *pVoice);
	void WriteVoice (unsigned nOffset, const uint8_t *pData, unsigned nSize);
	static uint8_t VoiceByteMax (unsigned nOffset);
	void SetOPMask (uint8_t uchOPMask);
	// The harmonic table nSlot built (FmOpKernel::build_table; notes/waves.md
	// §4.4): false if the kernel refuses, or an operator of any of the
	// engine's TGs plays the slot (it would hear it rewritten)
	static bool BuildWaveTable (CSynthEngine *pEngine, int nSlot, const float *pAmps,
				    const float *pPhases, unsigned nCount);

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
		ReplayWaiting (Down, rPedals);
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

	// A chunk. True: the compressor is still to be run on it (FinishChunk,
	// FinishFour: the same samples), as it is on and the chunk
	// rendered in one call. When events split the chunk it runs on
	// each part here, as Dexed does.
	bool Render (float *pBuffer, unsigned nFrames)
	{
		m_SpinLock.Acquire ();
		setGain (m_fGainSet);
		startCompressor ();
		m_nTapped = 0;
		Take ();
		bool bShrink = m_nVoicesTo != 0 && m_nVoicesTo < used_notes;
		if (bShrink)
		{
			BeginShrink (m_nVoicesTo);
		}

		// (Dexed's filter and compressor run on the whole of each part)
		// On or off: it fades, below (but for a TG that has not sounded yet)
		const float fTo = use_compressor ? 1 : 0;
		if (fx_fresh) m_fCompressed = fTo;
		const bool bFade = m_fCompressed != fTo, bCompress = use_compressor && !bFade;
		defer_compressor = bCompress || bFade;
		bool bWhole = true;
		RenderEvents (nFrames, [&] (unsigned nPos, unsigned nCount)
		{
			Dexed::getSamples (pBuffer + nPos, (uint16_t) nCount);
			if (bCompress && nCount != nFrames)
			{
				compressor->doCompression (pBuffer + nPos, (uint16_t) nCount);
				bWhole = false;
			}
		});
		defer_compressor = false;
		if (bFade) FadeCompressor (pBuffer, nFrames, fTo);
		bool bEnd = m_bHeld;
		if (!bEnd && m_nCalm > 0) bEnd = --m_nCalm == 0;
		if (bEnd) EndFilters (pBuffer, nFrames);

		if (bShrink)
		{
			EndShrink ();
		}
		m_SpinLock.Release ();
		return bCompress && bWhole;
	}

	// (Dexed's, each part of a chunk as it is made; oversampled: of so many times the samples)
	void tapped (const float *pBuffer, uint16_t nSamples)
	{
		const unsigned nTimes = over, nFrames = nSamples / nTimes;
		if (CTap::IsWanted (m_nNumber)) CTap::Give (m_nNumber, pBuffer, 0, m_nTapped, nFrames, nTimes);
		m_nTapped += nFrames;
	}

	// The compressor on a chunk Render left to it, under the lock
	// (its settings change under it)
	void FinishChunk (float *pBuffer, unsigned nFrames)
	{
		m_SpinLock.Acquire ();
		compressor->doCompression (pBuffer, (uint16_t) nFrames);
		m_SpinLock.Release ();
	}

	// FinishChunk on four TGs' chunks, at once where it can be (aarch64)
	static void FinishFour (CToneGenerator *const pTG[4], float *const pBuffer[4],
				unsigned nFrames)
	{
#if defined(__aarch64__)
		Compressor *c[4];
		for (unsigned k = 0; k < 4; k++)
		{
			c[k] = pTG[k]->compressor;
		}
		if (Compressor::canBatch (c, (uint16_t) nFrames))
		{
			// (the TGs' locks taken in order: none is taken with another
			// anywhere else)
			for (unsigned k = 0; k < 4; k++)
			{
				pTG[k]->m_SpinLock.Acquire ();
			}
			Compressor::doCompression4 (c, pBuffer, (uint16_t) nFrames);
			for (unsigned k = 4; k-- > 0; )
			{
				pTG[k]->m_SpinLock.Release ();
			}
			return;
		}
#endif
		for (unsigned k = 0; k < 4; k++)
		{
			pTG[k]->FinishChunk (pBuffer[k], nFrames);
		}
	}

	// The filters, drive and compressor from silence, between
	// two chunks (CSynthEngine::FinishTGs)
	void ClearSound (void)			{ Locked ([&] { Dexed::clearSound (); }); }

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
	// A chunk while the compressor goes on (fTo 1) or off: as much of it heard as m_fCompressed (as CTGTone's)
	void FadeCompressor (float *pBuffer, unsigned nFrames, float fTo)
	{
		static const unsigned Block = 64;
		const float fStep = (fTo - 0.5f) / 128;	// (256 frames)
		if (m_fCompressed == 0) compressor->resetStates ();	// (from off: as after a silence)
		for (; m_fCompressed != fTo && nFrames >= Block; pBuffer += Block, nFrames -= Block)
		{
			float Plain[Block];
			memcpy (Plain, pBuffer, sizeof Plain);
			compressor->doCompression (pBuffer, Block);
			for (unsigned i = 0; i < Block; i++)
			{
				m_fCompressed += fStep;			// (256ths: exact)
				pBuffer[i] = Plain[i] + (pBuffer[i] - Plain[i]) * m_fCompressed;
			}
		}
		if (m_fCompressed > 0 && nFrames > 0) compressor->doCompression (pBuffer, (uint16_t) nFrames);
	}
	float m_fCompressed = 0;		// how much of the compressor is heard: 0 off, 1 all

	// After a panic, once every voice has ended: a filter that sings by itself is out in this chunk, and silent till a
	// note is played
	unsigned m_nCalm = 0;
	bool m_bHeld = false;
	void EndFilters (float *pBuffer, unsigned nFrames)
	{
		const bool bHeld = m_bHeld;
		m_bHeld = false;
		for (uint8_t i = 0; i < used_notes; i++) if (voices[i].live) return;
		if (bHeld) memset (pBuffer, 0, nFrames * sizeof *pBuffer);
		else
		{
			float fMost = 0;
			for (unsigned i = 0; i < nFrames; i++) fMost = fmaxf (fMost, fabsf (pBuffer[i]));
			if (fMost < 1e-5f) return;
			for (unsigned i = 0; i < nFrames; i++) pBuffer[i] *= (float) (nFrames - 1 - i) / nFrames;
		}
		Dexed::clearSound ();			// (the filter would sing again)
		m_bHeld = true;
	}

	// The events, as they fall due (CTGEvents)
	friend CEvents;
	unsigned m_nTapped = 0;			// frames of this chunk
	void OnKeyDown (uint8_t uchKey, uint8_t uchVelocity, float fGain)
	{
		Dexed::keydown (uchKey, uchVelocity, fGain);
	}
	void OnKeyUp (uint8_t uchKey)				{ Dexed::keyup (uchKey); }
	void OnControl (uint8_t uchControl, uint8_t uchValue)
	{
		switch (uchControl)
		{
		case ControlSustain:	setSustain (uchValue != 0);		break;
		case ControlSostenuto:	setSostenuto (uchValue != 0);		break;
		case ControlHold:	setHold (uchValue != 0);		break;
		case ControlPanic:
			if (uchValue == 0)
			{
				panic ();
				m_nCalm = 2;		// (this chunk, and the next)
				resetCompressor ();	// (the performance before's held the next notes down)
				setSustain (false);
				setSostenuto (false);
				setHold (false);
			}
			break;
		case ControlNotesOff:	if (uchValue == 0) notesOff ();		break;
		case ControlModWheel:	setModWheel (uchValue);			break;
		case ControlBreath:	setBreathController (uchValue);		break;
		case ControlFoot:	setFootController (uchValue);		break;
		case ControlAftertouch:	setAftertouch (uchValue);		break;
		case ControlRefresh:	ControllersRefresh ();			break;
		}
	}

	unsigned TargetBits (const float *pApplied, unsigned nPitch) const;
	void Apply (unsigned nParam, const float *pApplied);
	void ApplyController (unsigned nParam, int nValue, const float *pApplied);

	// A live voice, for GetVoiceInfo and GetNotes (under m_SpinLock),
	// found by its key (ProcessorVoice::key, synth_dexed's keys: as it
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

	unsigned m_nTG;				// (for its trace lines)
	CShared<float> m_fGainSet { 1.0f };	// SHARED: core 0 or 1 sets it (SetGain), the rendering core takes it; guard: atomic
	// SHARED: core 0 asks for fewer, the rendering core does it; guard: lock m_SpinLock
	uint8_t m_nVoicesTo = 0;	// SetVoices: fewer from the next render; 0: none
	uint8_t m_nShrinkFrom = 0;
};

}

#endif
