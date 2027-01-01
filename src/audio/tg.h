//
// tg.h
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

#ifndef _tg_h
#define _tg_h

#include <stdint.h>

class CTG;

// A TG's synth, whichever core it is (cores/api.md): what CSynthEngine asks of it. Each
// core's CToneGenerator derives from this, through CTGNotes or CTGBase (tgnotes.h, tgbase.h),
// which have most of it; so a call from the host is virtual, a few a chunk and one an event,
// and none is inside a core.
//
// All of a core is in a namespace of its name; what the host has of it is Info, a TCoreInfo:
// SYNTH_CORE (pad), at the end of its tonegenerator.cpp.
struct TCurveTarget { const char *pName; float fMin, fMax; };

// What a core's TG is made with: a core takes what it needs of it
struct TTGSetup
{
	unsigned nMaxNotes;
	unsigned nSampleRate;			// the audio's
	unsigned nOversampling = 1;		// engine.oversampling
	unsigned nTG = 0;			// from 0
	unsigned nType = 0;			// engine.type: the DX7's engine
};

struct TCoreInfo
{
	const char *pName;
	unsigned nMaxVoices;			// the most notes of a TG
	unsigned nChannels;			// 1, or 2: left and right
	bool bTone;				// it has the TG's filter and compressor
	int (*GetTGDefault) (unsigned nParam, int nDefault);	// what a TG parameter is with it at first; nDefault: tgparam.h's
	unsigned nVoiceParams;
	const char *(*GetParamName) (unsigned n);	// 0: there is no such parameter
	unsigned nCurveTargets;
	const TCurveTarget *pCurveTarget;	// [nCurveTargets]
	CTG *(*pCreate) (unsigned nSampleRate, unsigned nOversampling, unsigned nTG, unsigned nType);
	// FinishChunk, for four TGs of the core (the same frames)
	void (*pFinishFour) (CTG *const pTG[4], float *const pBuffer[4], unsigned nFrames);
};

class CTG
{
public:
	virtual ~CTG (void) {}		// (the tests': in the kernel a TG keeps the synths that it has had)

	// A TG renders whole blocks: a core's own are this, or a part of it
	static const unsigned BlockFrames = 64;

	// The performance controls. The switches (sustain, sostenuto, hold) are 0 or not; panic
	// (silence, and the pedals up) and notes off (the keys up) act on 0; refresh: the wheels,
	// pedals and pressure given are to be heard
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

	// Which core it is (whoever makes it says)
	const TCoreInfo *GetInfo (void) const		{ return m_pInfo; }
	void SetInfo (const TCoreInfo *pInfo)		{ m_pInfo = pInfo; }
	void SetNumber (unsigned nTG)			{ m_nNumber = nTG; }	// whose it is, from 0 (tap.h)

	// The queue's (tgevents.h)
	virtual void keyup (int16_t pitch, unsigned nDelay = 0) = 0;
	virtual void keydown (int16_t pitch, uint8_t velo, unsigned nDelay = 0, float fGain = 1.0f) = 0;
	virtual void keyupAt (int16_t pitch, uint32_t nFrame) = 0;
	virtual void keydownAt (int16_t pitch, uint8_t velo, uint32_t nFrame, float fGain = 1.0f) = 0;
	virtual void Control (unsigned nControl, uint8_t uchValue) = 0;
	virtual void SetFrame (uint32_t nFrame) = 0;
	virtual unsigned GetDropped (void) const = 0;
	virtual unsigned GetApplied (uint32_t *pOut, unsigned nMax) const = 0;
	// An event that would have ended sound, of any TG, was dropped. (Whoever clears it lets every note go:
	// md_ev_pop's MD_EV_LOST)
	static volatile bool &EndLost (void)
	{
		// SHARED: core 0 and its interrupts set it, core 0 clears it; guard: irq off
		static volatile bool bLost = false;
		return bLost;
	}

	// The voice's parameters (tgbase.h)
	virtual void LoadVoiceParams (const float *pValues) = 0;
	virtual void SetVoiceParam (unsigned n, float fValue) = 0;
	virtual void MoveVoiceParam (unsigned n, float fValue) = 0;
	virtual float GetVoiceParam (unsigned n, bool bMoved = false) const = 0;

	// The sound: nFrames of each side, the right after the left. True: FinishChunk is
	// still to be called with the same samples, or its core's FinishFour with four TGs'
	virtual bool Render (float *pBuffer, unsigned nFrames) = 0;
	virtual void FinishChunk (float *pBuffer, unsigned nFrames) = 0;

	// How it plays. SetGain: the volume and expression together, 0..1; ApplyParam: a
	// parameter of core/tgparam.h, as pApplied has it, whose others are there too
	virtual void SetGain (float fGain) = 0;
	virtual void ApplyParam (unsigned nParam, const float *pApplied) = 0;
	virtual void SetVoices (uint8_t nVoices) = 0;
	virtual void SetTuning (const int32_t *pLogFreq) = 0;
	virtual void Retune (void) {}		// the notes that play take it too, if they read it only as they start
	virtual void SetResponse (unsigned nSource, const uint8_t *pTable) = 0;
	virtual void SetNoteGain (uint8_t uchKey, float fGain) = 0;
	virtual void SetNotePitch (uint8_t uchKey, float fSemitones) = 0;
	virtual void SetNotePressure (uint8_t uchKey, uint8_t uchValue) = 0;
	virtual void ApplyCurveTarget (unsigned n, float fValue) = 0;
	virtual float GetCurveTarget (unsigned n) = 0;
	virtual void ClearSound (void) = 0;

	// What is asked of its notes
	virtual unsigned GetVoiceCount (unsigned &rDown, unsigned &rPedals) = 0;
	virtual bool GetVoiceInfo (unsigned nVoice, int &rNote, bool &rDown, bool &rSustained,
				   bool &rSounding, float &rLevel, float &rGain, float &rPitch) = 0;
	virtual void GetNotes (uint8_t *pState, uint8_t *pLevel) = 0;
	virtual unsigned GetModulation (void) const = 0;		// (tests)
	virtual unsigned Dump (char *pBuffer, unsigned nSize) = 0;	// (tests)

protected:
	CTG (void) {}

	unsigned m_nNumber = ~0u;

private:
	const TCoreInfo *m_pInfo = 0;
};

template <class TCore> CTG *CreateTG (unsigned nSampleRate, unsigned nOversampling, unsigned nTG, unsigned nType)
{
	static_assert (CTG::BlockFrames % TCore::BlockFrames == 0, "a core's block");
	static_assert (TCore::Channels == 1 || TCore::Channels == 2, "a core's sides");
	return new TCore ({ TCore::MaxVoices, nSampleRate, nOversampling, nTG, nType });
}

template <class TCore> void FinishFourTGs (CTG *const pTG[4], float *const pBuffer[4], unsigned nFrames)
{
	TCore *pFour[4];
	for (unsigned k = 0; k < 4; k++) pFour[k] = static_cast<TCore *> (pTG[k]);
	TCore::FinishFour (pFour, pBuffer, nFrames);
}

#define SYNTH_CORE(name)									\
	extern const TCoreInfo Info;								\
	const TCoreInfo Info =									\
	{											\
		#name, CToneGenerator::MaxVoices, CToneGenerator::Channels, CToneGenerator::HasTone, \
		CToneGenerator::GetTGDefault,							\
		CToneGenerator::VoiceParams, CToneGenerator::GetParamName,			\
		CToneGenerator::CurveTargets, CToneGenerator::CurveTarget,			\
		CreateTG<CToneGenerator>, FinishFourTGs<CToneGenerator>				\
	};

#endif
